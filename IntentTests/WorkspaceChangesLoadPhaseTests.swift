import Foundation
@testable import Intent
import Testing

@MainActor
struct WorkspaceChangesLoadPhaseTests {
    private static let offline = NSError(
        domain: "WebSocket", code: -1, userInfo: [NSLocalizedDescriptionKey: "Request timed out"]
    )

    private func makeFake() -> FakeConnectionManager {
        let fake = FakeConnectionManager()
        fake.responseMap["gitRoot.list"] = ["gitRoots": [] as [[String: Any]]]
        fake.responseMap["file-tracking.getChanges"] = WorkspaceChangesFixture.snapshot([WorkspaceChangesFixture.change()])
        fake.responseMap["git.status"] = ["files": [["path": "src/main.swift", "status": "M", "staged": false]]]
        fake.responseMap["file-tracking.loadCommits"] = WorkspaceChangesFixture.page(["first"], nextToken: "page-2")
        return fake
    }

    @Test func movesFromLoadingToLoaded() async throws {
        let fake = makeFake()
        fake.pendingMethods = ["file-tracking.getChanges"]
        let store = WorkspaceChangesStore(connectionManager: fake)
        let refresh = Task { await store.refresh(workspaceId: "workspace-1") }
        try await fake.waitForPendingRequests("file-tracking.getChanges")
        #expect(store.loadPhase == .loading(lastLoadedAt: nil))

        fake.resolvePending("file-tracking.getChanges", with: WorkspaceChangesFixture.snapshot([WorkspaceChangesFixture.change()]))
        await refresh.value
        #expect(store.loadPhase.hasLoaded && !store.isLoading)
        #expect(store.unstagedChanges.count == 1)
    }

    @Test func anEmptySnapshotIsLoadedNotFailed() async {
        let fake = makeFake()
        fake.responseMap["file-tracking.getChanges"] = WorkspaceChangesFixture.snapshot()
        fake.responseMap["git.status"] = ["files": [] as [[String: Any]]]
        fake.responseMap["file-tracking.loadCommits"] = WorkspaceChangesFixture.page()
        let store = WorkspaceChangesStore(connectionManager: fake)
        await store.refresh(workspaceId: "workspace-1")
        #expect(store.loadPhase.hasLoaded && store.errorMessage == nil)
        #expect(store.unstagedChanges.isEmpty && store.stagedChanges.isEmpty && store.commits.isEmpty)
    }

    @Test func aFailedFirstLoadIsFailedNotLoading() async {
        let fake = makeFake()
        fake.errorMap["file-tracking.getChanges"] = Self.offline
        let store = WorkspaceChangesStore(connectionManager: fake)
        await store.refresh(workspaceId: "workspace-1")
        #expect(store.loadPhase == .failed("Request timed out"))
        #expect(!store.isLoading && !store.hasLoaded)
    }

    @Test func aConnectionLossWaitsForReconnectInsteadOfFailing() async throws {
        let fake = makeFake()
        fake.errorMap["gitRoot.list"] = ConnectionManager.notConnectedRequestError()
        fake.errorMap["file-tracking.getChanges"] = ConnectionManager.notConnectedRequestError()
        let store = WorkspaceChangesStore(connectionManager: fake)
        await store.refresh(workspaceId: "workspace-1")
        #expect(store.loadPhase == .idle)
        #expect(store.errorMessage == nil && store.repositoryErrorMessage == nil)

        fake.errorMap = [:]
        await store.refresh(workspaceId: "workspace-1")
        let loadedAt = try #require(store.loadPhase.lastLoadedAt)
        fake.errorMap["file-tracking.getChanges"] = ConnectionManager.notConnectedRequestError()
        fake.errorMap["file-tracking.loadCommits"] = ConnectionManager.notConnectedRequestError()
        await store.refresh(workspaceId: "workspace-1")
        await store.loadMoreCommits()
        #expect(store.loadPhase == .loaded(loadedAt) && store.errorMessage == nil)
        #expect(store.unstagedChanges.count == 1 && store.commits.count == 1)
    }

    @Test func aFailedRefreshKeepsRowsAndTheMessageThroughRetry() async throws {
        let fake = makeFake()
        let store = WorkspaceChangesStore(connectionManager: fake)
        await store.refresh(workspaceId: "workspace-1")
        let loadedAt = try #require(store.loadPhase.lastLoadedAt)
        fake.errorMap["file-tracking.getChanges"] = Self.offline

        await store.refresh(workspaceId: "workspace-1")
        #expect(store.loadPhase == .refreshFailed("Request timed out", lastLoadedAt: loadedAt))
        #expect(store.unstagedChanges.count == 1 && store.errorMessage == "Request timed out")

        fake.errorMap.removeValue(forKey: "file-tracking.getChanges")
        fake.pendingMethods = ["file-tracking.getChanges"]
        let retry = Task { await store.refresh(workspaceId: "workspace-1") }
        try await fake.waitForPendingRequests("file-tracking.getChanges")
        #expect(store.loadPhase == .loadingKeepingFailure("Request timed out", lastLoadedAt: loadedAt))
        #expect(store.errorMessage == "Request timed out" && store.unstagedChanges.count == 1)
        fake.responseMap["git.status"] = ["files": [] as [[String: Any]]]
        fake.resolvePending("file-tracking.getChanges", with: WorkspaceChangesFixture.snapshot())
        await retry.value
        #expect(store.loadPhase.hasLoaded && store.errorMessage == nil && store.unstagedChanges.isEmpty)
    }

    @Test func anEventRefreshAfterAFailureKeepsTheMessageWhileItRuns() async throws {
        let fake = makeFake()
        fake.responseMap["events.subscribe"] = ["subscriptionId": "changes-subscription"]
        fake.responseMap["events.unsubscribe"] = [:] as [String: Any]
        fake.errorMap["file-tracking.getChanges"] = Self.offline
        let store = WorkspaceChangesStore(connectionManager: fake)
        await store.startObserving(workspaceId: "workspace-1")
        #expect(store.loadPhase == .failed("Request timed out"))

        fake.errorMap.removeValue(forKey: "file-tracking.getChanges")
        fake.pendingMethods = ["file-tracking.getChanges"]
        fake.deliverEvent(method: "events.event", params: [
            "subscriptionId": "changes-subscription",
            "event": ["type": "changes:tracked", "data": ["workspaceId": "workspace-1"]]
        ])
        try await fake.waitForPendingRequests("file-tracking.getChanges")
        #expect(store.loadPhase == .loadingKeepingFailure("Request timed out", lastLoadedAt: nil))
        #expect(store.isLoading && store.errorMessage != nil)

        fake.failPending("file-tracking.getChanges", with: Self.offline)
        try await waitUntil("event refresh settles") { !store.isLoading }
        #expect(store.loadPhase == .failed("Request timed out"))
        store.stopObserving()
    }

    @Test func aFailedPageIsAPageFailureThatARefreshClears() async {
        let fake = makeFake()
        let store = WorkspaceChangesStore(connectionManager: fake)
        await store.refresh(workspaceId: "workspace-1")
        fake.errorMap["file-tracking.loadCommits"] = Self.offline

        await store.loadMoreCommits()
        #expect(store.pageFailure == "Request timed out")
        #expect(store.loadPhase.hasLoaded && store.loadPhase.anyFailureMessage == nil)
        #expect(store.errorMessage == "Request timed out")

        fake.errorMap.removeValue(forKey: "file-tracking.loadCommits")
        await store.refresh(workspaceId: "workspace-1")
        #expect(store.pageFailure == nil && store.errorMessage == nil)
    }

    @Test func stoppingReturnsToIdle() async {
        let fake = makeFake()
        fake.errorMap["file-tracking.getChanges"] = Self.offline
        let store = WorkspaceChangesStore(connectionManager: fake)
        await store.refresh(workspaceId: "workspace-1")
        store.stopObserving()
        #expect(store.loadPhase == .idle && store.errorMessage == nil)
    }
}
