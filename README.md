<p align="center">
  <img src="docs/hero.svg" alt="RecAnalytiX" width="100%">
</p>

<h1 align="center">RecAnalytiX</h1>

<p align="center">
  <a href="https://github.com/romangalaxys10-spec/RecAnalytiX/releases"><img alt="release" src="https://img.shields.io/github/v/release/romangalaxys10-spec/RecAnalytiX?label=release&color=ff3d71"></a>
  <a href="LICENSE"><img alt="license" src="https://img.shields.io/badge/license-MIT-3b0d63"></a>
  <img alt="platform" src="https://img.shields.io/badge/macOS-14%2B-000000?logo=apple">
  <img alt="rust" src="https://img.shields.io/badge/Rust-1.100-DEA584?logo=rust">
  <img alt="swift" src="https://img.shields.io/badge/Swift-5.10-F05138?logo=swift">
</p>

**RecAnalytiX** is a standalone native macOS meeting recorder. Press Record, capture the microphone to AAC/m4a (optionally system audio for Zoom/Teams remote participants), keep notes and instructions on each recording, then run an explicit AI pass for transcript, outline, decisions, action items, analysis, and a recording-specific Q&A panel.

One app. Rust core, Swift shell. No telemetry. No silent upload. Keys in the login Keychain.

---

## Why

Most meeting tools want a cloud account, a subscription, and your audio. RecAnalytiX records on your Mac, stores notes and transcripts in `~/Library/Application Support/RecAnalytiX/`, and only talks to an AI provider when you press **Process**.

## Features

| | |
|---|---|
| 🎙️ **Record** | Mic AAC/m4a, timer, level meter, consent gate. Optional system-audio track (ScreenCaptureKit, audio only). |
| 📝 **Notes** | Editable title, About, Instructions (English), participants. Saved per recording. |
| 🔌 **Providers** | OpenAI, Groq, Gemini, OpenRouter, Anthropic, Ollama, LM Studio, Mock. Separate STT and chat. Fetch models or type ids. |
| 🔐 **Keys** | Login Keychain. Never logged, never in the Rust core. |
| 🧠 **Analysis** | Transcript, outline, decisions, actions, analysis. Citations `[mm:ss]` kept only if the time exists in the transcript. |
| 💬 **Chat** | Recording-specific Q&A, grounded in that transcript. |
| 📤 **Export** | Native share sheet, markdown, copy packs for ZCode / Gemini / GPT. RecAnalytiX does not upload by itself. |
| 🧙 **Wizard** | First run: mic (drag / Repair), Accessibility drag, Screen Recording drag, provider, tour, offline demo. |
| 🔄 **Live update** | Checks GitHub Releases. Offers the `.app.zip`. Never silent-replaces the running app. |
| 🦀 **Core** | Rust 1.100, std only, zero third-party crates. C ABI (`recanalyx_call`). |

## Install

### Download
Grab `RecAnalytiX.app.zip` from [Releases](https://github.com/romangalaxys10-spec/RecAnalytiX/releases), unzip, drag to `/Applications`.

First launch: right-click, **Open**, if Gatekeeper flags the ad-hoc signature.

### Build from source
```bash
git clone https://github.com/romangalaxys10-spec/RecAnalytiX.git
cd RecAnalytiX
scripts/build-app.sh
```

### Applications / Launchpad
After you drag the app to `/Applications`, it appears in the macOS Apps drawer (Launchpad). `scripts/install-app.sh` does the same copy on this Mac.

## First run

A six-step wizard walks mic, Accessibility, optional Screen Recording (system audio), provider + model, a five-move tour, and an offline demo.

- **Microphone** is the permission used for recording.
- **Accessibility** is drag-and-drop / System Settings. RecAnalytiX does not click that pane and does not control other apps.
- **Screen Recording** is optional, audio-only, and only if you tick "Also capture system audio".
- **Repair** uses `tccutil reset Microphone com.recanalytix.app` (RecAnalytiX only), then asks macOS again. If you press Record while a permission is broken, the wizard opens on the mic step by itself.

Replay: menu **View > Run setup wizard again**.

## Use

1. Type a title, tick participant consent, press **Record**. Stop saves `audio.m4a`.
2. Open the recording. Edit **About**, **Instructions**, participants. Save notes.
3. **Settings**: pick speech-to-text and chat providers, add keys, fetch models.
4. **Process**. A disclosure names the audio host and text host before anything is sent.
5. Tabs: Transcript, Outline, Decisions, Actions, Analysis, Chat, Export.
6. **Chat** answers from that recording. Unverified `[mm:ss]` is labeled, not invented.
7. **Export** copies a pack. You paste it into ZCode / Gemini / GPT.

Store:

```
~/Library/Application Support/RecAnalytiX/recordings/<id>/
  recording.json
  audio.m4a
  system.m4a   # if you captured system audio
  transcript.json
  analysis.json
  chat.json
```

## Architecture

```
┌─────────────────────────────────────────────┐
│ RecAnalytiX.app                             │
│  SwiftUI + AVFoundation + ScreenCaptureKit  │
│  Keychain · URLSession · NSSharingService   │
│            │ FFI (JSON)                     │
│  Rust core (std only): store, pipeline,     │
│  providers, chunking, citations, export     │
└─────────────────────────────────────────────┘
```

n8n-io/nod (Apache-2.0) was studied, not vendored. Taken: explicit Process, provider-adapter shape. Not taken: Electron, browser automation, GPL phonemizer, arbitrary tools.

## Tests

```bash
cargo test --manifest-path core/Cargo.toml
swift test
dist/RecAnalytiX.app/Contents/MacOS/RecAnalytiX --self-test
dist/RecAnalytiX.app/Contents/MacOS/RecAnalytiX --version
dist/RecAnalytiX.app/Contents/MacOS/RecAnalytiX --bench
```

QA uses a synthesized sine m4a and the mock adapter. No real mic. No live provider keys.

## Live update

On launch RecAnalytiX asks GitHub Releases for `latest`. If the tag is newer than the app, it offers **Download .app.zip** to Downloads. You unzip and drag to Applications. `Cmd+U` checks now.

Publishing a release:

```bash
git tag v1.0.1
git push github v1.0.1
git push gitlab v1.0.1
# GitHub Actions builds and attaches RecAnalytiX-<tag>.app.zip
```

## Privacy

- Mic recording only after you press Record and tick consent.
- System audio only if you enable it.
- No background capture, no hidden TCC, no other-app automation.
- Provider calls are explicit. Destination is shown before Process.
- Export says, in the file, that RecAnalytiX does not upload.

## License

[MIT](LICENSE)

## Repos

- GitHub: [romangalaxys10-spec/RecAnalytiX](https://github.com/romangalaxys10-spec/RecAnalytiX)
- GitLab: [romangalaxys10-spec/RecAnalytiX](https://gitlab.com/ryzen.advanced/RecAnalytiX)

Both are pushed by `scripts/sync-repos.sh`.
