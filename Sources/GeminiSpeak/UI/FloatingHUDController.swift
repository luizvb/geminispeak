import AppKit
import GeminiSpeakCore
import SwiftUI

private final class NonActivatingHUDPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class FloatingHUDController {
    private let coordinator: SpeechCoordinator
    private var panel: NonActivatingHUDPanel?
    private var hideWorkItem: DispatchWorkItem?

    init(coordinator: SpeechCoordinator) {
        self.coordinator = coordinator
    }

    func update(for state: SpeechState) {
        switch state {
        case .idle:
            hide()
        case .readingSelection, .synthesizing, .speaking:
            if coordinator.settings.showFloatingHUD {
                show()
            } else {
                hide()
            }
        case .error:
            // Always surface errors briefly so the user gets immediate feedback after pressing ⌥⎋
            show()
        }
    }

    private func ensurePanel() -> NonActivatingHUDPanel {
        if let panel { return panel }

        let newPanel = NonActivatingHUDPanel(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 44),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        newPanel.isFloatingPanel = true
        newPanel.level = .statusBar
        newPanel.backgroundColor = .clear
        newPanel.isOpaque = false
        newPanel.hasShadow = true
        newPanel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        newPanel.hidesOnDeactivate = false
        newPanel.ignoresMouseEvents = false
        newPanel.alphaValue = 0

        let hosting = NSHostingView(rootView: FloatingHUDView(coordinator: coordinator))
        hosting.translatesAutoresizingMaskIntoConstraints = false
        newPanel.contentView = hosting

        self.panel = newPanel
        return newPanel
    }

    private func show() {
        hideWorkItem?.cancel()
        hideWorkItem = nil

        let panel = ensurePanel()
        reposition(panel)
        DispatchQueue.main.async { [weak self, weak panel] in
            guard let self, let panel else { return }
            self.reposition(panel)
        }

        if !panel.isVisible {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().alphaValue = 1
        }
    }

    private func hide() {
        guard let panel, panel.isVisible else { return }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.16
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().alphaValue = 0
        } completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, self.coordinator.state == .idle else { return }
                self.panel?.orderOut(nil)
            }
        }
    }

    private func reposition(_ panel: NSPanel) {
        let mouseLocation = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouseLocation, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first

        guard let visibleFrame = screen?.visibleFrame else { return }

        if let hosting = panel.contentView {
            hosting.layoutSubtreeIfNeeded()
            let fitting = hosting.fittingSize
            let width = max(180, min(420, fitting.width))
            let height = max(40, fitting.height)
            let x = visibleFrame.midX - (width / 2)
            let y = visibleFrame.minY + 26
            panel.setFrame(NSRect(x: round(x), y: round(y), width: round(width), height: round(height)), display: true)
        }
    }
}

private struct FloatingHUDView: View {
    let coordinator: SpeechCoordinator

    var body: some View {
        HStack(spacing: 10) {
            leadingVisual

            statusContent

            trailingAction
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(.primary.opacity(0.14), lineWidth: 0.75)
        )
        .fixedSize()
        .padding(4)
    }

    @ViewBuilder
    private var leadingVisual: some View {
        switch coordinator.state {
        case .readingSelection, .synthesizing:
            ProgressView()
                .controlSize(.small)
                .scaleEffect(0.8)
                .frame(width: 18, height: 18)

        case .speaking:
            AudioLevelBarsView(level: coordinator.audioLevel)
                .frame(width: 20, height: 16)

        case .error:
            Image(systemName: "exclamationmark.circle.fill")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.orange)

        case .idle:
            EmptyView()
        }
    }

    @ViewBuilder
    private var statusContent: some View {
        switch coordinator.state {
        case .readingSelection:
            Text("Reading selection…")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)

        case .synthesizing:
            Text("Gemini speaking…")
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(.primary)

        case .speaking:
            HStack(spacing: 8) {
                Text(coordinator.settings.voiceName)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(.primary)

                Button {
                    coordinator.cycleSpeed()
                } label: {
                    Text(AppSettings.formatSpeed(coordinator.settings.playbackSpeed))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.primary.opacity(0.08), in: Capsule())
                }
                .buttonStyle(.plain)
                .help("Click to change playback speed")
            }

        case .error(let message):
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .frame(maxWidth: 300, alignment: .leading)

        case .idle:
            EmptyView()
        }
    }

    @ViewBuilder
    private var trailingAction: some View {
        switch coordinator.state {
        case .readingSelection, .synthesizing, .speaking:
            Button {
                coordinator.stop()
            } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.primary)
                    .frame(width: 22, height: 22)
                    .background(.primary.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
            .help("Stop (\(coordinator.settings.hotKey.symbol))")

        case .error:
            Button {
                coordinator.stop()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
            }
            .buttonStyle(.plain)

        case .idle:
            EmptyView()
        }
    }
}

private struct AudioLevelBarsView: View {
    let level: Float

    private let weights: [Double] = [0.55, 1.0, 0.78, 0.45]

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<weights.count, id: \.self) { index in
                let active = max(0.18, min(1.0, Double(level) * weights[index] + 0.16))
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 3, height: max(4, active * 16))
            }
        }
        .animation(.easeOut(duration: 0.08), value: level)
    }
}
