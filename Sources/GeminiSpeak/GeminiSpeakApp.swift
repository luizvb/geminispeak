import AppKit
import GeminiSpeakCore
import SwiftUI

@main
struct GeminiSpeakMain {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var coordinator: SpeechCoordinator!
    private var hudController: FloatingHUDController!
    private var iconAnimationTimer: Timer?
    private var iconFrameIndex = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        coordinator = SpeechCoordinator()
        hudController = FloatingHUDController(coordinator: coordinator)

        coordinator.onStateChange = { [weak self] state in
            self?.updateStatusIcon(for: state)
            self?.hudController.update(for: state)
        }

        setupStatusItem()
        setupPopover()
        updateStatusIcon(for: coordinator.state)

        // If first launch without an API key, open the popover automatically for instant setup
        if !coordinator.hasAPIKey {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.openPopover()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        iconAnimationTimer?.invalidate()
        coordinator?.stop()
    }

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(handleStatusBarClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.toolTip = "GeminiSpeak (\(coordinator.settings.hotKey.symbol))"
        }
        statusItem = item
    }

    private func setupPopover() {
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self

        let hosting = NSHostingController(
            rootView: MenuBarPopoverView(
                coordinator: coordinator,
                onSpeakSelection: { [weak self] in
                    self?.speakSelectionFromUI()
                },
                onQuit: { NSApplication.shared.terminate(nil) }
            )
        )
        hosting.sizingOptions = .preferredContentSize
        pop.contentViewController = hosting
        popover = pop
    }

    @objc private func handleStatusBarClick(_ sender: NSStatusBarButton) {
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }

        if event.type == .rightMouseUp || event.modifierFlags.contains(.control) {
            showContextMenu()
        } else {
            togglePopover()
        }
    }

    private func togglePopover() {
        guard let popover else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            openPopover()
        }
    }

    private func openPopover() {
        guard let button = statusItem?.button, let popover else { return }
        coordinator.refreshStatus()
        if let hosting = popover.contentViewController {
            hosting.view.layoutSubtreeIfNeeded()
            let fitting = hosting.view.fittingSize
            if fitting.width > 0 && fitting.height > 0 {
                popover.contentSize = fitting
            }
        }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func showContextMenu() {
        let menu = NSMenu()

        let primaryTitle = coordinator.state.isActive
            ? "Stop Speaking (\(coordinator.settings.hotKey.symbol))"
            : "Speak Selection (\(coordinator.settings.hotKey.symbol))"
        let speakItem = NSMenuItem(title: primaryTitle, action: #selector(menuToggleSpeak), keyEquivalent: "")
        speakItem.target = self
        menu.addItem(speakItem)

        let clipboardItem = NSMenuItem(title: "Speak Clipboard", action: #selector(menuSpeakClipboard), keyEquivalent: "")
        clipboardItem.target = self
        menu.addItem(clipboardItem)

        menu.addItem(.separator())

        let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(menuToggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = coordinator.isLaunchAtLoginEnabled ? .on : .off
        menu.addItem(loginItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(title: "Quit GeminiSpeak", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
        statusItem?.button?.performClick(nil)
        statusItem?.menu = nil
    }

    @objc private func menuToggleSpeak() {
        speakSelectionFromUI()
    }

    private func speakSelectionFromUI() {
        if coordinator.state.isActive {
            coordinator.stop()
            return
        }
        popover?.performClose(nil)
        NSApp.hide(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.14) { [weak self] in
            self?.coordinator.toggleSpeakSelection()
        }
    }

    @objc private func menuSpeakClipboard() {
        coordinator.speakClipboard()
    }

    @objc private func menuToggleLaunchAtLogin() {
        coordinator.setLaunchAtLogin(!coordinator.isLaunchAtLoginEnabled)
    }

    @objc private func menuQuit() {
        NSApplication.shared.terminate(nil)
    }

    private func updateStatusIcon(for state: SpeechState) {
        iconAnimationTimer?.invalidate()
        iconAnimationTimer = nil

        guard let button = statusItem?.button else { return }
        button.toolTip = "GeminiSpeak (\(coordinator.settings.hotKey.symbol))"

        switch state {
        case .idle:
            setSymbol("waveform", on: button)

        case .readingSelection, .synthesizing:
            let frames = ["ellipsis", "waveform.path.ecg", "waveform"]
            iconFrameIndex = 0
            setSymbol(frames[0], on: button)
            iconAnimationTimer = Timer.scheduledTimer(withTimeInterval: 0.35, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let btn = self.statusItem?.button else { return }
                    self.iconFrameIndex = (self.iconFrameIndex + 1) % frames.count
                    self.setSymbol(frames[self.iconFrameIndex], on: btn)
                }
            }

        case .speaking:
            let frames = ["speaker.wave.1.fill", "speaker.wave.2.fill", "speaker.wave.3.fill", "speaker.wave.2.fill"]
            iconFrameIndex = 0
            setSymbol(frames[0], on: button)
            iconAnimationTimer = Timer.scheduledTimer(withTimeInterval: 0.28, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, let btn = self.statusItem?.button else { return }
                    self.iconFrameIndex = (self.iconFrameIndex + 1) % frames.count
                    self.setSymbol(frames[self.iconFrameIndex], on: btn)
                }
            }

        case .error:
            setSymbol("waveform.badge.exclamationmark", on: button)
        }
    }

    private func setSymbol(_ name: String, on button: NSStatusBarButton) {
        let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let image = NSImage(systemSymbolName: name, accessibilityDescription: "GeminiSpeak")?
            .withSymbolConfiguration(config)
        image?.isTemplate = true
        button.image = image
    }
}
