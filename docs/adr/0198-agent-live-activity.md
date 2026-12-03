# ADR-0198: The agent Live Activity

- Status: Accepted
- Recorded: 2026-11-20 (moved from code comments; the decisions are older)
- Applies to: `AgentActivityRow`, `AgentActivityLink`, `AgentActivityAttributes`
  (`Intent/LiveActivity/AgentActivityAttributes.swift`),
  `AgentActivityContent` (`Intent/LiveActivity/AgentActivityContent.swift`),
  `AgentActivityStyle`, `AgentActivityRowStyle`, `AgentActivityExpandedHeadline`
  (`Intent/LiveActivity/AgentActivityViews.swift`),
  `AgentLiveActivityController` (`Intent/LiveActivity/AgentLiveActivityController.swift`),
  `LiveActivityReconciler` (`Intent/LiveActivity/LiveActivityReconciler.swift`)

## Context

One Live Activity shows the workspaces whose agents are running on every live
backend. The app and the widget extension share the model and the styling. The
push relay (ADR-0199) can drive the activity instead of the app.

## Decisions

### 1. The model is shared and kept small

Applies to: `AgentActivityRow`, `AgentActivityAttributes.ContentState`

`AgentActivityRow` is one running workspace. It is shared by the app, which
publishes it, and the widget extension, which renders it. `agentId` is the agent
a tap opens; it is nil when no agent was reported.

In `ContentState`:

- `rows` holds the first running workspaces, capped so the payload stays small.
- `updatedAt` is Unix seconds, so the push relay's JSON decodes without a date
  strategy.
- `finished` is the agent that just finished; the relay sets it when the last
  one stops.

### 2. Taps use the notification routing

Applies to: `AgentActivityLink`

`intent://agent?...` opens one agent from a Live Activity tap through the same
routing as a tapped notification.

### 3. Content includes only running workspaces

Applies to: `AgentActivityContent`, `AgentActivityContent.Result.runningKeys`

`AgentActivityContent` turns workspace rows from every live backend into Live
Activity content: only workspaces whose agents are running right now.
`runningKeys` holds every running workspace, keyed like `AgentActivityRow.id`.

### 4. Styling

Applies to: `AgentActivityStyle`, `AgentActivityRowStyle`, `AgentActivityExpandedHeadline`

Metrics and colors are shared by the widget extension and the app. Dots and
checks share one column (`markerWidth`) so row titles line up. `running` is the
workspace list's running dot color. Row styles: `finished` is drawn when an agent
finished while others still run (a check, its title and summary); `summary` is
drawn when the last agent finished (its summary under the workspace headline).
The expanded Dynamic Island shows the headline on the leading edge and rows
below.

The Lock Screen card sets every color itself and takes none from the system.
`AgentActivityStyle.card(for:)` returns an `AgentActivityCard` (background tint,
text color, accent, color scheme) for the `appearance` in the content state:
a light card with black text and an olive accent, or a black card with white
text and the `running` lime. The view applies the text color, pins the color
scheme, and passes the accent through the `agentActivityAccent` environment
value, whose default is `running` so the Dynamic Island, which is always black,
stays lime.

The system card was tried and dropped. On iOS 27 an idle device draws Live
Activity content with dark-appearance colors while the system card stays light
on a light wallpaper, so `.primary` text turned white on a light card and could
not be read. The color scheme the widget receives is therefore not usable, and
the app has to say which card to draw.

`appearance` is optional. The app sets it on every publish from the theme
preference, or from the window scene's interface style when the preference is
"system", and publishes again when either changes. Content from the push relay
has no `appearance` and draws the black card, which is readable everywhere. The
card changes at the next update, not at the moment the device appearance
changes while the app is in the background.

A stale card is not dimmed; the "Updated" time is its only stale signal, because
a card is usually stale exactly when the device is idle.

### 5. The app drives the activity until a machine links to the relay

Applies to: `AgentLiveActivityController`, `AgentLiveActivityController.setRelayDriven(_:)`,
`AgentLiveActivityController.staleAfter`

The controller keeps one Live Activity in step with running agents on every live
backend. The app drives every update, so the activity is current while the app
runs (foreground or its background grace period) and marked stale after. Once a
machine is linked to the push relay, the relay drives it instead, and this
controller only ends activities when the switch turns off.

The relay starts its own activity with push tokens, so an app-started one ends
when the first machine links, returning its ID so `PushRelayController` retires
it and never adopts it as a relay activity. The app adopts at most one live
activity through `LiveActivityReconciler` when the last machine unlinks and
immediately ends any extras.

Both app-driven and relay-driven paths enforce a single Live Activity per
device through `LiveActivityReconciler`: only one live activity is kept
(preferring the newly arrived or most recently updated live instance), and
every other visible activity is ended with `.immediate`. Turning Live
Activities off always ends all activities.

There is only ever one writer, because two writers on one activity make the card
flicker and show old content. With no linked machine, an app-driven card is
marked stale after `staleAfter` (30 minutes) without an update. Code that writes
the activity checks `isRelayDriven` first. A relay outage freezes the card for
linked machines; the stale date still applies.

### 6. Preference and dismissal

Applies to: `AgentLiveActivityController.enabledKey`, `AgentLiveActivityController.dismissedRunningKeys`,
`AgentLiveActivityController.isSettled`

`enabledKey` is the user preference written by the Settings toggle; it defaults
to on. `dismissedRunningKeys` holds the running workspaces at the moment the user
dismissed the activity; a new activity starts only when another workspace begins
running. `isSettled` is true when every backend has loaded its workspaces, so an
empty result is real rather than a launch still connecting.

### 7. Activities never leave their isolation domain

Applies to: `AgentLiveActivityController` static ActivityKit helpers

Activities are not `Sendable`. Each helper looks one up and uses it without
leaving its own isolation domain.

### 8. Demo state for screenshots

Applies to: `AgentLiveActivityController.demoState(_:)`

In Debug demo mode, `--demo-live-activity-finished` shows the relay's finished
card for screenshots.
