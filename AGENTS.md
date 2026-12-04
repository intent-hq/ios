# Agents — ios

This repo is `packages/ios` in the monorepo.

- Linux agents cannot compile Swift. Hand tests to a Mac helper: `scripts/run_commit_tests.sh <full-sha> 'IntentTests/<Suite>' ...` writes `~/Library/Caches/intent-ios-test-run/summary.md`; prefix `KEEP_UI_EVIDENCE=1` for UI screenshots.

- Merging needs explicit human permission.
- File bugs in [intent-hq/ios](https://github.com/intent-hq/ios/issues) with labels `component:ios,agent-filed`; search first and link duplicates.
- UI PRs attach screenshots with `gh --attach` in a Markdown table; never commit screenshots.
- Releases: each upload raises `MARKETING_VERSION` and uses a build number above every known upload (check App Store Connect, including in-flight builds); ask when unclear. Upload and release stay human-controlled.
