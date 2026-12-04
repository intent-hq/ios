# Agents — ios

This repo is `packages/ios` in the monorepo; follow its [commit and PR workflow](https://github.com/intent-hq/intent/blob/main/AGENTS.md#commit--pr-workflow). Setup and architecture: [README.md](README.md). Lints, policy tests and `python3 scripts/tooling_checks.py` enforce the mechanical rules; their error messages say how to fix a failure.

## Build and test

- Linux cannot compile Swift. A Mac helper runs `scripts/run_commit_tests.sh <full-sha> 'IntentTests/<Suite>' ...` and writes `~/Library/Caches/intent-ios-test-run/summary.md`; prefix `KEEP_UI_EVIDENCE=1` for UI screenshots.
- On a Mac, use `scripts/xcodebuild.sh <subcommand>` (no arguments lists them) and `scripts/swiftlint.sh`. Check executed/skipped counts before claiming coverage.

## Judgment rules

- State: model flags that change together, or only matter together, as one enum (`EntryScroll`, `ChatChannel`). Reuse `CoalescedRead` and `WorkspaceAuthorityGate`; do not hand-roll task + pending flags.
- Tests: add one only when a real regression makes it fail. One contract has one owning test at the strongest boundary. Put visionOS-only decisions in a pure type that a test can call.
- visionOS stays a destination of the single `Intent` target; every visionOS branch keeps iOS behavior.
- Transport: WSS/TLS needs a trusted certificate fingerprint, including Tailcat routes; never add a plaintext fallback.
- Releases: each upload raises `MARKETING_VERSION` and uses a build number above every known upload (check App Store Connect, including in-flight builds); ask when unclear. Upload and release stay human-controlled.

## Issues and pull requests

- File bugs in [intent-hq/ios](https://github.com/intent-hq/ios/issues) with labels `component:ios,agent-filed`; search first and link duplicates.
- Merging needs explicit human permission. UI PRs need screenshots attached with `gh --attach` in a Markdown table; never commit screenshots.
