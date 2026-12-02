@preconcurrency import AVFoundation
import Foundation

public enum PCMDecoder {
    /// Converts raw 16-bit signed little-endian PCM bytes into a standard Float32 AVAudioPCMBuffer.
    public static func makePCMBuffer(
        fromInt16LE data: Data,
        sampleRate: Double,
        channels: Int = 1
    ) -> AVAudioPCMBuffer? {
        let safeChannels = max(1, channels)
        let bytesPerFrame = safeChannels * MemoryLayout<Int16>.size
        let frameCount = data.count / bytesPerFrame
        guard frameCount > 0 else { return nil }

        guard let format = AVAudioFormat(
            standardFormatWithSampleRate: sampleRate,
            channels: AVAudioChannelCount(safeChannels)
        ),
        let buffer = AVAudioPCMBuffer(
            pcmFormat: format,
            frameCapacity: AVAudioFrameCount(frameCount)
        ) else {
            return nil
        }

        buffer.frameLength = AVAudioFrameCount(frameCount)
        guard let floatChannels = buffer.floatChannelData else { return nil }

        let scale: Float = 1.0 / 32768.0
        data.withUnsafeBytes { rawBuffer in
            guard let basePtr = rawBuffer.baseAddress else { return }
            let bytePtr = basePtr.assumingMemoryBound(to: UInt8.self)

            for frame in 0..<frameCount {
                for ch in 0..<safeChannels {
                    let byteIndex = (frame * safeChannels + ch) * 2
                    let lo = UInt16(bytePtr[byteIndex])
                    let hi = UInt16(bytePtr[byteIndex + 1])
                    let sample = Int16(bitPattern: lo | (hi << 8))
                    floatChannels[ch][frame] = Float(sample) * scale
                }
            }
        }

        return buffer
    }

    /// Computes normalized RMS amplitude (0.0...1.0) of a Float32 PCM buffer for HUD visualization.
    public static func rmsLevel(of buffer: AVAudioPCMBuffer) -> Float {
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0, let data = buffer.floatChannelData?[0] else { return 0 }
        var sumSquares: Float = 0
        for i in 0..<frameCount {
            let s = data[i]
            sumSquares += s * s
        }
        let rms = sqrt(sumSquares / Float(frameCount))
        // Gently boost speech RMS into a responsive 0...1 range
        return min(1.0, rms * 3.8)
    }
}

/// Low-latency streaming PCM audio player built on AVAudioEngine + AVAudioPlayerNode + AVAudioUnitTimePitch.
@MainActor
public final class StreamingAudioPlayer {
    public var onPlaybackStarted: (() -> Void)?
    public var onPlaybackFinished: (() -> Void)?
    public var onLevelUpdate: ((Float) -> Void)?

    private var engine: AVAudioEngine?
    private var playerNode: AVAudioPlayerNode?
    private var timePitch: AVAudioUnitTimePitch?

    private var activeFormatKey: String?
    private var sessionID: UInt64 = 0
    private var pendingByte: UInt8?

    private var scheduledBufferCount = 0
    private var queuedFramesBeforeStart: AVAudioFrameCount = 0
    private var hasStartedPlaying = false
    private var streamCompleted = false
    private var hasInstalledTap = false

    public var playbackRate: Double = 1.0 {
        didSet {
            let clamped = Float(min(max(playbackRate, 0.5), 2.5))
            timePitch?.rate = clamped
        }
    }

    public init() {}

    public func beginSession(playbackRate: Double) {
        stop()
        sessionID &+= 1
        self.playbackRate = playbackRate
        pendingByte = nil
        scheduledBufferCount = 0
        queuedFramesBeforeStart = 0
        hasStartedPlaying = false
        streamCompleted = false
    }

    public func enqueue(_ chunk: TTSAudioChunk) throws {
        var combined = Data()
        if let leftover = pendingByte {
            combined.append(leftover)
            pendingByte = nil
        }
        combined.append(chunk.pcmData)

        let bytesPerFrame = max(1, chunk.channels) * MemoryLayout<Int16>.size
        let remainder = combined.count % bytesPerFrame
        if remainder > 0 {
            if remainder == 1 {
                pendingByte = combined.removeLast()
            } else {
                combined.removeLast(remainder)
            }
        }

        guard let buffer = PCMDecoder.makePCMBuffer(
            fromInt16LE: combined,
            sampleRate: Double(chunk.sampleRate),
            channels: chunk.channels
        ) else {
            return
        }

        try prepareEngineIfNeeded(sampleRate: Double(chunk.sampleRate), channels: chunk.channels)
        guard let playerNode else { return }

        scheduledBufferCount += 1
        queuedFramesBeforeStart += buffer.frameLength

        let completionHandler = Self.makeCompletionHandler(sessionID: sessionID, player: self)
        playerNode.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack, completionHandler: completionHandler)

        // Start playback once we have ~80ms buffered for glitch-free streaming
        let prebufferThreshold = AVAudioFrameCount(Double(chunk.sampleRate) * 0.08)
        if !hasStartedPlaying && queuedFramesBeforeStart >= prebufferThreshold {
            startPlayerNode()
        }
    }

    public func finishStream() {
        streamCompleted = true
        if !hasStartedPlaying && scheduledBufferCount > 0 {
            startPlayerNode()
        } else {
            checkCompletionIfReady()
        }
    }

    public func stop() {
        sessionID &+= 1
        pendingByte = nil
        scheduledBufferCount = 0
        queuedFramesBeforeStart = 0
        hasStartedPlaying = false
        streamCompleted = false

        if let engine, hasInstalledTap {
            engine.mainMixerNode.removeTap(onBus: 0)
            hasInstalledTap = false
        }
        playerNode?.stop()
        playerNode?.reset()
        engine?.stop()
        onLevelUpdate?(0)
    }

    private func startPlayerNode() {
        guard !hasStartedPlaying, let playerNode else { return }
        hasStartedPlaying = true
        playerNode.play()
        onPlaybackStarted?()
    }

    private func checkCompletionIfReady() {
        guard streamCompleted && scheduledBufferCount == 0 else { return }
        if let engine, hasInstalledTap {
            engine.mainMixerNode.removeTap(onBus: 0)
            hasInstalledTap = false
        }
        playerNode?.stop()
        engine?.stop()
        hasStartedPlaying = false
        onLevelUpdate?(0)
        onPlaybackFinished?()
    }

    private func prepareEngineIfNeeded(sampleRate: Double, channels: Int) throws {
        let formatKey = "\(Int(sampleRate))-\(channels)"
        if engine == nil || activeFormatKey != formatKey {
            teardownEngine()

            let newEngine = AVAudioEngine()
            let newPlayer = AVAudioPlayerNode()
            let newPitch = AVAudioUnitTimePitch()
            newPitch.rate = Float(min(max(playbackRate, 0.5), 2.5))
            newPitch.pitch = 0

            guard let format = AVAudioFormat(
                standardFormatWithSampleRate: sampleRate,
                channels: AVAudioChannelCount(max(1, channels))
            ) else {
                return
            }

            newEngine.attach(newPlayer)
            newEngine.attach(newPitch)
            newEngine.connect(newPlayer, to: newPitch, format: format)
            newEngine.connect(newPitch, to: newEngine.mainMixerNode, format: format)
            newEngine.prepare()

            self.engine = newEngine
            self.playerNode = newPlayer
            self.timePitch = newPitch
            self.activeFormatKey = formatKey
        }

        if let engine {
            timePitch?.rate = Float(min(max(playbackRate, 0.5), 2.5))
            if !hasInstalledTap {
                let mixer = engine.mainMixerNode
                let tapFormat = mixer.outputFormat(forBus: 0)
                if tapFormat.channelCount > 0 && tapFormat.sampleRate > 0 {
                    let tapBlock = Self.makeTapBlock(sessionID: sessionID, player: self)
                    mixer.installTap(onBus: 0, bufferSize: 1024, format: tapFormat, block: tapBlock)
                    hasInstalledTap = true
                }
            }
            if !engine.isRunning {
                try engine.start()
            }
        }
    }

    private func handleBufferCompleted(for expectedSession: UInt64) {
        guard sessionID == expectedSession else { return }
        scheduledBufferCount = max(0, scheduledBufferCount - 1)
        checkCompletionIfReady()
    }

    private func handleLevelUpdate(_ level: Float, for expectedSession: UInt64) {
        guard sessionID == expectedSession else { return }
        onLevelUpdate?(level)
    }

    /// Built in a nonisolated context so Swift 6 does not assert @MainActor on AVFAudio's realtime queue.
    public nonisolated static func makeTapBlock(
        sessionID: UInt64,
        player: StreamingAudioPlayer
    ) -> @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void {
        return { [weak player] buffer, _ in
            let level = PCMDecoder.rmsLevel(of: buffer)
            Task { @MainActor [weak player] in
                player?.handleLevelUpdate(level, for: sessionID)
            }
        }
    }

    /// Built in a nonisolated context so Swift 6 does not assert @MainActor on AVAudioPlayerNode's callback queue.
    public nonisolated static func makeCompletionHandler(
        sessionID: UInt64,
        player: StreamingAudioPlayer
    ) -> @Sendable (AVAudioPlayerNodeCompletionCallbackType) -> Void {
        return { [weak player] _ in
            Task { @MainActor [weak player] in
                player?.handleBufferCompleted(for: sessionID)
            }
        }
    }

    private func teardownEngine() {
        if let engine, hasInstalledTap {
            engine.mainMixerNode.removeTap(onBus: 0)
            hasInstalledTap = false
        }
        playerNode?.stop()
        engine?.stop()
        engine = nil
        playerNode = nil
        timePitch = nil
        activeFormatKey = nil
    }
}
