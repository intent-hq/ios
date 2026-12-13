# ADR-0215: Test oracles, fixtures and fakes

**Status:** Accepted (recorded 2026-11-20 from test comments).

## Context

Many unit tests check that the app matches another implementation: the desktop app (cloudlands-fe), the daemon protocol, or a published standard. The expected values in those tests are not arbitrary. If someone "fixes" them to match the Swift code, the test stops guarding parity. Some fakes also have a deliberate behaviour that the tests depend on, and a fake that drifts from `ConnectionManager` makes tests pass against behaviour that production does not have.

Store tests spawn async work and race fakes against each other. Fixed `Task.sleep` delays made them slow and flaky (ios#261).

## Decision

1. **Expected values come from the reference implementation.**
   1. Parity fixtures are computed with the desktop JavaScript, not with the Swift code under test. Example: the fallback avatar designs come from `stringToSeededRandom(agentId).pick(fallbackAgentAvatarDesigns)` in cloudlands-fe `hash.ts` and `avatar-design.ts`, and cover all six designs.
   2. The avatar fixtures include seeds where the JavaScript float64 LCG step loses low bits ([ADR 0190](0190-desktop-parity-formatting-and-parsing.md)), so a switch to exact integer math fails them.
   3. Wire tests use literal byte vectors, ports and encoded URLs from the protocol (for example PROTOCOL §1.4 for browser tunnel frames). Do not replace them with values computed by the code under test.
   4. Hash tests use published vectors (NIST FIPS 180-2 `"abc"` for SHA-256).
2. **Contract fixtures are exact.** `BackendKeychainFixtures` is an offline, exact-byte copy of the monorepo backend-keychain contract. CI also compares it with the canonical Git revision. `BackendKeychainConformanceSupport` projects the real production values; it does not normalize routes or identities.
3. **Fakes.**
   1. `FakeConnectionManager` hops asynchronously when a caller is cancelled. A test that cancels a task and then resolves its pending request on the same main-actor turn covers "the real payload arrives inside a cancelled task".
   2. A fake that holds a response even when its caller is cancelled tests a store's own freshness guards, apart from transport cancellation.
   3. `MemorySyncedKeychain` stores only the JSON bytes given to Security. It never holds real credentials.
   4. Each test that touches persistence uses a private `UserDefaults` suite and an in-memory keychain, so no state leaks between tests or into the app container (intent-hq/monorepo#2677). The suite removes its persistent domain in `deinit`. Globals that are not injected can still reach `PersistenceManager.shared`, so suites install `TestKeychainStorage.installed` and SecItem is never called in headless CI.
   5. A coordinator under test gets an empty fake synced registry. The default registry would read the host machine's real keychain.
   6. `BackgroundPresentationClock` resumes even cancelled sleeps. The tests exercise the production generation and cancellation guards, not a fake that drops stale callbacks.
   7. **Fakes mirror production.** A drop clears the live principal but remembers it, like `ConnectionManager`. With `failsCancelledRequests`, a request from an already-cancelled task throws `CancellationError` at once, like `ConnectionManager.awaitResponse`.
   8. `subscription.push` never goes through the legacy event handlers. It routes only to the handler registered for its subscription id.
   9. `stubChatSnapshot` stands in for the seq-0 snapshot that a live `chat.subscribe` owes after its ack. Every registration for the id receives it.
4. **Synchronization: bounded waits and gates, not sleeps.**
   1. After spawning store work, a test waits with `waitUntil`, a bounded wait. On timeout it throws `ConditionWaitFailure` and names the call site, so a missed state transition aborts the test instead of letting it continue against a fake that never reached the state.
   2. To assert that work was NOT spawned, use `expectNever`. It checks the forbidden condition for the whole window and fails the first time a check finds it. Positive assertions must use `waitUntil`.
   3. Every bounded wait checks its condition when a change signal arrives (`ConditionChanges`), and one last time at the deadline. A wait returns only while its condition holds, so a state that is gone when the waiting test runs is not a success (ios#1079).
      1. A signal makes the waiting test runnable. It does not fix the order of the waiting test and other queued main-actor work. A state that appears and clears quickly can still be missed, so do not write a test that depends on a wait seeing such a state: two tests that did passed on a local Mac and failed in CI on the same Xcode.
      2. `FakeConnectionManager.waitForRequests` and `waitForPendingRequests` are signalled by the fake when its request log or its suspended requests change. They do not poll.
      3. `waitUntil` and `expectNever` are signalled by Observation when a property that the condition read changes. They also recheck every 5 ms, because a condition can read state that sends no change notification: an `@ObservationIgnored` property, a local variable, a `Mutex`, a weak reference or UIKit state. Do not remove the recheck unless every call site reads only state that signals.
   4. To script the order of racing fakes, use `TestGate`. `wait()` suspends until `open()` and ignores cancellation, so a fake that must outlive its cancellation holds its lane until the test releases it.
   5. A time-limited race test wraps its body in `opening(onCancellationOf:)`. Cancelling the test task opens the gate, so a regression that awaits the gated fake fails the time limit instead of hanging the runner. Cancelling a candidate that waits on the gate does not open it.
   6. A raced loser that only waits to be cut short uses `suspendUntilCancelled()`, not a long sleep.
   7. Hosted accessibility lookups observe the run loop with a deadline until SwiftUI publishes the element; they never sleep.
5. **Concurrency proofs.**
   1. To prove that a second call joins an in-flight one, the second task sets a main-actor mark as its first statement. Same-actor calls do not suspend before the join's `await`, so the mark proves the join happened before the first read resolves.
   2. Before the final count, a test resolves every suspended request and answers later ones at once. A regression then fails the count; it does not hang the suite.
   3. The coordinator's connection sink delivers on the main queue, and main-actor tasks enqueue on the same serial queue. One round trip through the main queue (`awaitMainQueueTurn()`) therefore drains a delivery.
   4. Timeout tests poll the production timeout with a bounded wait (item 4). A negative check watches past the timeout, so a stale timeout fails the moment it clears the overlay.
   5. To assert a transient "reconnecting" state, the recovery fixture server parks admission replies (`client.hello`, `principal.me`) with `holdHandshakes()`. No replacement can be adopted until `releaseHandshakes()`, however fast it dials, so the assertion cannot race a fast recovery (ios#261, `awaitParkedReplacement(on:timeout:sourceLocation:after:)`).
   6. The loopback pairing server retains every accepted `NWConnection` for its lifetime. An unreferenced `NWConnection` deallocates and drops the socket, and can cancel the handshake before a probe reads the certificate.
   7. Test servers listen on 127.0.0.1 only (`loopback(using:)`, ios#981). A listener on `.any` is dual-stack, and macOS then lets another process bind 127.0.0.1 on the same port with `SO_REUSEADDR` and answer the test's requests (for example with HTTP 401).
   8. The Debug plaintext loopback override is process-global, so suites that use it (for example `WebSocketCompressionTests`) are nested in the serialized `ConnectionManagerTests`.
   9. A test does not yield a guessed number of turns to let a detail read settle (ios#1101). `AgentDetailStore.isReading(agentId:)` reports whether the store holds a read for the agent. A test waits for it to become false after it cancels the last interest, because the store retires the read one main-actor hop later and a new interest that arrives first joins the old read. A test waits for it to become true before it resets a read that must exist but cannot be sent yet. To check that a late reply is not published, use `expectNever` on `cached(agentId:)`.
6. **Conversation startup RPC budgets.**
   1. Budget tests count every frame at the connection boundary (`RPCTraffic`), including deferred completions and cleanup, and assert exact byte totals. A request change that adds bytes (for example an explicit `limit`) must update the total on purpose.
   2. A scripted daemon rejection (`RPCFixtureRejection`) carries a JSON error and stays in the ledger. A local cancellation or error has no JSON response and adds no bytes.
   3. `ConversationBudgetEvidence.emit(_:_:)` writes the same test body's traffic as an artifact only when `STARTUP_BUDGET_DIRECTORY` is set. It is connection-boundary JSON, not a socket capture or a first-paint measurement.
   4. `ConversationBudgetFixture` uses valid persisted wire rows shared with the desktop source replay. Lifecycle fixtures keep their own registration ids.
   5. A test that counts requests releases every recorded request before the count, so a duplicate read fails the count instead of leaving a fake continuation orphaned.
   6. `ConversationStartupFixture` uses the real backend session composition across real view models; a second panel shares the conversation, detail and workspace status owners, and the recorder counts every request they make, including window and row leases. The view's separate model-catalog task belongs to the opening total.
   7. A frame the daemon already sent can arrive after close. It costs bytes even though its orphaned registration has no local consumer.
   8. Media budget tests use the real session media caches and a fixed, valid PNG, so the count does not depend on an OS encoder. A portable harness that stubs these caches must not report the test as run.
   9. Traces matched with the desktop use the daemon's canonical `tool_result` field, so the desktop's strict decoder reads the same content. Older iOS-only fixtures may still use aliases. `ConversationStreamingFixture` holds matched traces only, with no reducer: tests feed its frames through `SubscriptionPush` and the store. Its text uses UTF-8 beyond ASCII to catch character and byte confusion.
   10. The request recorder's sent ledger is a wire record. A caller's local cancellation is not a server reply and leaves the request in the ledger; only a timeout, a terminal transport boundary, removes it. A wire operation can outlive its cancelled final interest, and a replacement generation is also counted.
   11. Image budget fixtures separate the limits: a scale-3 rectangular image catches point and pixel confusion, a 2048-pixel square meets the edge cap but not the byte cap, and high-entropy pixels test byte limits apart from dimension limits.
   12. `RPCRecordingConnection` is an opt-in recorder on the production `ConnectionManagerRouting` surface. Snapshots pass through the real predecoder. `RPCFixtureJSON` records compact UTF-8 JSON at the injectable connection boundary, not a socket capture: payload fields are kept, only the transport-assigned RPC id is normalized to 0, keys are sorted, and WebSocket and TLS framing is not counted. A local failure has no received frame; never invent response bytes from an error's description.
7. **Design expectations** in rendered design tests are independent values from the design (for example the question card shell and 10% outline, #756), checked on the composited result including opacity, not values read back from the code under test.

## Consequences

- When the desktop changes its algorithm, update the fixtures from the desktop code, not from the Swift output.
- Timing-based positioning inside a debounce window is a known weakness (intent-hq/ios#1059).
- A new fixed sleep in a store test needs a reason; prefer a gate or a bounded wait.
- Keychain fakes model SecItem identity as access group plus account. An unscoped query returns rows from every readable group instead of collapsing them (`InvitedGroupedMigrationTests`) (from test comments).
- `InvitedSessionFixtures` copies the exact base object from the desktop `invited-session-sync.test.ts` (from test comments).

## Code

- `AgentAvatarDesign`: `fallbackDesign(agentId:)`; `AgentAvatarDesignTests`
- `BrowserTunnelFrame`; `BrowserTunnelFrameTests`, `BrowserTunnelRelayTests`, `BrowserTunnelURLTests`
- `AttachmentUploadService`; `AttachmentUploadServiceTests`
- `BackendKeychainFixtures`, `BackendKeychainConformanceSupport`, `MemorySyncedKeychain`
- `FakeConnectionManager`: `pendingMethods`, `resolvePending(_:with:)`, `stubChatSnapshot(subscriptionId:messages:meta:)`, `failsCancelledRequests`, `deliverEvent(method:params:)`, `deliverSubscriptionPush(_:)`, `waitForRequests(_:count:timeout:sourceLocation:)`, `waitForPendingRequests(_:count:timeout:sourceLocation:)`
- `waitUntil`, `expectNever`, `ConditionChanges`, `ConditionWaitFailure`, `TestGate`, `suspendUntilCancelled()`
- `RPCRecordingConnection`, `RPCFixtureJSON`, `RPCTraffic`, `RPCFixtureRejection`, `ConversationBudgetEvidence`, `ConversationBudgetFixture`; `ConversationCatalogLifecycleTests`, `ConversationDesignTests`
- `TestKeychainStorage`, `BackgroundPresentationClock`, `ConnectionManagerTests.awaitParkedReplacement(on:timeout:sourceLocation:after:)`; `AppCoordinatorTests`, `AppCoordinatorAutoOpenTests`, `AppCoordinatorBackgroundRecoveryTests`
- `AttachmentImageLoaderTests`, `AgentStoreTests`, `AgentStoreScopedLifecycleTests`, `BackendSessionRegistryTests`
- `AgentDetailStore`: `isReading(agentId:)`, `cached(agentId:)`; `ConversationWatchedAgentsTests`
