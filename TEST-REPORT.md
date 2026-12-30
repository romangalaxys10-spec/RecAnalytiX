# RecAnalytiX test report

Date: 2026-12-30
Build: RecAnalytiX 1.0.0, Rust 1.100.1, Swift 6.4.4 / Xcode 27.3, macOS 27.4 arm64
App: `dist/RecAnalytiX.app` (ad-hoc signed)

## Commands run

```
cargo test --manifest-path core/Cargo.toml
swift test
dist/RecAnalytiX.app/Contents/MacOS/RecAnalytiX --version
dist/RecAnalytiX.app/Contents/MacOS/RecAnalytiX --self-test
dist/RecAnalytiX.app/Contents/MacOS/RecAnalytiX --bench
scripts/build-app.sh
codesign -dv dist/RecAnalytiX.app
open dist/RecAnalytiX.app   # then screencapture, then quit
```

## Results

| Suite | Pass | Fail | Notes |
|---|---|---|---|
| Rust unit (`cargo test`) | 32 | 0 | json, ids, store, providers, chunking, pipeline, chat, export |
| Swift XCTest | 5 | 0 | version, store, mock pipeline, clock, presets |
| App `--self-test` | 23 | 0 | end-to-end mock: store, synthetic m4a, transcribe, analysis, chat citation, export, keychain, crash recovery |
| Launch | yes | - | Window appeared, brand RecAnalytiX, Record gated on consent. Quit OK. |
| `--version` | yes | - | `RecAnalytiX 1.0.0 rust=1.100.1` |
| codesign | ad-hoc | - | `Signature=adhoc`, identifier `com.recanalytix.app` |
| spctl | rejected | - | Expected for ad-hoc. Not notarized. |

Total automated checks this run: **60** (32 + 5 + 23).

## Wizard / launch (manual + screenshot)

- Six-step first-run sheet on `open dist/RecAnalytiX.app`: welcome, mic, Accessibility drag, provider/model, tour, checklist + offline demo.
- Mic step showed Denied with an Open Settings button (URL open only, no AX clicks).
- Accessibility step: draggable app icon, Open Accessibility, Reveal app. `AXIsProcessTrusted` status. RecAnalytiX does not toggle the switch.
- Provider step: preset grid, Keychain key, fetch models, manual ids, set STT + chat. Mock is a no-key pick.
- Demo: synthetic m4a + mock adapter so Process/Chat/Export can be tried without a real meeting or credits.
- Home window: two-pane NavigationSplitView. Three-column squeeze gone.
- Screen Recording, Full Disk, Automation, Apple Events: not requested.

## Self-test names (all PASS)

core.version, store.create, store.update_notes, store.instructions, store.participants, audio.synthetic, store.attach_audio, pipeline.transcribe_blueprint, pipeline.transcribe_segments, pipeline.analysis_blueprint, pipeline.analysis_text, analysis.decisions, analysis.actions_owner_alice, analysis.no_invented, chat.reply, chat.verified_citation, export.markdown, export.mic_only, export.no_upload_claim, persist.reopen, keychain.roundtrip, crash.recover_with_audio, store.delete

## Bench (this Mac, release)

```
creates=200 create_ms=979 read_ms=5
chunk 500 segments -> 7 chunks chunk_ms=0
save_50_transcripts_ms=520
atomic_writes_100_ms=494
zero_deps=true
```

## What was NOT verified (do not claim)

- Real microphone capture. QA used a synthesized 440/880 Hz WAV converted to m4a. The Record button path (AVAudioApplication permission + AVAudioRecorder) is implemented but was not driven by a human voice in this run.
- Live OpenAI / Groq / Gemini / Anthropic / OpenRouter / Ollama calls. Mock adapter only. No API keys were used.
- NSSharingServicePicker delivery to a real target (Mail, AirDrop, etc.). The picker is wired; delivery was not observed.
- Speaker diarization quality.
- Multilingual STT (prompt is English-first per v1).
- Notarization / Gatekeeper approval on a clean machine.

## Entry point used

`dist/RecAnalytiX.app` launched via `open`. Window up, sidebar, consent gate, mic-only notice. That is the path a user takes.
