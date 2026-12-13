# ADR-0136: Transcript demo instrumentation

- Status: Accepted
- Recorded: 2026-11-20 (moved from code comments; the decisions are older)
- Applies to: `ConversationTranscriptView+Demo.swift` (`Intent/Views/Conversation/Transcript/ConversationTranscriptView+Demo.swift`): `transcriptDemoReport`, `unrealizedEndRecoveryDemoReport`, `View.demoStartupGestureProbe(scrollState:)`, `View.demoAccessibilityValue(_:)`
- Related issues: #338

## Context

UI tests under `--demo-data` need to read the transcript's scroll outcomes.
The instrumentation must not change production behavior.

## Decisions

### 1. The demo report exposes the real state

Applies to: `transcriptDemoReport`, `unrealizedEndRecoveryDemoReport`

A preserved entry has no forced follow to finish. The report keeps that
distinct from a requested follow, and exposes the actual authority and owner
state. The recovery report is the last episode's report. With an episode in
flight (`recovering`) or none armed yet (`notAttempted`), it is the
classifier's reading of the current state.

### 2. Demo surfaces have zero production impact

Applies to: `View.demoAccessibilityValue(_:)`, `View.demoStartupGestureProbe(scrollState:)`

1. `demoAccessibilityValue` exposes the value as the view's accessibility
   value only under `--demo-data`, so XCUITests can read the transcript's
   landing outcome. Otherwise the value is neither computed (so its observed
   state is not a body dependency) nor applied.
2. Only the startup and history demos expose the gesture probe. Its one-point
   overlay does not take part in transcript layout or receive gestures.
