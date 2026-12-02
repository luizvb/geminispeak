import Carbon
import Foundation

/// Registers a global macOS hotkey via Carbon RegisterEventHotKey (no Input Monitoring permission needed).
@MainActor
public final class GlobalHotKeyManager {
    private static let signature: OSType = 0x4753_504B // 'GSPK'
    private static let hotKeyIDValue: UInt32 = 1

    private nonisolated(unsafe) var hotKeyRef: EventHotKeyRef?
    private nonisolated(unsafe) var eventHandlerRef: EventHandlerRef?
    private var onTrigger: (() -> Void)?

    public private(set) var registrationError: String?

    public init() {}

    deinit {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }

    @discardableResult
    public func register(option: HotKeyOption, onTrigger: @escaping () -> Void) -> Bool {
        self.onTrigger = onTrigger
        unregisterCurrentHotKey()
        installHandlerIfNeeded()

        let hotKeyID = EventHotKeyID(signature: Self.signature, id: Self.hotKeyIDValue)
        var newRef: EventHotKeyRef?
        let status = RegisterEventHotKey(
            option.keyCode,
            option.carbonModifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &newRef
        )

        if status == noErr, let newRef {
            hotKeyRef = newRef
            registrationError = nil
            return true
        } else {
            hotKeyRef = nil
            if option == .optionEscape {
                registrationError = "⌥⎋ is already in use (check System Settings → Accessibility → Spoken Content) or pick another shortcut."
            } else {
                registrationError = "Shortcut \(option.symbol) could not be registered (code \(status)). Try another shortcut."
            }
            return false
        }
    }

    public func unregister() {
        unregisterCurrentHotKey()
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
            self.eventHandlerRef = nil
        }
    }

    private func unregisterCurrentHotKey() {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
            self.hotKeyRef = nil
        }
    }

    private func installHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }

        var eventType = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        var handlerRef: EventHandlerRef?
        let status = InstallEventHandler(
            GetApplicationEventTarget(),
            { _, event, userData -> OSStatus in
                guard let userData, let event else { return OSStatus(eventNotHandledErr) }
                var pressedID = EventHotKeyID()
                let paramStatus = GetEventParameter(
                    event,
                    EventParamName(kEventParamDirectObject),
                    EventParamType(typeEventHotKeyID),
                    nil,
                    MemoryLayout<EventHotKeyID>.size,
                    nil,
                    &pressedID
                )
                guard paramStatus == noErr,
                      pressedID.signature == GlobalHotKeyManager.signature,
                      pressedID.id == GlobalHotKeyManager.hotKeyIDValue else {
                    return OSStatus(eventNotHandledErr)
                }

                let manager = Unmanaged<GlobalHotKeyManager>.fromOpaque(userData).takeUnretainedValue()
                Task { @MainActor in
                    manager.handleHotKeyPressed()
                }
                return noErr
            },
            1,
            &eventType,
            selfPtr,
            &handlerRef
        )

        if status == noErr {
            eventHandlerRef = handlerRef
        }
    }

    private func handleHotKeyPressed() {
        onTrigger?()
    }
}
