import Foundation

public struct TTSAudioChunk: Sendable, Equatable {
    public let pcmData: Data
    public let sampleRate: Int
    public let channels: Int

    public init(pcmData: Data, sampleRate: Int = 24000, channels: Int = 1) {
        self.pcmData = pcmData
        self.sampleRate = sampleRate
        self.channels = channels
    }
}

public enum GeminiTTSError: LocalizedError, Sendable, Equatable {
    case missingAPIKey
    case invalidResponse
    case httpError(statusCode: Int, message: String)
    case streamError(code: String?, message: String)
    case emptyAudio

    public var errorDescription: String? {
        switch self {
        case .missingAPIKey:
            return "Add your Gemini API key in the menu bar to start speaking."
        case .invalidResponse:
            return "Unexpected response from Gemini API."
        case .httpError(let statusCode, let message):
            switch statusCode {
            case 401, 403:
                return "Invalid or unauthorized Gemini API key (\(statusCode))."
            case 429:
                return "Gemini API rate limit reached. Please wait a moment."
            default:
                return message.isEmpty ? "Gemini API error (HTTP \(statusCode))." : message
            }
        case .streamError(_, let message):
            return message.isEmpty ? "Gemini streaming error." : message
        case .emptyAudio:
            return "Gemini returned no audio for the selected text."
        }
    }
}

public enum ParsedSSEEvent: Sendable, Equatable {
    case ignore
    case audio(TTSAudioChunk)
    case completed
    case error(code: String?, message: String)
}

/// Pure Foundation streaming client for Gemini 3.8 TTS via the Interactions API (v1beta).
public final class GeminiTTSClient: Sendable {
    public static let endpoint = URL(string: "https://generativelanguage.googleapis.com/v1beta/interactions")!
    public static let defaultSampleRate = 24_000

    private let session: URLSession

    public init(session: URLSession? = nil) {
        if let session {
            self.session = session
        } else {
            let config = URLSessionConfiguration.default
            config.timeoutIntervalForRequest = 30
            config.timeoutIntervalForResource = 300
            config.waitsForConnectivity = false
            self.session = URLSession(configuration: config)
        }
    }

    public func streamSpeech(
        text: String,
        apiKey: String,
        model: GeminiTTSModel,
        voice: String,
        style: String? = nil,
        sampleRate: Int = defaultSampleRate
    ) -> AsyncThrowingStream<TTSAudioChunk, Error> {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    guard !trimmedKey.isEmpty else {
                        throw GeminiTTSError.missingAPIKey
                    }

                    let body = try Self.buildRequestBody(
                        text: text,
                        model: model,
                        voice: voice,
                        style: style,
                        sampleRate: sampleRate
                    )

                    var request = URLRequest(url: Self.endpoint)
                    request.httpMethod = "POST"
                    request.setValue(trimmedKey, forHTTPHeaderField: "x-goog-api-key")
                    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                    request.setValue("text/event-stream", forHTTPHeaderField: "Accept")
                    request.httpBody = body

                    let (bytes, response) = try await session.bytes(for: request)
                    guard let http = response as? HTTPURLResponse else {
                        throw GeminiTTSError.invalidResponse
                    }

                    guard (200...299).contains(http.statusCode) else {
                        var errorBytes = Data()
                        for try await byte in bytes {
                            errorBytes.append(byte)
                            if errorBytes.count >= 16_384 { break }
                        }
                        let message = Self.extractErrorMessage(from: errorBytes)
                        throw GeminiTTSError.httpError(statusCode: http.statusCode, message: message)
                    }

                    var receivedAnyAudio = false
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        switch Self.parseSSELine(line, defaultSampleRate: sampleRate) {
                        case .ignore:
                            continue
                        case .audio(let chunk):
                            receivedAnyAudio = true
                            continuation.yield(chunk)
                        case .completed:
                            break
                        case .error(let code, let message):
                            throw GeminiTTSError.streamError(code: code, message: message)
                        }
                    }

                    if !receivedAnyAudio {
                        throw GeminiTTSError.emptyAudio
                    }
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    // MARK: - Request & SSE Codec (Testable)

    public static func buildRequestBody(
        text: String,
        model: GeminiTTSModel,
        voice: String,
        style: String? = nil,
        sampleRate: Int = defaultSampleRate
    ) throws -> Data {
        let trimmedStyle = style?.trimmingCharacters(in: .whitespacesAndNewlines)
        let annotations: [SpeechMetadataAnnotation]? = {
            if let s = trimmedStyle, !s.isEmpty {
                return [SpeechMetadataAnnotation(style: s)]
            }
            return nil
        }()

        let payload = InteractionsTTSRequest(
            model: model.rawValue,
            input: [
                UserInputStep(
                    content: [
                        TextContentBlock(
                            text: text,
                            annotations: annotations
                        )
                    ]
                )
            ],
            responseFormat: AudioResponseFormat(
                mimeType: "audio/l16",
                sampleRate: sampleRate
            ),
            generationConfig: GenerationConfig(
                speechConfig: [
                    SpeechConfigItem(voice: voice)
                ]
            ),
            store: false,
            stream: true
        )

        let encoder = JSONEncoder()
        return try encoder.encode(payload)
    }

    public static func parseSSELine(_ line: String, defaultSampleRate: Int = defaultSampleRate) -> ParsedSSEEvent {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("data:") else { return .ignore }

        let payloadString = trimmed.dropFirst(5).trimmingCharacters(in: .whitespaces)
        guard !payloadString.isEmpty, payloadString != "[DONE]",
              let payloadData = payloadString.data(using: .utf8) else {
            return .ignore
        }

        guard let envelope = try? JSONDecoder().decode(SSEEventEnvelope.self, from: payloadData) else {
            return .ignore
        }

        switch envelope.eventType {
        case "step.delta":
            guard let delta = envelope.delta,
                  delta.type == "audio",
                  let base64 = delta.data,
                  let pcmData = Data(base64Encoded: base64, options: .ignoreUnknownCharacters),
                  !pcmData.isEmpty else {
                return .ignore
            }
            let rate = delta.sampleRate ?? defaultSampleRate
            let channels = max(1, delta.channels ?? 1)
            return .audio(TTSAudioChunk(pcmData: pcmData, sampleRate: rate, channels: channels))

        case "interaction.completed":
            return .completed

        case "error":
            return .error(
                code: envelope.error?.code,
                message: envelope.error?.message ?? "Unknown Gemini API error"
            )

        default:
            return .ignore
        }
    }

    public static func extractErrorMessage(from data: Data) -> String {
        if let decoded = try? JSONDecoder().decode(APIErrorWrapper.self, from: data),
           let message = decoded.error?.message, !message.isEmpty {
            return message
        }
        if let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !text.isEmpty {
            return String(text.prefix(240))
        }
        return ""
    }
}

// MARK: - Wire Schemas

private struct InteractionsTTSRequest: Encodable {
    let model: String
    let input: [UserInputStep]
    let responseFormat: AudioResponseFormat
    let generationConfig: GenerationConfig
    let store: Bool
    let stream: Bool

    enum CodingKeys: String, CodingKey {
        case model
        case input
        case responseFormat = "response_format"
        case generationConfig = "generation_config"
        case store
        case stream
    }
}

private struct UserInputStep: Encodable {
    let type = "user_input"
    let content: [TextContentBlock]
}

private struct TextContentBlock: Encodable {
    let type = "text"
    let text: String
    let annotations: [SpeechMetadataAnnotation]?
}

private struct SpeechMetadataAnnotation: Encodable {
    let type = "speech_metadata"
    let style: String
}

private struct AudioResponseFormat: Encodable {
    let type = "audio"
    let mimeType: String
    let sampleRate: Int

    enum CodingKeys: String, CodingKey {
        case type
        case mimeType = "mime_type"
        case sampleRate = "sample_rate"
    }
}

private struct GenerationConfig: Encodable {
    let speechConfig: [SpeechConfigItem]

    enum CodingKeys: String, CodingKey {
        case speechConfig = "speech_config"
    }
}

private struct SpeechConfigItem: Encodable {
    let voice: String
}

private struct SSEEventEnvelope: Decodable {
    let eventType: String?
    let delta: SSEDeltaPayload?
    let error: APIErrorBody?

    enum CodingKeys: String, CodingKey {
        case eventType = "event_type"
        case delta
        case error
    }
}

private struct SSEDeltaPayload: Decodable {
    let type: String?
    let data: String?
    let mimeType: String?
    let sampleRate: Int?
    let channels: Int?

    enum CodingKeys: String, CodingKey {
        case type
        case data
        case mimeType = "mime_type"
        case sampleRate = "sample_rate"
        case channels
    }
}

private struct APIErrorWrapper: Decodable {
    let error: APIErrorBody?
}

private struct APIErrorBody: Decodable {
    let code: String?
    let message: String?

    enum CodingKeys: String, CodingKey {
        case code
        case message
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.message = try? container.decodeIfPresent(String.self, forKey: .message)
        if let strCode = try? container.decodeIfPresent(String.self, forKey: .code) {
            self.code = strCode
        } else if let intCode = try? container.decodeIfPresent(Int.self, forKey: .code) {
            self.code = String(intCode)
        } else {
            self.code = nil
        }
    }
}
