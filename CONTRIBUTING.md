# Contributing to RecAnalytiX

Thanks for helping.

## Ground rules
- Mic consent is required. Do not add silent recording, hidden TCC grants, or other-app automation.
- API keys stay in the login Keychain. Never commit keys.
- Rust core stays std-only (no new crates without a written reason).
- Citations that do not exist in the transcript are dropped or labeled unverified. Do not invent timestamps or participants.

## Build
```bash
scripts/build-app.sh
```

## Test
```bash
cargo test --manifest-path core/Cargo.toml
swift test
dist/RecAnalytiX.app/Contents/MacOS/RecAnalytiX --self-test
```

## Sync both repos
```bash
scripts/sync-repos.sh "your commit message"
```
GitHub: `romangalaxys10-spec/RecAnalytiX`
GitLab: `gitlab.com/romangalaxys10-spec/RecAnalytiX`

## Releases
Tag `vX.Y.Z` and push. `UpdateService` reads GitHub Releases `/releases/latest` and offers the `.app.zip` asset. RecAnalytiX never silently replaces itself.
