import AppKit
@preconcurrency import ApplicationServices
import Carbon
import Foundation

public enum SelectionReadError: LocalizedError, Sendable, Equatable {
    case accessibilityNotGranted
    case noSelection

    public var errorDescription: String? {
        switch self {
        case .accessibilityNotGranted:
            return "Enable Accessibility access for GeminiSpeak in System Settings to read selected text."
        case .noSelection:
            return "No selected text found. Highlight some text and press the shortcut again."
        }
    }
}

/// Reads currently selected text from any macOS app via Accessibility API first,
/// falling back to a clipboard-preserving synthetic ⌘C for web/Electron/PDF apps.
@MainActor
public final class SelectionReader {
    public init() {}

    public var isAccessibilityTrusted: Bool {
        AXIsProcessTrusted()
    }

    public func requestAccessibilityPermission() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        let options = [key: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)

        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"),
           NSWorkspace.shared.urlForApplication(toOpen: url) != nil {
            NSWorkspace.shared.open(url)
        }
    }

    public func readClipboardText() -> String? {
        let text = NSPasteboard.general.string(forType: .string)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (text?.isEmpty == false) ? text : nil
    }

    public func readSelectedText() async throws -> String {
        guard isAccessibilityTrusted else {
            throw SelectionReadError.accessibilityNotGranted
        }

        // Tier 1: Direct Accessibility API (instant, never touches clipboard)
        if let axText = readSelectedTextViaAccessibility(), !axText.isEmpty {
            return axText
        }

        // Tier 2: Safe clipboard-preserving synthetic ⌘C fallback
        if let copied = await readSelectedTextViaCopyFallback(), !copied.isEmpty {
            return copied
        }

        throw SelectionReadError.noSelection
    }

    // MARK: - Tier 1: Accessibility API

    private func readSelectedTextViaAccessibility() -> String? {
        let systemWide = AXUIElementCreateSystemWide()
        var focusedRef: CFTypeRef?
        let focusStatus = AXUIElementCopyAttributeValue(
            systemWide,
            kAXFocusedUIElementAttribute as CFString,
            &focusedRef
        )
        guard focusStatus == .success, let focusedElement = focusedRef else {
            return nil
        }

        let element = unsafeDowncast(focusedElement, to: AXUIElement.self)

        // Attempt 1a: Direct kAXSelectedTextAttribute
        var selectedRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextAttribute as CFString,
            &selectedRef
        ) == .success, let str = selectedRef as? String {
            let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }

        // Attempt 1b: Parameterized kAXStringForRangeAttribute using kAXSelectedTextRangeAttribute
        var rangeRef: CFTypeRef?
        if AXUIElementCopyAttributeValue(
            element,
            kAXSelectedTextRangeAttribute as CFString,
            &rangeRef
        ) == .success, let rangeValue = rangeRef {
            var rangeTextRef: CFTypeRef?
            if AXUIElementCopyParameterizedAttributeValue(
                element,
                kAXStringForRangeParameterizedAttribute as CFString,
                rangeValue,
                &rangeTextRef
            ) == .success, let str = rangeTextRef as? String {
                let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return trimmed
                }
            }
        }

        return nil
    }

    // MARK: - Tier 2: Safe ⌘C Fallback with Full Pasteboard Snapshot/Restore

    private func readSelectedTextViaCopyFallback() async -> String? {
        let pasteboard = NSPasteboard.general
        let savedSnapshot = snapshotPasteboard(pasteboard)
        let initialChangeCount = pasteboard.changeCount

        // Wait briefly for the user's Option/Control modifier keys from the hotkey to release
        // so browsers/Electron receive pure ⌘C rather than ⌥⌘C.
        await waitForHotkeyModifiersRelease(maxWaitMilliseconds: 360)

        postSyntheticCopy()

        // Poll until the target app writes to the pasteboard (up to ~300ms)
        var copiedString: String?
        for _ in 0..<20 {
            try? await Task.sleep(for: .milliseconds(15))
            if Task.isCancelled { break }
            if pasteboard.changeCount != initialChangeCount {
                copiedString = pasteboard.string(forType: .string)?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }

        // Always restore the user's original clipboard contents
        restorePasteboard(pasteboard, from: savedSnapshot)

        return (copiedString?.isEmpty == false) ? copiedString : nil
    }

    private func waitForHotkeyModifiersRelease(maxWaitMilliseconds: Int) async {
        let stepMs = 15
        let maxSteps = maxWaitMilliseconds / stepMs
        let blockingFlags: CGEventFlags = [.maskAlternate, .maskControl, .maskShift]

        for _ in 0..<maxSteps {
            let flags = CGEventSource.flagsState(.combinedSessionState)
            if flags.intersection(blockingFlags).isEmpty {
                return
            }
            try? await Task.sleep(for: .milliseconds(stepMs))
            if Task.isCancelled { return }
        }
    }

    private func postSyntheticCopy() {
        guard let source = CGEventSource(stateID: .privateState) else { return }
        let cKeyCode = CGKeyCode(kVK_ANSI_C)

        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: cKeyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: cKeyCode, keyDown: false) else {
            return
        }

        keyDown.flags = .maskCommand
        keyUp.flags = .maskCommand

        keyDown.post(tap: .cghidEventTap)
        keyUp.post(tap: .cghidEventTap)
    }

    private func snapshotPasteboard(_ pasteboard: NSPasteboard) -> [[NSPasteboard.PasteboardType: Data]] {
        guard let items = pasteboard.pasteboardItems else { return [] }
        return items.map { item in
            var dict: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types {
                if let data = item.data(forType: type) {
                    dict[type] = data
                }
            }
            return dict
        }
    }

    private func restorePasteboard(_ pasteboard: NSPasteboard, from snapshot: [[NSPasteboard.PasteboardType: Data]]) {
        pasteboard.clearContents()
        guard !snapshot.isEmpty else { return }

        var restoredItems: [NSPasteboardItem] = []
        for entry in snapshot {
            let item = NSPasteboardItem()
            for (type, data) in entry {
                item.setData(data, forType: type)
            }
            restoredItems.append(item)
        }
        pasteboard.writeObjects(restoredItems)
    }
}
