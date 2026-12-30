# VERIFICATION.md

## Compile / check evidence

| File | Toolchain | Command | Exit | Output (head) | Status |
|---|---|---|---|---|---|
| core | rustc 1.100.1 | `cargo check` | 0 | Finished dev profile | PASS |
| core tests | rustc 1.100.1 | `cargo test` | 0 | 32 passed; 0 failed | PASS |
| core release | rustc 1.100.1 | `cargo build --release` | 0 | Finished release, librecanalyx.a | PASS |
| app | swift 6.4.4 | `swift build` | 0 | Build complete | PASS |
| app tests | swift 6.4.4 | `swift test` | 0 | 5 tests, 0 failures | PASS |
| app release | swift 6.4.4 | `swift build -c release` | 0 | Build complete | PASS |
| bundle | codesign | `codesign -dv dist/RecAnalytiX.app` | 0 | Signature=adhoc, id com.recanalytix.app | PASS |
| self-test | app | `--self-test` | 0 | SUMMARY pass=23 fail=0 | PASS |
| launch | open | `open dist/RecAnalytiX.app` | 0 | Window visible, pid observed, quit OK | PASS |
| wizard | open + screenshot | First-run sheet, mic step, no AX request | 0 | /tmp/recanalyx-wizard.png | PASS (UI seen) |
| spctl | spctl | `spctl -a -t exec` | nonzero | rejected (ad-hoc, expected) | DISCLOSED |

## Warning classification

| # | Severity | Message | File:Line | Action |
|---|---|---|---|---|
| 1 | WARNING | unused variable t in chat build_chat_messages | core/src/chat.rs:13 | Renamed `_t` |
| 2 | WARNING | onChange(of:perform:) deprecated | SettingsView / DetailView | Left (macOS 14 API still works). Not a blocker |
| 3 | INFO | spctl rejected ad-hoc | bundle | Expected. Not notarized |

## Criteria

| Requirement | Check | Observed | Status |
|---|---|---|---|
| Record mic / stop / timer / indicator | Code path + UI launch. Real mic NOT driven | RecorderHome + RecordingLiveView in app. Synthetic m4a in self-test | PARTIAL (UI verified, live mic not) |
| AAC/m4a | afconvert synthetic + AVAudioRecorder settings | self-test audio.synthetic PASS | PASS (synthetic) |
| Playback | PlayerEngine + play button | Implemented. Not listened to in QA | PARTIAL |
| Editable About / Instructions / participants / title | store.update + Notes tab | self-test store.update_notes PASS | PASS |
| Persist locally, atomic, crash recovery | store.recover + reopen | persist.reopen, crash.recover_with_audio PASS | PASS |
| Custom providers + fetch models | presets + parse_models + Settings UI | unit tests. Live fetch not run | PASS (logic) / NOT RUN (live) |
| Connection test optional | Settings button, models GET | Implemented, not live-called | NOT RUN live |
| Separate STT and chat providers | ProviderStore.speech/chat | Settings pickers | PASS |
| Transcript / outline / decisions / actions / analysis | pipeline + mock | self-test analysis.* PASS | PASS (mock) |
| Q&A grounded, cite timestamps | chat.rs + verify | chat.verified_citation PASS | PASS (mock) |
| No invented participants / timestamps | parse_analysis filters | analysis.no_invented PASS | PASS |
| Share / export, no false upload | export.ai_pack | export.no_upload_claim PASS | PASS |
| Keychain, no secrets in logs | KeychainStore | keychain.roundtrip PASS. No key printed | PASS |
| Explicit process, destination disclosure | ProcessingService.destinationSummary | Text in UI + code. Not screenshot-verified in Settings | PARTIAL |
| Brand RecAnalytiX, dist/RecAnalytiX.app | PlistBuddy + launch | CFBundleName RecAnalytiX. Window title RecAnalytiX | PASS |
| No system changes outside project | n/a | Store is in App Support (that is the app's data, not a system setting) | PASS |
| nod license check | LICENSE Apache-2.0, NOTICE GPL phonemizer | Ideas only, no code copied | PASS |

## Skips / unknowns

- Live provider network: skipped (no keys, by design).
- Real mic: skipped (would prompt TCC; QA requirement says synthetic only).
- Share sheet delivery: not observed.
- Notarization: not done (no Developer ID).
