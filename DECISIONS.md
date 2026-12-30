# DECISIONS

- **Rust core + Swift shell, one app.** User asked for latest stable Rust for storage/pipeline with a native bridge. FFI is one JSON dispatcher so keys never enter Rust. Rejected: two-process sidecar (harder to ship), Tauri/web UI (user wanted native), serde/reqwest (unrecognized-deps rule).
- **Zero Rust crates.** crates.io was reachable. Still rejected third-party crates because the task said no unrecognized dependencies without approval. Wrote a small JSON parser instead.
- **n8n-io/nod.** Apache-2.0. No meeting/audio pipeline. Rejected vendoring. Took only: explicit human confirmation before a network act, provider adapter shape, bounded job progress. Rejected: Electron, browser automation, GPL-3 phonemizer, arbitrary tools.
- **SmartMeetings.** Rejected as a code source. It is a computer-use agent (CGEvent, AXUIElement, screen). Task forbids cross-app automation.
- **Wizard covers full first-run use.** Mic, Accessibility drag (user asked), at least one provider/model, tour, offline e2e demo. Still no AX clicks of System Settings. Accessibility is grant-by-drag, not computer-use.
- **Mic only.** No ScreenCaptureKit, no loopback, no BlackHole. Disclosed in UI, export, Info.plist.
- **AVAudioRecorder, not AVAudioEngine.** Simpler AAC/m4a. AVAudioSession is unavailable on macOS; permission via AVAudioApplication.
- **Citations.** A `[mm:ss]` is kept only if it lands inside a transcript segment (±1.5s). Else `[unverified]` / dropped. Never invent.
- **Participants.** Analysis output is filtered to user list + transcript speaker labels. Unknown owners become Unassigned.
- **Mock without network.** Same JSON shapes as OpenAI. Keeps QA offline.
- **Ad-hoc sign.** No Developer ID on this Mac. spctl reject is expected.
