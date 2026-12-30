# Changelog

All notable changes to RecAnalytiX.

## [1.0.0] - 2026-12-30

### Added
- Native macOS recorder (SwiftUI + AVFoundation, AAC/m4a, mic-only by default).
- Optional system-audio capture via ScreenCaptureKit (audio only, no video) for Zoom/Teams remote participants.
- First-run wizard: mic (drag / Repair via tccutil / Open Settings), Accessibility drag, optional Screen Recording drag, provider + model + Keychain key, tour, offline e2e demo.
- Rust 1.100.1 std-only core: atomic store, crash recovery, provider blueprints, chunking, citation checks, export.
- Providers: OpenAI, Groq, Gemini, OpenRouter, Anthropic, Ollama, LM Studio, Mock. Separate STT and chat roles. Model-list fetch. Manual ids. Connection test is models-list GET only when clicked.
- Transcript, outline, decisions, action items, analysis, recording-specific grounded chat with `[mm:ss]` citations (unverified times are labeled, not invented).
- Editable About, Instructions (English), participants, title per recording.
- Export: native share sheet, markdown, copy packs for ZCode / Gemini / GPT. RecAnalytiX does not upload by itself.
- Live update: GitHub Releases check; offers download, never silent-replaces the running app.
- Self-test CLI (`--self-test`), synthetic-audio QA, mock provider.
- Applications folder install path so Launchpad shows RecAnalytiX.

### Security
- API keys in login Keychain only. Never logged, never in Rust JSON.
- No arbitrary code execution, no cross-app automation, no other apps' credentials.

### Known limits
- Ad-hoc signed. Gatekeeper may ask you to right-click, Open.
- Real mic / live providers / share-sheet delivery are not claimed as tested in the repo QA run.
- Speaker diarization depends on the STT provider.
