import Foundation
import Observation
import ServiceManagement

public enum SpeechState: Equatable, Sendable {
    case idle
    case readingSelection
    case synthesizing
    case speaking
    case error(String)

    public var isActive: Bool {
        switch self {
        case .readingSelection, .synthesizing, .speaking:
            return true
        case .idle, .error:
            return false
        }
    }

    public var shortStatus: String {
        switch self {
        case .idle: return "Ready"
        case .readingSelection: return "Reading…"
        case .synthesizing: return "Connecting…"
        case .speaking: return "Speaking"
        case .error: return "Notice"
        }
    }
}

@MainActor
@Observable
public final class SpeechCoordinator {
    public let settings: AppSettings
    public private(set) var state: SpeechState = .idle
    public private(set) var audioLevel: Float = 0
    public private(set) var activePreview: String = ""
    public private(set) var apiKeySource: APIKeySource = .missing
    public private(set) var isAccessibilityTrusted: Bool = false
    public private(set) var hotKeyError: String?

    public var hasAPIKey: Bool { apiKeySource != .missing }

    public var onStateChange: ((SpeechState) -> Void)?

    private let keyStore: APIKeyStore
    private let ttsClient: GeminiTTSClient
    private let audioPlayer: StreamingAudioPlayer
    private let selectionReader: SelectionReader
    private let hotKeyManager: GlobalHotKeyManager

    private var activeTask: Task<Void, Never>?
    private var errorDismissTask: Task<Void, Never>?
    private var activeSessionToken: UInt64 = 0

    public init(
        settings: AppSettings = AppSettings(),
        keyStore: APIKeyStore = APIKeyStore(),
        ttsClient: GeminiTTSClient = GeminiTTSClient(),
        audioPlayer: StreamingAudioPlayer = StreamingAudioPlayer(),
        selectionReader: SelectionReader = SelectionReader(),
        hotKeyManager: GlobalHotKeyManager = GlobalHotKeyManager()
    ) {
        self.settings = settings
        self.keyStore = keyStore
        self.ttsClient = ttsClient
        self.audioPlayer = audioPlayer
        self.selectionReader = selectionReader
        self.hotKeyManager = hotKeyManager

        configureAudioCallbacks()
        refreshStatus()
        registerHotKey()
    }

    public func refreshStatus() {
        let loaded = keyStore.loadKey()
        apiKeySource = loaded.source
        isAccessibilityTrusted = selectionReader.isAccessibilityTrusted
    }

    public func registerHotKey() {
        hotKeyManager.register(option: settings.hotKey) { [weak self] in
            self?.toggleSpeakSelection()
        }
        hotKeyError = hotKeyManager.registrationError
    }

    public func updateHotKey(_ option: HotKeyOption) {
        settings.hotKey = option
        registerHotKey()
    }

    public func updateSpeed(_ speed: Double) {
        settings.playbackSpeed = speed
        audioPlayer.playbackRate = speed
    }

    public func cycleSpeed() {
        settings.cycleSpeed()
        audioPlayer.playbackRate = settings.playbackSpeed
    }

    public func saveAPIKey(_ rawKey: String) throws {
        try keyStore.saveKey(rawKey)
        refreshStatus()
    }

    public func clearAPIKey() throws {
        try keyStore.deleteKey()
        refreshStatus()
    }

    public func requestAccessibilityPermission() {
        selectionReader.requestAccessibilityPermission()
        // Poll briefly so UI updates automatically once user flips the toggle
        Task { [weak self] in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(750))
                guard let self else { return }
                let trusted = self.selectionReader.isAccessibilityTrusted
                if trusted != self.isAccessibilityTrusted {
                    self.isAccessibilityTrusted = trusted
                }
                if trusted { break }
            }
        }
    }

    public var isLaunchAtLoginEnabled: Bool {
        SMAppService.mainApp.status == .enabled
    }

    public func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            showTransientError("Launch at login requires running from the bundled GeminiSpeak.app.")
        }
    }

    // MARK: - Speaking Lifecycle

    public func toggleSpeakSelection() {
        if state.isActive {
            stop()
            return
        }

        refreshStatus()
        guard let apiKey = keyStore.loadKey().key else {
            showTransientError(GeminiTTSError.missingAPIKey.localizedDescription)
            return
        }

        beginNewSession()
        let token = activeSessionToken
        setState(.readingSelection)

        activeTask = Task { [weak self] in
            guard let self else { return }
            do {
                let selectedText = try await self.selectionReader.readSelectedText()
                guard self.activeSessionToken == token, !Task.isCancelled else { return }
                await self.streamAndPlay(text: selectedText, apiKey: apiKey, token: token)
            } catch is CancellationError {
                return
            } catch {
                guard self.activeSessionToken == token else { return }
                self.audioPlayer.stop()
                self.showTransientError(error.localizedDescription)
            }
        }
    }

    public func speakClipboard() {
        if state.isActive {
            stop()
        }

        refreshStatus()
        guard let apiKey = keyStore.loadKey().key else {
            showTransientError(GeminiTTSError.missingAPIKey.localizedDescription)
            return
        }

        guard let text = selectionReader.readClipboardText() else {
            showTransientError("Clipboard is empty.")
            return
        }

        speak(text: text, apiKey: apiKey)
    }

    public func speakSample() {
        if state.isActive {
            stop()
        }

        refreshStatus()
        guard let apiKey = keyStore.loadKey().key else {
            showTransientError(GeminiTTSError.missingAPIKey.localizedDescription)
            return
        }

        speak(
            text: "Hello! GeminiSpeak is ready. Select any text in any macOS app and press Option Escape to hear it aloud.",
            apiKey: apiKey
        )
    }

    public func speak(text: String, apiKey: String? = nil) {
        let resolvedKey = apiKey ?? keyStore.loadKey().key
        guard let resolvedKey, !resolvedKey.isEmpty else {
            showTransientError(GeminiTTSError.missingAPIKey.localizedDescription)
            return
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            showTransientError(SelectionReadError.noSelection.localizedDescription)
            return
        }

        beginNewSession()
        let token = activeSessionToken

        activeTask = Task { [weak self] in
            guard let self else { return }
            await self.streamAndPlay(text: trimmed, apiKey: resolvedKey, token: token)
        }
    }

    public func stop() {
        activeSessionToken &+= 1
        activeTask?.cancel()
        activeTask = nil
        errorDismissTask?.cancel()
        errorDismissTask = nil
        audioPlayer.stop()
        audioLevel = 0
        activePreview = ""
        setState(.idle)
    }

    // MARK: - Internal Streaming Pipeline

    private func beginNewSession() {
        activeSessionToken &+= 1
        activeTask?.cancel()
        activeTask = nil
        errorDismissTask?.cancel()
        errorDismissTask = nil
        audioPlayer.stop()
        audioLevel = 0
    }

    private func streamAndPlay(text: String, apiKey: String, token: UInt64) async {
        let chunks = TextChunker.chunk(text)
        guard !chunks.isEmpty else {
            showTransientError(SelectionReadError.noSelection.localizedDescription)
            return
        }

        let singleLine = text.replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        activePreview = singleLine.count > 64 ? String(singleLine.prefix(64)) + "…" : singleLine

        setState(.synthesizing)

        let model = settings.model
        let voice = settings.voiceName
        let style = settings.resolvedStyleInstruction
        audioPlayer.beginSession(playbackRate: settings.playbackSpeed)

        do {
            for chunkText in chunks {
                try Task.checkCancellation()
                guard activeSessionToken == token else { return }

                let stream = ttsClient.streamSpeech(
                    text: chunkText,
                    apiKey: apiKey,
                    model: model,
                    voice: voice,
                    style: style
                )

                for try await audioChunk in stream {
                    try Task.checkCancellation()
                    guard activeSessionToken == token else { return }
                    try audioPlayer.enqueue(audioChunk)
                }
            }

            guard activeSessionToken == token else { return }
            audioPlayer.finishStream()
        } catch is CancellationError {
            return
        } catch {
            guard activeSessionToken == token else { return }
            audioPlayer.stop()
            showTransientError(error.localizedDescription)
        }
    }

    private func configureAudioCallbacks() {
        audioPlayer.onPlaybackStarted = { [weak self] in
            guard let self, self.state == .synthesizing || self.state == .readingSelection else { return }
            self.setState(.speaking)
        }

        audioPlayer.onPlaybackFinished = { [weak self] in
            guard let self else { return }
            self.audioLevel = 0
            self.activePreview = ""
            if self.state.isActive {
                self.setState(.idle)
            }
        }

        audioPlayer.onLevelUpdate = { [weak self] level in
            guard let self else { return }
            // Smooth exponential decay for pleasing visual motion
            self.audioLevel = self.audioLevel * 0.45 + level * 0.55
        }
    }

    private func setState(_ newState: SpeechState) {
        guard state != newState else { return }
        state = newState
        onStateChange?(newState)
    }

    private func showTransientError(_ message: String) {
        activePreview = ""
        audioLevel = 0
        setState(.error(message))

        errorDismissTask?.cancel()
        errorDismissTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(4.5))
            guard let self, !Task.isCancelled else { return }
            if case .error = self.state {
                self.setState(.idle)
            }
        }
    }
}
