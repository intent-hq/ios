# ADR-0214: Source policy tests

- Status: Accepted
- Recorded: 2026-11-20 (moved from test comments)

## Context

Some repository rules cannot be left to SwiftLint alone, because a lint rule can be suppressed in the file it checks. Unit tests scan the Swift sources instead. The sources come from the copies packaged into the test bundle (`TestSourceInputs`), never from the checkout through `#filePath` (ios#320).

## Decision

1. **Packaged sources.** The IntentTests target packages `Intent/`, `IntentTests/`, `IntentUITests/` and `Info-visionOS.plist` into the test bundle through the "Copy Test Source Inputs" phase, under `TestSourceInputs/` so the `IntentTests/` folder does not collide with the test binary of the same name. Tests resolve repository paths against that copy (`TestSourceInputs.root`, `url(for:)`), because the compile-time checkout does not exist on a device and can be stale for a relocated build (ios#320). A missing resource is a wiring error and fails; it is never a skip.
2. **Independent of lint.** A policy test enforces its rule even when the matching SwiftLint rule is suppressed. `LayoutPolicyTests` bans `GeometryReader` and any suppression of `geometry_reader_usage`.
3. **Self-scan safe.** A policy test scans its own source too. Banned tokens in its fixtures and patterns are split (`"Geometry" + "Reader"`), so the test passes its own scan. Do not join them.
4. **Thread-hopping ObjC callbacks.** The app target builds with `SWIFT_DEFAULT_ACTOR_ISOLATION = MainActor`. Some SDK block parameters import as plain non-Sendable function types, so a closure literal passed to them can be inferred main-actor isolated (SE-0434 allows this, and no compiler setting reports it). The process then aborts in `_dispatch_assert_queue_fail` when the framework calls the closure off the main thread, which a simulator does not reliably reproduce (fixed instance: 09c22b6, `SpeechDictationController`).
   1. `ObjCCallbackIsolationTests` is the registry of known thread-hopping callback APIs. A call site passes only when its closure literal opens with `{ @Sendable`, or when the call is `await`-ed (async overloads hop isolation correctly). The `await` exemption counts only the matched call's own statement, after the last `;` before the match.
   2. Explicit `@Sendable` is required also in nonisolated helpers, so a moved callback cannot inherit the main actor.
   3. AVCapture delegate setters take delegate objects, not closures, so every use fails by design: audit the delegate's isolation, then teach the test the audited pattern.
   4. Add an API to the table when the app adopts another ObjC callback that runs off the main thread. Current entries and the queue they call on:

      | API | Calls on |
      | --- | --- |
      | `installTap(` (AVAudioNode) | realtime audio thread |
      | `recognitionTask(with` (SFSpeechRecognizer) | Speech-owned queue |
      | `SFSpeechRecognizer.requestAuthorization` | arbitrary queue |
      | `AVAudioApplication.requestRecordPermission` | arbitrary queue |
      | `.setSampleBufferDelegate(` (AVCaptureVideoDataOutput) | delegate queue |
      | `.setMetadataObjectsDelegate(` (AVCaptureMetadataOutput) | delegate queue |
      | `.addObserver(forName` (NotificationCenter) | posting thread |
      | `.pathUpdateHandler =` (Network) | connection or monitor queue |
      | `.viabilityUpdateHandler =` (NWConnection) | connection queue |
      | `.stateUpdateHandler =` (NWConnection, NWListener) | configured queue |
      | `sec_protocol_options_set_verify_block(` (Network TLS) | supplied verification queue |
      | `.completionWithItemsHandler =` (UIActivityViewController) | defensive isolation boundary |

5. **Platform guards.** `#if os(visionOS)` and `#if canImport(TailcatKit)` may appear only in the files that `PlatformGuardAllowlistTests` lists. Adding or removing a guard anywhere else is a deliberate change to that list. The patterns allow whitespace inside the parentheses, so a spaced spelling cannot bypass the scan, and the test writes its own spellings so that its packaged copy does not match itself.
6. **Negative cases.** Each scanning test also runs on a small fixture tree and must report exactly the fixture's matches. A pass then proves the tree's contents, not an empty or unreadable scan.
7. **Code only.** The privacy-manifest scan blanks comments and string literals before it matches, so prose cannot stand in for a call. A literal that interpolates an expression is kept, because the expression is code.
8. **Shared lexer.** `SwiftSourceLexer.blankingLiterals(_:)` replaces comment, string (interpolations included) and regex literal bytes with spaces and keeps newlines, so offsets and line numbers survive. It reports `isReliable == false` when a literal or comment never closes. Bracket-pairing scans such as `CopyContextMenuButtonScanner` run on the blanked code.
9. **State flag budget.** `StateFlagBudgetPolicyTests` counts stored Bool flags and optional `Task` handles per app type, including nested types and types declared in extensions. Several flags that move together usually form an implicit state machine that belongs in an enum. The baseline only goes down.
10. **Shape isolation (ios#291).** `Shape` conformers are `nonisolated`: SDK 27 declares `Shape` and `path(in:)` nonisolated, so an implicitly main-actor conformer no longer compiles. `ShapeIsolationTests` is itself nonisolated and pins each shape's geometry, so the isolation change cannot alter rendering. Xcode 26 accepts both forms, so the suite is a geometry pin, not a toolchain guard.
11. **Scope.** Source scanning is for repository-wide rules and for security or privacy boundaries: the suites in this ADR, the diagnostic schema scan in `DiagnosticCoverageTests`, the link allowlist scan in `ExternalLinkTests`, and the modal coverage count in `FloatingComposerPolicyTests`. A test must not assert that one feature's source contains an exact line of code. Such a test fails on a rename and passes when the behavior is wrong. Tests of that kind were deleted on 2026-11-30, including `WorkspaceControlGazeTests` and `DiagnosticExportEntryPointTests`.

## Consequences

- A policy test that reads a token from a comment breaks when the comment is deleted; the token must live in code or a string.
- visionOS-only view wiring (gaze hover, glass, ornaments) has no unit test, because the iOS test host cannot run those branches. The visionOS build compiles it. A decision that needs a test moves into a pure type, for example `FloatingComposerPolicy`.

## Code

- `LayoutPolicyTests`: `reader`, `suppression`
- `ObjCCallbackIsolationTests`: `threadHoppingCallbackAPIs`, `callSiteIsSafe`
- `PlatformGuardAllowlistTests`, `PrivacyManifestDriftTests`, `StateFlagBudgetPolicyTests`, `ShapeIsolationTests`
- `SwiftSourceLexer`: `blankingLiterals(_:)`
- `TestSourceInputs`
