# Intent Mobile

**Intent Mobile** is the native SwiftUI app for iPhone, iPad, and Apple Vision Pro. It connects to the `intentd` daemon that runs with the Intent desktop app, so you can work with workspaces, notes, tasks, and agent conversations away from your desk.

<a href="https://apps.apple.com/app/intent-mobile/id6806514581"><img src="https://developer.apple.com/assets/elements/badges/download-on-the-app-store.svg" alt="Download on the App Store" height="40"></a>

- **Platforms:** iOS 18.0+ and visionOS 2.0+, from one `Intent` target.
- **Connection:** WebSocket JSON-RPC over WSS/TLS with certificate fingerprint pinning and bearer tokens. On iPhone and iPad, a Tailcat tunnel is also available.
- **Pairing:** QR code (iPhone and iPad), `intent://pair` deep link, or manual entry. Credentials stay in the Keychain.

## Project layout

```text
Intent/            App source: App, Models, Services, ViewModels, Views, DesignSystem, Resources
IntentTests/       Unit and integration tests
IntentUITests/     UI tests
TailcatKit/        Go bridge for iOS Tailcat tunnels (built into a gitignored xcframework)
scripts/           Build, test, lint, CI, and asset-vendoring tools
docs/adr/          Architecture decision records
ci_scripts/        Xcode Cloud dependency preparation
```

## Run it

1. Install the [prerequisites](#clean-checkout-prerequisites).
2. For iPhone and iPad, build the tunnel framework (needs Go). Skip this step for Apple Vision Pro:

   ```bash
   TailcatKit/build_xcframework.sh
   ```

3. Open `Intent.xcodeproj`, pick an iPhone, iPad, or Apple Vision Pro destination, and press **Cmd+R**.
4. Start a daemon with its TCP listener, then pair from the app's first screen:

   ```bash
   intentd serve --listen tcp
   ```

On visionOS, pair with a deep link or manual entry.

## Dependencies

### Clean-checkout prerequisites

- macOS with Xcode 27 and its command-line tools. Tests need an iPhone simulator; set `SIM_UDID` to use another device.
- For iPhone and iPad builds, Go compatible with [`TailcatKit/go.mod`](TailcatKit/go.mod). Command-line iOS builds run `TailcatKit/build_xcframework.sh` for you when Go is on `PATH`. Set `TAILCATKIT_AUTOBUILD=0` to require a prebuilt framework.
- For visionOS builds, the visionOS platform: `xcodebuild -downloadPlatform visionOS`.
- Network access for the first Swift package resolve and the pinned Go download.
- [SwiftLint 0.65.1](#strict-lint-on-linux) for linting.
- Node 24+ only if you regenerate the bundled [diagram](#offline-mermaid-rendering-with-pele) or [highlighting](#offline-file-syntax-highlighting-with-pierre) assets.

### Swift packages

| Package | Purpose |
| --- | --- |
| [Textual](https://github.com/intent-hq/textual) | Markdown rendering |
| [SwiftTerm](https://github.com/migueldeicaza/SwiftTerm) | Terminal emulation |
| [Lottie](https://github.com/airbnb/lottie-ios) | Animations |
| [FluidAudio](https://github.com/FluidInference/FluidAudio) | On-device voice dictation |

Versions are set in [`project.pbxproj`](Intent.xcodeproj/project.pbxproj) and locked in [`Package.resolved`](Intent.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved). TailcatKit pins its Go modules in `go.mod` and `go.sum`.

### Offline Mermaid rendering with Pele

`Intent/Resources/Mermaid/` holds a checked-in Pele bundle that renders Mermaid diagrams in a `WKWebView` with no network access. App builds use it as is. To regenerate and test it:

```bash
cd scripts/vendor-mermaid
npm ci && npm run build
npx playwright install chromium webkit && npm test
```

Review the lockfile, bundle, licenses, and `vendor.json` together, and check both appearances.

### Offline file syntax highlighting with Pierre

`Intent/Resources/Highlights/` holds a checked-in `@pierre/highlights` bundle for file previews and diffs. Unknown or oversized files fall back to plain text. To regenerate and test it:

```bash
cd scripts/highlights
npm ci && npm run build
npx playwright install chromium webkit && npm test
```

Review the lockfile, bundle, notices, and `vendor.json` together, and check both appearances.

## Development

### Xcode wrapper commands

Run every command-line build and test through `scripts/xcodebuild.sh`. It fixes the scheme, signing, and destinations, and rejects extra flags such as `-sdk`.

```bash
scripts/xcodebuild.sh resolve          # resolve Swift packages
scripts/xcodebuild.sh build-ios        # or build-visionos
scripts/xcodebuild.sh test-ios-unit    # unit tests while iterating
scripts/xcodebuild.sh test-ios         # full pre-PR gate
ONLY_TESTING='IntentTests/DemoFixturesTests' scripts/xcodebuild.sh test-ios-unit
```

To reuse one build, run `build-for-testing`, then `test-without-building` or `test-without-building-unit`. For UI tests only, run `build-for-testing-ui`, then `test-without-building-ui`. Keep `SIM_UDID`, `DERIVED_DATA_DIR`, and `BUILD_CONFIGURATION` the same for both steps. Test runs lock their simulator, so parallel runs on one device wait in turn. Tests run serially because parallel simulator clones make the suite flaky ([intent#759](https://github.com/intent-hq/intent/issues/759)). The [wrapper header](scripts/xcodebuild.sh) lists every subcommand, environment variable, and exit code.

To test one commit in a clean checkout on a Mac (for example, for an agent on Linux):

```bash
scripts/run_commit_tests.sh <full-sha> 'IntentTests/AgentListPagingTests'
```

It writes a summary to `~/Library/Caches/intent-ios-test-run/summary.md`. Set `KEEP_UI_EVIDENCE=1` to keep UI screenshots.

### Strict lint on Linux

`scripts/swiftlint.sh` runs SwiftLint 0.65.1 with strict rules. On macOS, put SwiftLint 0.65.1 on `PATH`. On Ubuntu 24.04 x86_64, install the system packages and then a managed SwiftLint and SourceKit runtime:

```bash
sudo apt-get install -y ca-certificates coreutils curl gnupg libc-bin libxml2 tar python3
scripts/setup-swiftlint.sh
scripts/swiftlint.sh
```

The setup installs into `~/.local/share/intent/swiftlint` and does not change your shell or toolchains. Allow about 1 GiB for the download plus 3.3 GiB unpacked. Delete that folder to remove it. Other Linux hosts are not supported. Linux can lint but cannot build the app.

Also run `python3 scripts/comment_budget.py check` before a PR. Swift code has no comments ([ADR 0001](docs/adr/0001-no-code-comments.md)).

### CI and review evidence

[`ci.yml`](.github/workflows/ci.yml) runs on every pull request and in the merge queue. It runs unit tests, UI smoke tests in separate iPhone and iPad lanes, a visionOS build, and SwiftLint, Go, and tooling checks on Linux. The full UI suite runs twice a day. Every lane must pass. To run it on your branch:

```bash
gh workflow run ci.yml --repo intent-hq/ios --ref your-branch -f ui_suite=full
```

UI runs upload allowlisted screenshots as `ios-ui-review-evidence` artifacts. Mac jobs prefer self-hosted runners and overflow to WarpBuild; scheduled UI runs always use WarpBuild (see [`select-macos-runner.sh`](.github/scripts/select-macos-runner.sh)). Xcode Cloud uses [`ci_scripts/ci_post_clone.sh`](ci_scripts/ci_post_clone.sh) to prepare dependencies only. Releases stay human-controlled.

### Contributing

- Use conventional commits and PR titles (`feat`, `fix`, `docs`, `refactor`, `test`, `ci`, `chore`, `perf`).
- Read [AGENTS.md](AGENTS.md) for layout, state, test, platform, and release rules.
- Report bugs in the [intent-hq/ios issue tracker](https://github.com/intent-hq/ios/issues).

## Related repositories

- [intent-hq/intent](https://github.com/intent-hq/intent): monorepo that mounts this repo at `packages/ios`.
- [intent-hq/intentd](https://github.com/intent-hq/intentd): the daemon this app connects to.

## License

[Apache License 2.0](LICENSE)
