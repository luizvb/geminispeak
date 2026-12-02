@preconcurrency import AVFoundation
import Foundation
import GeminiSpeakCore
#if !STANDALONE_TEST_RUNNER
import Testing
#endif

enum TestAssertionError: Error, CustomStringConvertible {
    case failed(String)
    var description: String {
        switch self {
        case .failed(let msg): return msg
        }
    }
}

private func assertEqual<T: Equatable>(_ lhs: T, _ rhs: T, _ message: String = "", line: Int = #line) throws {
    guard lhs == rhs else {
        throw TestAssertionError.failed("Line \(line): expected \(rhs), got \(lhs). \(message)")
    }
}

private func assertTrue(_ condition: Bool, _ message: String = "", line: Int = #line) throws {
    guard condition else {
        throw TestAssertionError.failed("Line \(line): assertion failed. \(message)")
    }
}

private func unwrap<T>(_ value: T?, _ message: String = "", line: Int = #line) throws -> T {
    guard let value else {
        throw TestAssertionError.failed("Line \(line): unexpected nil. \(message)")
    }
    return value
}

enum CoreTestCases {
    static func testChunkerShortText() throws {
        let chunks = TextChunker.chunk("  Hello world!  ", maxCharacters: 1800)
        try assertEqual(chunks, ["Hello world!"])
    }

    static func testChunkerEmptyText() throws {
        try assertTrue(TextChunker.chunk("   \n\t  ").isEmpty)
    }

    static func testChunkerParagraphSplits() throws {
        let p1 = String(repeating: "a", count: 60)
        let p2 = String(repeating: "b", count: 60)
        let p3 = String(repeating: "c", count: 60)
        let text = "\(p1)\n\n\(p2)\n\n\(p3)"

        let chunks = TextChunker.chunk(text, maxCharacters: 130)
        try assertEqual(chunks.count, 2)
        try assertEqual(chunks[0], "\(p1)\n\n\(p2)")
        try assertEqual(chunks[1], p3)
    }

    static func testChunkerSentenceSplits() throws {
        let text = "First short sentence here. Second short sentence here. Third short sentence here."
        let chunks = TextChunker.chunk(text, maxCharacters: 55)
        try assertEqual(chunks.count, 2)
        try assertTrue(chunks.allSatisfy { $0.count <= 55 })
    }

    static func testRequestBodyWithoutStyle() throws {
        let data = try GeminiTTSClient.buildRequestBody(
            text: "Have a wonderful day!",
            model: .flashLite,
            voice: "Kore",
            style: nil
        )
        let json = try unwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        try assertEqual(json["model"] as? String, "gemini-3.8-flash-lite-tts")
        try assertEqual(json["stream"] as? Bool, true)
        try assertEqual(json["store"] as? Bool, false)

        let responseFormat = try unwrap(json["response_format"] as? [String: Any])
        try assertEqual(responseFormat["type"] as? String, "audio")
        try assertEqual(responseFormat["mime_type"] as? String, "audio/l16")
        try assertEqual(responseFormat["sample_rate"] as? Int, 24000)

        let genConfig = try unwrap(json["generation_config"] as? [String: Any])
        let speechConfig = try unwrap(genConfig["speech_config"] as? [[String: Any]])
        try assertEqual(speechConfig.first?["voice"] as? String, "Kore")

        let input = try unwrap(json["input"] as? [[String: Any]])
        try assertEqual(input.first?["type"] as? String, "user_input")
        let content = try unwrap(input.first?["content"] as? [[String: Any]])
        try assertEqual(content.first?["type"] as? String, "text")
        try assertEqual(content.first?["text"] as? String, "Have a wonderful day!")
        try assertTrue(content.first?["annotations"] == nil)
    }

    static func testRequestBodyWithStyle() throws {
        let data = try GeminiTTSClient.buildRequestBody(
            text: "Breaking news from orbit.",
            model: .flash,
            voice: "Sulafat",
            style: "calm, clear, and well-paced"
        )
        let json = try unwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        try assertEqual(json["model"] as? String, "gemini-3.8-flash-tts")

        let input = try unwrap(json["input"] as? [[String: Any]])
        let content = try unwrap(input.first?["content"] as? [[String: Any]])
        let annotations = try unwrap(content.first?["annotations"] as? [[String: Any]])
        try assertEqual(annotations.first?["type"] as? String, "speech_metadata")
        try assertEqual(annotations.first?["style"] as? String, "calm, clear, and well-paced")
    }

    static func testParseAudioDelta() throws {
        let rawPCM = Data([0x00, 0x00, 0xFF, 0x7F])
        let b64 = rawPCM.base64EncodedString()
        let line = #"data: {"index":0,"event_type":"step.delta","delta":{"type":"audio","mime_type":"audio/l16","sample_rate":24000,"channels":1,"data":"\#(b64)"}}"#

        let parsed = GeminiTTSClient.parseSSELine(line)
        try assertEqual(parsed, .audio(TTSAudioChunk(pcmData: rawPCM, sampleRate: 24000, channels: 1)))
    }

    static func testParseControlEvents() throws {
        let completed = GeminiTTSClient.parseSSELine(#"data: {"event_type":"interaction.completed"}"#)
        try assertEqual(completed, .completed)

        let err = GeminiTTSClient.parseSSELine(#"data: {"event_type":"error","error":{"code":"quota_exceeded","message":"Rate limit hit"}}"#)
        try assertEqual(err, .error(code: "quota_exceeded", message: "Rate limit hit"))

        try assertEqual(GeminiTTSClient.parseSSELine("event: step.delta"), .ignore)
        try assertEqual(GeminiTTSClient.parseSSELine(""), .ignore)
    }

    static func testExtractErrorMessage() throws {
        let jsonBody = #"{"error":{"code":401,"message":"API key not valid."}}"#.data(using: .utf8)!
        try assertEqual(GeminiTTSClient.extractErrorMessage(from: jsonBody), "API key not valid.")
    }

    static func testPCMDecoder() throws {
        // Samples: 0, +16384 (+0.5), -32768 (-1.0)
        let bytes = Data([0x00, 0x00, 0x00, 0x40, 0x00, 0x80])
        let buffer = try unwrap(PCMDecoder.makePCMBuffer(fromInt16LE: bytes, sampleRate: 24000, channels: 1))
        try assertEqual(buffer.frameLength, 3)

        let samples = try unwrap(buffer.floatChannelData?[0])
        try assertTrue(abs(samples[0] - 0.0) < 0.0001)
        try assertTrue(abs(samples[1] - 0.5) < 0.0001)
        try assertTrue(abs(samples[2] - (-1.0)) < 0.0001)
        try assertTrue(PCMDecoder.rmsLevel(of: buffer) > 0.5)
    }

    static func testAPIKeyStoreRoundtrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("GeminiSpeakTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let keyFile = tempDir.appendingPathComponent("api_key")
        let store = APIKeyStore(fileURL: keyFile)

        try store.saveKey("  AIzaTestKey12345  ")
        let loaded = store.loadKey()
        try assertEqual(loaded.key, "AIzaTestKey12345")
        try assertEqual(loaded.source, .savedFile)

        let attrs = try FileManager.default.attributesOfItem(atPath: keyFile.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        try assertEqual(perms, 0o600)

        try store.deleteKey()
        try assertTrue(!FileManager.default.fileExists(atPath: keyFile.path))
    }

    static func testFormatSpeed() throws {
        let formatted = AppSettings.speedSteps.map { AppSettings.formatSpeed($0) }
        try assertEqual(formatted, ["0.85×", "1×", "1.25×", "1.5×", "1.75×", "2×"])
    }

    static func testAudioCallbacksOffMainThread() throws {
        let player = MainActor.assumeIsolated { StreamingAudioPlayer() }
        let tapBlock = StreamingAudioPlayer.makeTapBlock(sessionID: 1, player: player)
        let completionHandler = StreamingAudioPlayer.makeCompletionHandler(sessionID: 1, player: player)

        let bytes = Data(repeating: 0, count: 480)
        let buffer = try unwrap(PCMDecoder.makePCMBuffer(fromInt16LE: bytes, sampleRate: 24000, channels: 1))
        let time = AVAudioTime(sampleTime: 0, atRate: 24000)

        let sem = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            // Must NOT crash with Swift 6 _swift_task_checkIsolatedSwift on a background queue
            tapBlock(buffer, time)
            completionHandler(.dataPlayedBack)
            sem.signal()
        }

        let waitResult = sem.wait(timeout: .now() + 2)
        try assertEqual(waitResult, .success, "Background audio callbacks should complete without crashing")
    }

    static func testStreamingAudioPlayerRealEngine() throws {
        // Exercise the real AVAudioEngine + installTap + scheduleBuffer pipeline with 125ms of silence
        let silentPCM = Data(repeating: 0, count: 24_000 * 2 / 8)
        let chunk = TTSAudioChunk(pcmData: silentPCM, sampleRate: 24_000, channels: 1)

        let finished: Bool = try MainActor.assumeIsolated {
            var didFinish = false
            let player = StreamingAudioPlayer()
            player.onPlaybackFinished = {
                didFinish = true
            }
            player.beginSession(playbackRate: 1.0)
            try player.enqueue(chunk)
            player.finishStream()

            let deadline = Date().addingTimeInterval(2.5)
            while !didFinish && Date() < deadline {
                RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            }
            player.stop()
            return didFinish
        }
        try assertTrue(finished, "Real AVAudioEngine playback + tap + completion callback should finish cleanly")
    }
}

#if STANDALONE_TEST_RUNNER
@main
struct StandaloneTestRunner {
    static func main() {
        let tests: [(String, () throws -> Void)] = [
            ("TextChunker short text", CoreTestCases.testChunkerShortText),
            ("TextChunker empty text", CoreTestCases.testChunkerEmptyText),
            ("TextChunker paragraph splits", CoreTestCases.testChunkerParagraphSplits),
            ("TextChunker sentence splits", CoreTestCases.testChunkerSentenceSplits),
            ("GeminiTTSClient request body (default)", CoreTestCases.testRequestBodyWithoutStyle),
            ("GeminiTTSClient request body (with speech_metadata style)", CoreTestCases.testRequestBodyWithStyle),
            ("GeminiTTSClient SSE audio delta parsing", CoreTestCases.testParseAudioDelta),
            ("GeminiTTSClient SSE control & error events", CoreTestCases.testParseControlEvents),
            ("GeminiTTSClient error body extraction", CoreTestCases.testExtractErrorMessage),
            ("PCMDecoder Int16 LE -> Float32 + RMS", CoreTestCases.testPCMDecoder),
            ("APIKeyStore save/load/0600/delete", CoreTestCases.testAPIKeyStoreRoundtrip),
            ("AppSettings speed label formatting", CoreTestCases.testFormatSpeed),
            ("StreamingAudioPlayer callbacks off main thread", CoreTestCases.testAudioCallbacksOffMainThread),
            ("StreamingAudioPlayer real AVAudioEngine tap & playback", CoreTestCases.testStreamingAudioPlayerRealEngine)
        ]

        var passed = 0
        var failed = 0
        for (name, body) in tests {
            do {
                try body()
                passed += 1
                print("  PASS  \(name)")
            } catch {
                failed += 1
                print("  FAIL  \(name): \(error)")
            }
        }
        print("\nResults: \(passed) passed, \(failed) failed.")
        exit(failed == 0 ? 0 : 1)
    }
}
#else
@Suite("GeminiSpeak Core Tests")
struct GeminiSpeakSwiftTests {
    @Test func chunkerShortText() throws { try CoreTestCases.testChunkerShortText() }
    @Test func chunkerEmptyText() throws { try CoreTestCases.testChunkerEmptyText() }
    @Test func chunkerParagraphSplits() throws { try CoreTestCases.testChunkerParagraphSplits() }
    @Test func chunkerSentenceSplits() throws { try CoreTestCases.testChunkerSentenceSplits() }
    @Test func requestBodyWithoutStyle() throws { try CoreTestCases.testRequestBodyWithoutStyle() }
    @Test func requestBodyWithStyle() throws { try CoreTestCases.testRequestBodyWithStyle() }
    @Test func parseAudioDelta() throws { try CoreTestCases.testParseAudioDelta() }
    @Test func parseControlEvents() throws { try CoreTestCases.testParseControlEvents() }
    @Test func extractErrorMessage() throws { try CoreTestCases.testExtractErrorMessage() }
    @Test func pcmDecoder() throws { try CoreTestCases.testPCMDecoder() }
    @Test func apiKeyStoreRoundtrip() throws { try CoreTestCases.testAPIKeyStoreRoundtrip() }
    @Test func formatSpeed() throws { try CoreTestCases.testFormatSpeed() }
    @Test func audioCallbacksOffMainThread() throws { try CoreTestCases.testAudioCallbacksOffMainThread() }
    @Test func streamingAudioPlayerRealEngine() throws { try CoreTestCases.testStreamingAudioPlayerRealEngine() }
}
#endif
