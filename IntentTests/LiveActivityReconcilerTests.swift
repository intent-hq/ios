import Foundation
@testable import Intent
import Testing

struct LiveActivityReconcilerTests {
    private static let earlierTimestamp: Double = 1_800_000_100
    private static let middleTimestamp: Double = 1_800_000_200
    private static let latestTimestamp: Double = 1_800_000_300

    private func record(
        id: String,
        state: LiveActivityRecord.State = .active,
        updatedAt: Double = Self.middleTimestamp,
        pushToken: String? = nil
    ) -> LiveActivityRecord {
        LiveActivityRecord(id: id, state: state, updatedAt: updatedAt, pushToken: pushToken)
    }

    @Test func reconcileKeepsNewestLiveActivityAndEndsDuplicates() {
        let older = record(id: "act-1", updatedAt: Self.earlierTimestamp, pushToken: "tok-1")
        let middle = record(id: "act-2", state: .stale, updatedAt: Self.middleTimestamp, pushToken: "tok-2")
        let newest = record(id: "act-3", updatedAt: Self.latestTimestamp)

        let plan = LiveActivityReconciler.reconcile([older, middle, newest], keepEnded: true)
        #expect(plan.kept == newest)
        #expect(plan.toEnd == ["act-1", "act-2"])
    }

    @Test func reconcilePrefersNewlyArrivedActivityDespiteMissingTokenOrClockSkew() {
        let existing = record(id: "existing", updatedAt: Self.latestTimestamp, pushToken: "tok-existing")
        let incoming = record(id: "incoming", updatedAt: Self.middleTimestamp)

        let plan = LiveActivityReconciler.reconcile(
            [existing, incoming],
            preferredID: "incoming",
            keepEnded: true
        )
        #expect(plan.kept == incoming)
        #expect(plan.toEnd == ["existing"])
    }

    @Test func reconcileIgnoresRetiredActivitiesEvenWhenPreferred() {
        let retired = record(id: "retired", updatedAt: Self.latestTimestamp, pushToken: "tok-old")
        let current = record(id: "current", updatedAt: Self.middleTimestamp, pushToken: "tok-cur")

        let plan = LiveActivityReconciler.reconcile(
            [retired, current],
            preferredID: "retired",
            keepEnded: true,
            retiredIDs: ["retired"]
        )
        #expect(plan.kept == current)
        #expect(plan.toEnd == ["retired"])
    }

    @Test func reconcileEndsLingeringEndedCardsWhenLiveActivityExists() {
        let finishedCard = record(id: "finished", state: .ended, updatedAt: Self.latestTimestamp)
        let runningCard = record(id: "running", state: .active, updatedAt: Self.middleTimestamp)

        let plan = LiveActivityReconciler.reconcile([finishedCard, runningCard], keepEnded: true)
        #expect(plan.kept == runningCard)
        #expect(plan.toEnd == ["finished"])
    }

    @Test func reconcileHandlesEndedOnlyActivitiesByPolicy() {
        let olderFinished = record(id: "ended-1", state: .ended, updatedAt: Self.earlierTimestamp)
        let newerFinished = record(id: "ended-2", state: .ended, updatedAt: Self.middleTimestamp)

        let relayPlan = LiveActivityReconciler.reconcile([olderFinished, newerFinished], keepEnded: true)
        #expect(relayPlan.kept == newerFinished)
        #expect(relayPlan.toEnd == ["ended-1"])

        let appPlan = LiveActivityReconciler.reconcile([olderFinished, newerFinished], keepEnded: false)
        #expect(appPlan.kept == nil)
        #expect(appPlan.toEnd == ["ended-1", "ended-2"])
    }

    @Test func reconcileIgnoresDismissedActivities() {
        let dismissed = record(id: "gone", state: .dismissed, updatedAt: Self.latestTimestamp)
        let live = record(id: "live", state: .active, updatedAt: Self.earlierTimestamp)

        let plan = LiveActivityReconciler.reconcile([dismissed, live], keepEnded: true)
        #expect(plan.kept == live)
        #expect(plan.toEnd.isEmpty)

        let onlyDismissed = LiveActivityReconciler.reconcile([dismissed], keepEnded: true)
        #expect(onlyDismissed.kept == nil)
        #expect(onlyDismissed.toEnd.isEmpty)
    }

    @Test func reconcileTieBreaksEqualTimestampsByStateThenTokenThenID() {
        let staleWithToken = record(id: "stale", state: .stale, updatedAt: Self.middleTimestamp, pushToken: "tok")
        let activeNoToken = record(id: "active-a", state: .active, updatedAt: Self.middleTimestamp)
        let activeWithToken = record(id: "active-b", state: .active, updatedAt: Self.middleTimestamp, pushToken: "tok-b")

        let plan = LiveActivityReconciler.reconcile(
            [staleWithToken, activeNoToken, activeWithToken],
            keepEnded: true
        )
        #expect(plan.kept == activeWithToken)
        #expect(plan.toEnd == ["stale", "active-a"])
    }

    @Test func tokenSyncDoesNotSendSpuriousEndedOnColdLaunch() {
        var sync = LiveActivityTokenSync()
        #expect(sync.nextReport == nil)
        let endedChanged = sync.reportEnded()
        #expect(!endedChanged)
        #expect(sync.nextReport == nil)
    }

    @Test func tokenSyncKeepsFailedUploadPendingAndSupportsForcedResend() {
        var sync = LiveActivityTokenSync()
        let firstQueued = sync.reportToken("tok-1")
        #expect(firstQueued)
        #expect(sync.nextReport == .token("tok-1"))
        #expect(sync.nextReport?.payload == "tok-1")

        #expect(sync.nextReport == .token("tok-1"))
        sync.markAcknowledged(.token("tok-1"))
        #expect(sync.nextReport == nil)
        let duplicateQueued = sync.reportToken("tok-1")
        #expect(!duplicateQueued)

        let forcedQueued = sync.reportToken("tok-1", force: true)
        #expect(forcedQueued)
        #expect(sync.nextReport == .token("tok-1"))
    }

    @Test func tokenSyncOrdersNewTokenAfterEndedAndSupersedesPendingEnded() {
        var sync = LiveActivityTokenSync()
        let firstQueued = sync.reportToken("tok-1")
        #expect(firstQueued)
        sync.markAcknowledged(.token("tok-1"))

        let endedQueued = sync.reportEnded()
        #expect(endedQueued)
        #expect(sync.nextReport == .ended)
        #expect(sync.nextReport?.payload == nil)

        let replacementQueued = sync.reportToken("tok-2")
        #expect(replacementQueued)
        #expect(sync.nextReport == .token("tok-2"))

        sync.markAcknowledged(.ended)
        #expect(sync.nextReport == .token("tok-2"))

        sync.markAcknowledged(.token("tok-2"))
        #expect(sync.nextReport == nil)
    }

    @Test func tokenSyncResetDropsPendingReportsWhenLeavingRelayMode() {
        var sync = LiveActivityTokenSync()
        let queued = sync.reportToken("tok-1")
        #expect(queued)
        sync.reset()
        #expect(sync.nextReport == nil)
        let endedAfterReset = sync.reportEnded()
        #expect(!endedAfterReset)
    }
}
