<div align="center">

# GeminiSpeak

**Minimalist, 100% native macOS text-to-speech powered by Gemini 3.8 TTS.**

Highlight text in any macOS app, press **`⌥⎋` (Option + Esc)**, and hear natural, low-latency streaming speech — no browser tabs, no Electron bloat, zero external dependencies.

![macOS 14+](https://img.shields.io/badge/macOS-14%2B-000000?logo=apple&logoColor=white)
![Swift 6](https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white)
![Gemini 3.8 TTS](https://img.shields.io/badge/Gemini-3.8%20TTS-4285F4?logo=googlegemini&logoColor=white)
![License: MIT](https://img.shields.io/badge/License-MIT-green)

<br />

![GeminiSpeak macOS Overview](docs/assets/hero.png)

</div>

---

## How It Works

![GeminiSpeak 3-Step Workflow](docs/assets/workflow.png)

1. **Select text in any macOS app** — Safari, Chrome, VS Code, Notes, Slack, Mail, or PDFs. GeminiSpeak reads your selection via the macOS Accessibility API first (instant, without touching your clipboard) and falls back automatically to a clipboard-preserving `⌘C` snapshot for web/Electron apps.
2. **Press `⌥⎋` (Option + Esc)** — Starts speaking immediately via a global macOS hotkey. Press `⌥⎋` a second time to stop instantly. *(Switchable to `⌥Space`, `⌃⌥S`, or `⌥S`.)*
3. **Stream 24 kHz audio live** — Calls the Gemini Interactions API (`v1beta/interactions`) with `stream: true` and feeds raw `audio/l16` PCM directly into `AVAudioEngine` so playback starts within milliseconds.

---

## Non-Activating Floating HUD

While GeminiSpeak connects and speaks, a tiny frosted-glass capsule floats discreetly above your screen without ever stealing keyboard focus from your active app:

![GeminiSpeak Floating HUD States](docs/assets/hud-states.png)

- Live audio-reactive waveform bars driven by `AVAudioEngine`
- Click the speed pill (`0.85×`–`2×`) to change playback rate in real time with pitch preservation (`AVAudioUnitTimePitch`)
- One-click **Stop** button (or press `⌥⎋` again) — can be toggled off anytime with the **HUD** checkbox

---

## Features

| Feature | Details |
| :--- | :--- |
| **Native macOS Menu Bar App** | Built with Swift, SwiftUI, AppKit, Carbon, and `AVAudioEngine` (`LSUIElement`, ~1 MB arm64 binary, zero dependencies). |
| **Gemini 3.8 TTS Models** | Choose between **`gemini-3.8-flash-lite-tts`** (default, lowest latency & cost, 100+ languages) and **`gemini-3.8-flash-tts`** (expressive studio fidelity, 130+ languages). |
| **30 Studio Voices & Styles** | Pick from all 30 official Gemini 3.8 prebuilt voices (`Kore`, `Sulafat`, `Zephyr`, `Puck`, `Charon`, …) plus `speech_metadata` style presets or custom direction. |
| **Long Article Support** | Automatically splits long selections on paragraph/sentence boundaries for uninterrupted streaming playback. |
| **Privacy First** | Sends `store: false` on every Gemini request so selections are not retained server-side; API key is stored locally at `~/Library/Application Support/GeminiSpeak/api_key` with `0600` owner-only permissions (or read from `GEMINI_API_KEY`). |
| **Launch at Login** | Right-click the menu bar waveform icon to toggle Launch at Login (`SMAppService`). |

---

## Quick Start

### Requirements

- **macOS 14.0+** (Sonoma or newer)
- **Xcode Command Line Tools** (`xcode-select --install`)
- A **Gemini API Key** from [Google AI Studio](https://aistudio.google.com/apikey)

### Build & Install

```bash
git clone https://github.com/luizvb/geminispeak.git
cd geminispeak

# Build GeminiSpeak.app and install to /Applications
make install

# Launch the app
open /Applications/GeminiSpeak.app
```

Other handy commands:

```bash
make run    # Build dist/GeminiSpeak.app and launch without installing
make test   # Run unit tests (chunking, Gemini TTS schema, SSE parser, PCM decoder, AVAudioEngine)
make clean  # Remove build artifacts
```

---

## First-Time macOS Setup

1. **Add your API key**: Click the **waveform icon** in the macOS menu bar and paste your [Google AI Studio API key](https://aistudio.google.com/apikey) (or export `GEMINI_API_KEY` in your shell). Click **Test Voice** to verify audio immediately.
2. **Grant Accessibility access**: Click **Grant** in the popover to open **System Settings → Privacy & Security → Accessibility**, then enable **GeminiSpeak**.  
   > **Note on rebuilds**: Because local builds are ad-hoc signed, if you rebuild and reinstall `/Applications/GeminiSpeak.app`, select **GeminiSpeak** in Accessibility settings, remove it with **`−`**, and add `/Applications/GeminiSpeak.app` again with **`+`**.
3. **Optional shortcut check**: If macOS's built-in **System Settings → Accessibility → Spoken Content → Speak selection** is enabled on `⌥⎋`, turn it off there or pick another shortcut in GeminiSpeak's menu.

---

## Architecture

```text
Sources/
├── GeminiSpeakCore/
│   ├── Models/
│   │   ├── AppSettings.swift          # Observable settings, 30 voices, models, speed & shortcuts
│   │   └── APIKeyStore.swift          # Owner-only (0600) local key store + GEMINI_API_KEY fallback
│   └── Services/
│       ├── GeminiTTSClient.swift      # Streaming Interactions API REST/SSE client (audio/l16)
│       ├── TextChunker.swift          # Paragraph/sentence chunker for long selections
│       ├── StreamingAudioPlayer.swift # AVAudioEngine + AVAudioPlayerNode + AVAudioUnitTimePitch
│       ├── SelectionReader.swift      # Accessibility AXUIElement + clipboard-safe ⌘C fallback
│       ├── GlobalHotKeyManager.swift  # Carbon RegisterEventHotKey global shortcut handler
│       └── SpeechCoordinator.swift    # State machine coordinating hotkey -> selection -> TTS -> audio
└── GeminiSpeak/
    ├── GeminiSpeakApp.swift           # Menu bar NSStatusItem, NSPopover, and lifecycle
    └── UI/
        ├── MenuBarPopoverView.swift   # Minimalist SwiftUI menu bar interface
        └── FloatingHUDController.swift# Non-activating frosted capsule HUD
```

## License

MIT — see [LICENSE](LICENSE).
