import Foundation

public enum APIKeySource: Sendable, Equatable {
    case savedFile
    case environment
    case missing
}

/// Stores the Gemini API key in ~/Library/Application Support/GeminiSpeak/api_key
/// with owner-only POSIX 0600 permissions, falling back to GEMINI_API_KEY / GOOGLE_API_KEY.
public final class APIKeyStore: Sendable {
    private let fileURL: URL

    public init(fileURL: URL? = nil) {
        if let fileURL {
            self.fileURL = fileURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
            self.fileURL = appSupport
                .appendingPathComponent("GeminiSpeak", isDirectory: true)
                .appendingPathComponent("api_key", isDirectory: false)
        }
    }

    public func loadKey() -> (key: String?, source: APIKeySource) {
        if let saved = try? String(contentsOf: fileURL, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !saved.isEmpty {
            return (saved, .savedFile)
        }

        let env = ProcessInfo.processInfo.environment
        if let envKey = env["GEMINI_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines), !envKey.isEmpty {
            return (envKey, .environment)
        }
        if let googleKey = env["GOOGLE_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines), !googleKey.isEmpty {
            return (googleKey, .environment)
        }

        return (nil, .missing)
    }

    public func saveKey(_ rawKey: String) throws {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else {
            try deleteKey()
            return
        }

        let dir = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(
            at: dir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        try key.write(to: fileURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    public func deleteKey() throws {
        if FileManager.default.fileExists(atPath: fileURL.path) {
            try FileManager.default.removeItem(at: fileURL)
        }
    }
}
