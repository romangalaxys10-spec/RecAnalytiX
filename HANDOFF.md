# HANDOFF

## What is wanted
Standalone native macOS app **RecAnalytiX** in `/Users/d/Documents/Projects/Meeting Recorder`.
Mic recording, notes/instructions/participants, configurable AI providers (STT + chat), transcript/outline/decisions/actions/analysis, recording-specific Q&A with timestamp citations, share/export. NoSoloDive or system changes.

## Public repos
- GitHub: https://github.com/romangalaxys10-spec/RecAnalytiX
- GitLab: https://gitlab.com/ryzen.advanced/RecAnalytiX
- Release v1.0.0: https://github.com/romangalaxys10-spec/RecAnalytiX/releases/tag/v1.0.0
- Installed: /Applications/RecAnalytiX.app
- Live update: GitHub Releases /latest, offer download, no silent replace.

## What is done
- Rust 1.100.1 std-only core (`core/`): store, providers, pipeline, chat, export, FFI.
- Swift app (`app/`): SwiftUI UI, AVFoundation recorder/player, Keychain, URLSession, share.
- `dist/RecAnalytiX.app` ad-hoc signed.
- Tests: 32 Rust + 5 Swift + 23 self-test. All pass.
- Launch verified.

## Last verified checkpoint
2026-12-30. `--self-test` 23/23. App opens. Window title RecAnalytiX.

## Next action for a human
1. Open the app, grant mic, record a real meeting, press Process with a real key if you have one.
2. Right-click Open on first launch (ad-hoc).

## Blockers / not done
- Live providers and real mic: need a human.
- Notarization: needs a Developer ID.
- Floating always-on-top indicator: in-window indicator only.

## Resume
```bash
cd "/Users/d/Documents/Projects/Meeting Recorder"
scripts/build-app.sh
dist/RecAnalytiX.app/Contents/MacOS/RecAnalytiX --self-test
open dist/RecAnalytiX.app
```
