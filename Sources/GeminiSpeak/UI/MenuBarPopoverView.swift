import AppKit
import GeminiSpeakCore
import SwiftUI

struct MenuBarPopoverView: View {
    @Bindable var coordinator: SpeechCoordinator
    let onSpeakSelection: () -> Void
    let onQuit: () -> Void

    @State private var showAPIKeyEditor = false
    @State private var apiKeyDraft = ""
    @State private var apiKeyFeedback: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            headerSection

            if !coordinator.hasAPIKey || showAPIKeyEditor {
                apiKeySection
            }

            if !coordinator.isAccessibilityTrusted {
                accessibilityBanner
            }

            if let hotKeyError = coordinator.hotKeyError {
                inlineNotice(hotKeyError, tint: .orange)
            }

            if case .error(let message) = coordinator.state {
                inlineNotice(message, tint: .orange)
            }

            actionSection

            Divider()

            controlsSection

            Divider()

            footerSection
        }
        .padding(16)
        .frame(width: 344)
        .fixedSize(horizontal: true, vertical: true)
        .onAppear {
            coordinator.refreshStatus()
        }
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 8) {
            Image(systemName: coordinator.state == .speaking ? "speaker.wave.2.fill" : "waveform")
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(coordinator.state.isActive ? Color.accentColor : Color.primary)
                .frame(width: 24, height: 24)
                .background(.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 1) {
                Text("GeminiSpeak")
                    .font(.system(size: 13.5, weight: .semibold))

                if !coordinator.activePreview.isEmpty {
                    Text(coordinator.activePreview)
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer()

            statusPill
        }
    }

    private var statusPill: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(statusDotColor)
                .frame(width: 6, height: 6)
            Text(coordinator.state.shortStatus)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(.primary.opacity(0.06), in: Capsule())
    }

    private var statusDotColor: Color {
        switch coordinator.state {
        case .idle:
            return coordinator.hasAPIKey ? .green : .orange
        case .readingSelection, .synthesizing:
            return .blue
        case .speaking:
            return .accentColor
        case .error:
            return .orange
        }
    }

    // MARK: - Primary Actions

    private var actionSection: some View {
        VStack(spacing: 7) {
            Button {
                onSpeakSelection()
            } label: {
                HStack {
                    Image(systemName: coordinator.state.isActive ? "stop.fill" : "play.fill")
                        .font(.system(size: 11, weight: .semibold))
                    Text(coordinator.state.isActive ? "Stop Speaking" : "Speak Selection")
                        .font(.system(size: 12.5, weight: .semibold))
                    Spacer()
                    Text(coordinator.settings.hotKey.symbol)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(coordinator.state.isActive ? .red : .accentColor)
            .disabled(!coordinator.hasAPIKey)

            HStack(spacing: 8) {
                Button {
                    coordinator.speakClipboard()
                } label: {
                    Label("Clipboard", systemImage: "doc.on.clipboard")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3)
                }
                .buttonStyle(.bordered)
                .disabled(!coordinator.hasAPIKey)

                Button {
                    coordinator.speakSample()
                } label: {
                    Label("Test Voice", systemImage: "waveform.path")
                        .font(.system(size: 11.5, weight: .medium))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 3)
                }
                .buttonStyle(.bordered)
                .disabled(!coordinator.hasAPIKey)
            }
        }
    }

    // MARK: - Minimalist Controls

    private var controlsSection: some View {
        @Bindable var settings = coordinator.settings

        return VStack(alignment: .leading, spacing: 10) {
            // Voice
            controlRow("Voice") {
                FullWidthPopUpPicker(
                    items: GeminiVoice.all.map { ($0.name, $0.displayLabel) },
                    selection: $settings.voiceName
                )
            }

            // Model
            controlRow("Model") {
                Picker("", selection: $settings.model) {
                    ForEach(GeminiTTSModel.allCases) { model in
                        Text(model.shortLabel).tag(model)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(maxWidth: .infinity)
            }

            // Speed
            controlRow("Speed") {
                HStack(spacing: 4) {
                    ForEach(AppSettings.speedSteps, id: \.self) { step in
                        let isSelected = abs(settings.playbackSpeed - step) < 0.01
                        Button {
                            coordinator.updateSpeed(step)
                        } label: {
                            Text(AppSettings.formatSpeed(step))
                                .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium, design: .rounded))
                                .monospacedDigit()
                                .lineLimit(1)
                                .fixedSize(horizontal: true, vertical: false)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 4)
                                .frame(maxWidth: .infinity)
                                .background(
                                    isSelected ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.07),
                                    in: RoundedRectangle(cornerRadius: 6)
                                )
                                .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity)
            }

            // Style
            controlRow("Style") {
                FullWidthPopUpPicker(
                    items: SpeechStylePreset.allCases.map { ($0, $0.label) },
                    selection: $settings.stylePreset
                )
            }

            if settings.stylePreset == .custom {
                TextField("e.g. calm, warm podcast narrator", text: $settings.customStyle)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
            }

            // Global Shortcut
            controlRow("Shortcut") {
                FullWidthPopUpPicker(
                    items: HotKeyOption.allCases.map { ($0, $0.label) },
                    selection: Binding(
                        get: { coordinator.settings.hotKey },
                        set: { coordinator.updateHotKey($0) }
                    )
                )
            }
        }
    }

    private func controlRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 56, alignment: .leading)
            content()
        }
    }

    // MARK: - API Key & Permissions

    private var apiKeySection: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Gemini API Key")
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                if coordinator.apiKeySource == .environment {
                    Text("Using env var")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.secondary)
                } else if coordinator.apiKeySource == .savedFile {
                    Text("Saved")
                        .font(.system(size: 10.5))
                        .foregroundStyle(.green)
                }
            }

            HStack(spacing: 6) {
                SecureField("Paste AIza… key", text: $apiKeyDraft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11.5))
                    .onSubmit(saveAPIKey)

                Button("Save", action: saveAPIKey)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack {
                Link("Get key at AI Studio ↗", destination: URL(string: "https://aistudio.google.com/apikey")!)
                    .font(.system(size: 10.5))

                Spacer()

                if coordinator.apiKeySource == .savedFile {
                    Button("Clear", role: .destructive) {
                        try? coordinator.clearAPIKey()
                        apiKeyDraft = ""
                        apiKeyFeedback = nil
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.red)
                }

                if coordinator.hasAPIKey {
                    Button("Done") {
                        showAPIKeyEditor = false
                        apiKeyDraft = ""
                        apiKeyFeedback = nil
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.secondary)
                }
            }

            if let apiKeyFeedback {
                Text(apiKeyFeedback)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.orange)
            }
        }
        .padding(10)
        .background(.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8))
    }

    private var accessibilityBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "hand.raised.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Accessibility access needed")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("If already ON, remove (−) and re-add GeminiSpeak after updates.")
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Button("Grant") {
                    coordinator.requestAccessibilityPermission()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(9)
        .background(Color.orange.opacity(0.11), in: RoundedRectangle(cornerRadius: 8))
    }

    private func inlineNotice(_ text: String, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11))
                .foregroundStyle(tint)
                .padding(.top, 1)
            Text(text)
                .font(.system(size: 11))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 7))
    }

    // MARK: - Footer

    private var footerSection: some View {
        @Bindable var settings = coordinator.settings

        return HStack(spacing: 10) {
            Button {
                showAPIKeyEditor.toggle()
            } label: {
                Label("API Key", systemImage: coordinator.hasAPIKey ? "key.fill" : "key")
                    .font(.system(size: 11))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            Toggle(isOn: $settings.showFloatingHUD) {
                Text("HUD")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .toggleStyle(.checkbox)
            .controlSize(.small)

            Spacer()

            Button("Quit") {
                onQuit()
            }
            .buttonStyle(.plain)
            .font(.system(size: 11, weight: .medium))
            .foregroundStyle(.secondary)
            .keyboardShortcut("q", modifiers: .command)
        }
    }

    private func saveAPIKey() {
        let trimmed = apiKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        do {
            try coordinator.saveAPIKey(trimmed)
            apiKeyDraft = ""
            apiKeyFeedback = nil
            showAPIKeyEditor = false
        } catch {
            apiKeyFeedback = error.localizedDescription
        }
    }
}

/// Native macOS NSPopUpButton that reliably expands to fill its column width.
private struct FullWidthPopUpPicker<Value: Hashable>: NSViewRepresentable {
    let items: [(Value, String)]
    @Binding var selection: Value

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NSPopUpButton {
        let button = NSPopUpButton(frame: .zero, pullsDown: false)
        button.setContentHuggingPriority(.defaultLow, for: .horizontal)
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.target = context.coordinator
        button.action = #selector(Coordinator.selectionChanged(_:))
        rebuildItems(on: button)
        return button
    }

    func updateNSView(_ button: NSPopUpButton, context: Context) {
        context.coordinator.parent = self
        let currentTitles = button.itemTitles
        let desiredTitles = items.map(\.1)
        if currentTitles != desiredTitles {
            rebuildItems(on: button)
        }
        if let idx = items.firstIndex(where: { $0.0 == selection }), button.indexOfSelectedItem != idx {
            button.selectItem(at: idx)
        }
    }

    private func rebuildItems(on button: NSPopUpButton) {
        button.removeAllItems()
        for (_, title) in items {
            button.addItem(withTitle: title)
        }
        if let idx = items.firstIndex(where: { $0.0 == selection }) {
            button.selectItem(at: idx)
        }
    }

    @MainActor
    final class Coordinator: NSObject {
        var parent: FullWidthPopUpPicker

        init(parent: FullWidthPopUpPicker) {
            self.parent = parent
        }

        @objc func selectionChanged(_ sender: NSPopUpButton) {
            let idx = sender.indexOfSelectedItem
            guard parent.items.indices.contains(idx) else { return }
            parent.selection = parent.items[idx].0
        }
    }
}
