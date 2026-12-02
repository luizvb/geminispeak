import Carbon
import Foundation
import Observation

public enum GeminiTTSModel: String, CaseIterable, Identifiable, Sendable {
    case flashLite = "gemini-3.8-flash-lite-tts"
    case flash = "gemini-3.8-flash-tts"

    public var id: String { rawValue }

    public var shortLabel: String {
        switch self {
        case .flashLite: return "Lite · Fast"
        case .flash: return "Flash · Studio"
        }
    }

    public var detail: String {
        switch self {
        case .flashLite: return "Fastest & lowest cost (100+ languages)"
        case .flash: return "Highest expressive fidelity (130+ languages)"
        }
    }
}

public struct GeminiVoice: Identifiable, Hashable, Sendable {
    public let name: String
    public let trait: String

    public var id: String { name }
    public var displayLabel: String { "\(name) · \(trait)" }

    public init(name: String, trait: String) {
        self.name = name
        self.trait = trait
    }

    /// Official Gemini 3.8 prebuilt studio voices.
    public static let all: [GeminiVoice] = [
        GeminiVoice(name: "Kore", trait: "Firm"),
        GeminiVoice(name: "Sulafat", trait: "Warm"),
        GeminiVoice(name: "Zephyr", trait: "Bright"),
        GeminiVoice(name: "Puck", trait: "Upbeat"),
        GeminiVoice(name: "Charon", trait: "Informative"),
        GeminiVoice(name: "Aoede", trait: "Breezy"),
        GeminiVoice(name: "Iapetus", trait: "Clear"),
        GeminiVoice(name: "Achird", trait: "Friendly"),
        GeminiVoice(name: "Vindemiatrix", trait: "Gentle"),
        GeminiVoice(name: "Algieba", trait: "Smooth"),
        GeminiVoice(name: "Despina", trait: "Smooth"),
        GeminiVoice(name: "Erinome", trait: "Clear"),
        GeminiVoice(name: "Fenrir", trait: "Excitable"),
        GeminiVoice(name: "Leda", trait: "Youthful"),
        GeminiVoice(name: "Orus", trait: "Firm"),
        GeminiVoice(name: "Callirrhoe", trait: "Easy-going"),
        GeminiVoice(name: "Autonoe", trait: "Bright"),
        GeminiVoice(name: "Enceladus", trait: "Breathy"),
        GeminiVoice(name: "Umbriel", trait: "Easy-going"),
        GeminiVoice(name: "Algenib", trait: "Gravelly"),
        GeminiVoice(name: "Rasalgethi", trait: "Informative"),
        GeminiVoice(name: "Laomedeia", trait: "Upbeat"),
        GeminiVoice(name: "Achernar", trait: "Soft"),
        GeminiVoice(name: "Alnilam", trait: "Firm"),
        GeminiVoice(name: "Schedar", trait: "Even"),
        GeminiVoice(name: "Gacrux", trait: "Mature"),
        GeminiVoice(name: "Pulcherrima", trait: "Forward"),
        GeminiVoice(name: "Zubenelgenubi", trait: "Casual"),
        GeminiVoice(name: "Sadachbia", trait: "Lively"),
        GeminiVoice(name: "Sadaltager", trait: "Knowledgeable")
    ]
}

public enum SpeechStylePreset: String, CaseIterable, Identifiable, Sendable {
    case natural = "natural"
    case calm = "calm"
    case warm = "warm"
    case crisp = "crisp"
    case slow = "slow"
    case custom = "custom"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .natural: return "Natural"
        case .calm: return "Calm & Clear"
        case .warm: return "Warm"
        case .crisp: return "Crisp"
        case .slow: return "Slow & Articulated"
        case .custom: return "Custom…"
        }
    }

    public var defaultInstruction: String? {
        switch self {
        case .natural: return nil
        case .calm: return "calm, clear, and well-paced"
        case .warm: return "warm, friendly, and conversational"
        case .crisp: return "crisp, articulate, and informative"
        case .slow: return "slow, deliberate, and clearly articulated"
        case .custom: return nil
        }
    }
}

public enum HotKeyOption: String, CaseIterable, Identifiable, Sendable {
    case optionEscape = "option_escape"
    case optionSpace = "option_space"
    case controlOptionS = "control_option_s"
    case optionS = "option_s"

    public var id: String { rawValue }

    public var symbol: String {
        switch self {
        case .optionEscape: return "⌥⎋"
        case .optionSpace: return "⌥Space"
        case .controlOptionS: return "⌃⌥S"
        case .optionS: return "⌥S"
        }
    }

    public var label: String {
        switch self {
        case .optionEscape: return "⌥⎋  Option + Esc"
        case .optionSpace: return "⌥␣  Option + Space"
        case .controlOptionS: return "⌃⌥S  Control + Option + S"
        case .optionS: return "⌥S  Option + S"
        }
    }

    public var keyCode: UInt32 {
        switch self {
        case .optionEscape: return UInt32(kVK_Escape)
        case .optionSpace: return UInt32(kVK_Space)
        case .controlOptionS, .optionS: return UInt32(kVK_ANSI_S)
        }
    }

    public var carbonModifiers: UInt32 {
        switch self {
        case .optionEscape, .optionSpace, .optionS:
            return UInt32(optionKey)
        case .controlOptionS:
            return UInt32(controlKey | optionKey)
        }
    }
}

@MainActor
@Observable
public final class AppSettings {
    private enum Keys {
        static let model = "geminispeak.model"
        static let voice = "geminispeak.voice"
        static let speed = "geminispeak.speed"
        static let stylePreset = "geminispeak.stylePreset"
        static let customStyle = "geminispeak.customStyle"
        static let hotKey = "geminispeak.hotKey"
        static let showHUD = "geminispeak.showHUD"
    }

    public nonisolated static let speedSteps: [Double] = [0.85, 1.0, 1.25, 1.5, 1.75, 2.0]

    public nonisolated static func formatSpeed(_ speed: Double) -> String {
        let hundredths = Int((speed * 100).rounded())
        if hundredths % 100 == 0 {
            return "\(hundredths / 100)×"
        } else if hundredths % 10 == 0 {
            return String(format: "%.1f×", speed)
        } else {
            return String(format: "%.2f×", speed)
        }
    }

    private let defaults: UserDefaults

    public var model: GeminiTTSModel {
        didSet { defaults.set(model.rawValue, forKey: Keys.model) }
    }

    public var voiceName: String {
        didSet { defaults.set(voiceName, forKey: Keys.voice) }
    }

    public var playbackSpeed: Double {
        didSet { defaults.set(playbackSpeed, forKey: Keys.speed) }
    }

    public var stylePreset: SpeechStylePreset {
        didSet { defaults.set(stylePreset.rawValue, forKey: Keys.stylePreset) }
    }

    public var customStyle: String {
        didSet { defaults.set(customStyle, forKey: Keys.customStyle) }
    }

    public var hotKey: HotKeyOption {
        didSet { defaults.set(hotKey.rawValue, forKey: Keys.hotKey) }
    }

    public var showFloatingHUD: Bool {
        didSet { defaults.set(showFloatingHUD, forKey: Keys.showHUD) }
    }

    public var resolvedStyleInstruction: String? {
        switch stylePreset {
        case .custom:
            let trimmed = customStyle.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        default:
            return stylePreset.defaultInstruction
        }
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults

        if let raw = defaults.string(forKey: Keys.model), let saved = GeminiTTSModel(rawValue: raw) {
            self.model = saved
        } else {
            self.model = .flashLite
        }

        if let savedVoice = defaults.string(forKey: Keys.voice), !savedVoice.isEmpty {
            self.voiceName = savedVoice
        } else {
            self.voiceName = "Kore"
        }

        let savedSpeed = defaults.double(forKey: Keys.speed)
        self.playbackSpeed = (0.5...2.5).contains(savedSpeed) ? savedSpeed : 1.0

        if let raw = defaults.string(forKey: Keys.stylePreset), let preset = SpeechStylePreset(rawValue: raw) {
            self.stylePreset = preset
        } else {
            self.stylePreset = .natural
        }

        self.customStyle = defaults.string(forKey: Keys.customStyle) ?? ""

        if let raw = defaults.string(forKey: Keys.hotKey), let saved = HotKeyOption(rawValue: raw) {
            self.hotKey = saved
        } else {
            self.hotKey = .optionEscape
        }

        if defaults.object(forKey: Keys.showHUD) != nil {
            self.showFloatingHUD = defaults.bool(forKey: Keys.showHUD)
        } else {
            self.showFloatingHUD = true
        }
    }

    public func cycleSpeed() {
        let currentIndex = Self.speedSteps.firstIndex(where: { abs($0 - playbackSpeed) < 0.05 }) ?? 1
        let nextIndex = (currentIndex + 1) % Self.speedSteps.count
        playbackSpeed = Self.speedSteps[nextIndex]
    }
}
