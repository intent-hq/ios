import Combine
import Foundation
import Observation
import Synchronization

@MainActor
@Observable final class WorkspaceChangesStore {
    private(set) var stagedChanges: [WorkspaceChange] = []
    private(set) var unstagedChanges: [WorkspaceChange] = []
    private(set) var commits: [WorkspaceCommit] = []
    private(set) var loadPhase = LoadPhase.idle
    private(set) var isTruncated = false
    private(set) var isLoadingMore = false
    private(set) var pageFailure: String?
    var isLoading: Bool { loadPhase.isLoading }
    var hasLoaded: Bool { loadPhase.hasLoaded }
    var errorMessage: String? { pageFailure ?? loadPhase.anyFailureMessage }
    private(set) var roots: [WorkspaceGitRoot] = []
    private(set) var selectedRootId: String?
    private(set) var repositoryErrorMessage: String?
    var selectedRoot: WorkspaceGitRoot? { roots.first { $0.id == selectedRootId } }
    var hasMoreCommits: Bool { nextToken != nil }

    nonisolated private struct ObservationWaiter: Sendable {
        let consumer: UUID
        let continuation: CheckedContinuation<Void, Never>
    }

    nonisolated private struct ObservationState: Sendable {
        var consumers: Set<UUID> = []
        var task: Task<Void, Never>?
        var taskToken = 0
        var waiters: [UUID: ObservationWaiter] = [:]
    }

    private var nextToken: String?
    @ObservationIgnored private var boundarySha: String?
    @ObservationIgnored private var workspaceId: String?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var registration = 0
    @ObservationIgnored nonisolated private let observationState = Mutex(ObservationState())
    @ObservationIgnored private var subscriptionId: String?
    @ObservationIgnored private var eventHandlerId: UUID?
    @ObservationIgnored let eventRefreshes = CoalescedRead()
    @ObservationIgnored private var cancellables = Set<AnyCancellable>()
    let connectionManager: ConnectionManagerRouting
    private let replaceGroup = "ios-changes-\(UUID().uuidString)"
    private static let pageSize = 50

    init(connectionManager: ConnectionManagerRouting = ConnectionManager.shared) {
        self.connectionManager = connectionManager
        connectionManager.connectionStatePublisher
            .dropFirst()
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard state == .connected else { return }
                Task { @MainActor [weak self] in
                    guard let self, isObserving, let workspaceId else { return }
                    subscriptionId = nil
                    startObservation(workspaceId: workspaceId, resubscribe: true)
                }
            }
            .store(in: &cancellables)
    }

    isolated deinit {
        let waiters = observationState.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.consumers.removeAll()
            state.task?.cancel()
            state.task = nil
            let pending = state.waiters.values.map(\.continuation)
            state.waiters.removeAll()
            return pending
        }
        for waiter in waiters { waiter.resume() }
        eventRefreshes.cancel()
        if let eventHandlerId { connectionManager.removeEventHandler(id: eventHandlerId) }
        if let subscriptionId { Self.release(subscriptionId, via: connectionManager) }
    }

    func refresh(workspaceId: String) async {
        guard !Task.isCancelled else { return }
        bind(workspaceId)
        revision &+= 1
        let requestRevision = revision
        loadPhase = loadPhase.beginningKeepingFailure()
        isLoadingMore = false
        defer {
            if revision == requestRevision { loadPhase = loadPhase.settled() }
        }
        await refreshRoots(workspaceId: workspaceId, requestRevision: requestRevision)
        guard owns(requestRevision), !Task.isCancelled else { return }
        let root = selectedRoot
        do {
            let snapshot = try await fetchChanges(workspaceId: workspaceId, root: root)
            guard owns(requestRevision), !Task.isCancelled else { return }
            let page = try await fetchCommits(workspaceId: workspaceId, root: root)
            guard owns(requestRevision), !Task.isCancelled else { return }
            stagedChanges = snapshot.changes.filter { $0.stage == "staged" }
            unstagedChanges = snapshot.changes.filter { $0.stage == "unstaged" }
            isTruncated = snapshot.isTruncated
            commits = Self.uniqueCommits(page.commits)
            nextToken = page.nextToken
            boundarySha = page.boundarySha
            pageFailure = nil
            loadPhase = .loaded(Date())
        } catch {
            guard owns(requestRevision), !Task.isCancelled, !(error is CancellationError),
                  let message = DiagnosticErrorOwnership.alertMessage(for: error) else { return }
            pageFailure = nil
            loadPhase = loadPhase.failingVisibly(message)
        }
    }

    func selectRoot(id: String?) async {
        guard !Task.isCancelled, let workspaceId else { return }
        guard id == nil || roots.contains(where: { $0.id == id }) else {
            repositoryErrorMessage = "This repository is no longer available. Refresh the repository list."
            return
        }
        guard selectedRootId != id else { return }
        revision &+= 1
        selectedRootId = id
        eventRefreshes.cancel()
        clearRows()
        await refresh(workspaceId: workspaceId)
    }

    func loadMoreCommits() async {
        guard !Task.isCancelled, !loadPhase.isLoading, !isLoadingMore,
              let workspaceId, let token = nextToken else { return }
        let requestRevision = revision
        isLoadingMore = true
        defer {
            if revision == requestRevision { isLoadingMore = false }
        }
        do {
            let page = try await fetchCommits(workspaceId: workspaceId, root: selectedRoot, nextToken: token)
            guard owns(requestRevision), !Task.isCancelled else { return }
            guard page.boundarySha == boundarySha else {
                await refresh(workspaceId: workspaceId)
                return
            }
            guard page.nextToken != token else { throw WorkspaceChangesDecodingError.invalidCommits }
            commits = Self.uniqueCommits(commits + page.commits)
            nextToken = page.nextToken
            pageFailure = nil
            loadPhase = loadPhase.clearingFailure()
        } catch {
            guard owns(requestRevision), !Task.isCancelled, !(error is CancellationError),
                  let message = DiagnosticErrorOwnership.alertMessage(for: error) else { return }
            pageFailure = message
        }
    }

    private func fetchChanges(workspaceId: String, root: WorkspaceGitRoot?) async throws -> WorkspaceChangesSnapshot {
        var params: [String: Any] = ["workspaceId": workspaceId]
        if let root {
            params["gitRootId"] = root.id
            params["forceRefresh"] = true
            let result = try await connectionManager.request("git.status", params: params)
            return try WorkspaceChangesSnapshot(result, rootId: root.id)
        }
        let result = try await connectionManager.request("file-tracking.getChanges", params: params)
        let tracked = try WorkspaceChangesSnapshot(result)
        params["forceRefresh"] = true
        let status = try await connectionManager.request("git.status", params: params)
        return try WorkspaceChangesSnapshot(status, rootId: "primary", trackedChanges: tracked.changes)
    }

    private func fetchCommits(
        workspaceId: String,
        root: WorkspaceGitRoot?,
        nextToken: String? = nil
    ) async throws -> WorkspaceCommitPage {
        var params: [String: Any] = [
            "workspaceId": workspaceId,
            "limit": Self.pageSize
        ]
        if let nextToken { params["nextToken"] = nextToken }
        if let root {
            params["gitRootId"] = root.id
            let result = try await connectionManager.request("git.commits", params: params)
            return try WorkspaceCommitPage(result, root: root)
        }
        params["includeOlder"] = false
        let result = try await connectionManager.request("file-tracking.loadCommits", params: params)
        return try WorkspaceCommitPage(result)
    }

    private static func uniqueCommits(_ commits: [WorkspaceCommit]) -> [WorkspaceCommit] {
        var hashes = Set<String>()
        return commits.filter { hashes.insert($0.hash).inserted }
    }

    private var isObserving: Bool { eventHandlerId != nil }

    private func owns(_ requestRevision: Int) -> Bool {
        workspaceId != nil && revision == requestRevision
    }

    private func bind(_ workspaceId: String) {
        guard self.workspaceId != workspaceId else { return }
        stopObserving()
        self.workspaceId = workspaceId
    }

    func stopObserving(consumer: UUID, preservingSnapshot: Bool = false) {
        let outcome = observationState.withLock { state -> (waiters: [CheckedContinuation<Void, Never>], isEmpty: Bool) in
            state.consumers.remove(consumer)
            let removed = state.waiters.filter { $0.value.consumer == consumer }
            for key in removed.keys { state.waiters.removeValue(forKey: key) }
            return (removed.values.map(\.continuation), state.consumers.isEmpty)
        }
        for waiter in outcome.waiters { waiter.resume() }
        guard outcome.isEmpty else { return }
        stopObserving(preservingSnapshot: preservingSnapshot)
    }

    func stopObserving(preservingSnapshot: Bool = false) {
        let waiters = observationState.withLock { state -> [CheckedContinuation<Void, Never>] in
            state.consumers.removeAll()
            state.task = nil
            let pending = state.waiters.values.map(\.continuation)
            state.waiters.removeAll()
            return pending
        }
        for waiter in waiters { waiter.resume() }
        registration &+= 1
        revision &+= 1
        eventRefreshes.cancel()
        if let eventHandlerId { connectionManager.removeEventHandler(id: eventHandlerId) }
        eventHandlerId = nil
        if let subscriptionId { Self.release(subscriptionId, via: connectionManager) }
        subscriptionId = nil
        guard !preservingSnapshot else { return }
        workspaceId = nil
        roots = []
        selectedRootId = nil
        repositoryErrorMessage = nil
        clearRows()
    }

    private func clearRows() {
        stagedChanges = []
        unstagedChanges = []
        commits = []
        nextToken = nil
        boundarySha = nil
        loadPhase = .idle
        isLoadingMore = false
        isTruncated = false
        pageFailure = nil
    }
}

extension WorkspaceChangesStore {
    func startObserving(workspaceId: String, consumer: UUID = UUID()) async {
        guard !Task.isCancelled else { return }
        bind(workspaceId)
        let wasObserving = isObserving
        let hasInFlightTask = observationState.withLock { state -> Bool in
            state.consumers.insert(consumer)
            return state.task != nil
        }
        if !wasObserving {
            startObservation(workspaceId: workspaceId, resubscribe: true)
        } else if !hasInFlightTask, !hasLoaded, !isLoading {
            startObservation(workspaceId: workspaceId, resubscribe: false)
        }
        await waitForObservation(consumer: consumer)
    }

    private func startObservation(workspaceId: String, resubscribe: Bool) {
        let currentRegistration: Int
        if resubscribe {
            registration &+= 1
            revision &+= 1
            currentRegistration = registration
            eventRefreshes.cancel()
            loadPhase = loadPhase.beginningKeepingFailure()
            isLoadingMore = false
            if let eventHandlerId { connectionManager.removeEventHandler(id: eventHandlerId) }
            if let subscriptionId { Self.release(subscriptionId, via: connectionManager) }
            subscriptionId = nil
            eventHandlerId = connectionManager.onEvent { [weak self] _, params in
                Task { @MainActor [weak self] in
                    guard let self, registration == currentRegistration else { return }
                    handleEvent(params)
                }
            }
        } else {
            currentRegistration = registration
        }
        let token = observationState.withLock { state -> Int in
            if resubscribe { state.task?.cancel() }
            state.taskToken &+= 1
            return state.taskToken
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            await runObservation(
                workspaceId: workspaceId,
                registration: currentRegistration,
                token: token,
                resubscribe: resubscribe
            )
        }
        observationState.withLock { state in
            guard state.taskToken == token else { return }
            state.task = task
        }
    }

    private func runObservation(
        workspaceId: String,
        registration currentRegistration: Int,
        token: Int,
        resubscribe: Bool
    ) async {
        defer { finishObservationTask(token: token) }
        if resubscribe {
            await subscribe(workspaceId: workspaceId, registration: currentRegistration)
            guard registration == currentRegistration, isObserving, !Task.isCancelled else { return }
        }
        await refresh(workspaceId: workspaceId)
    }

    private func finishObservationTask(token: Int) {
        let waiters = observationState.withLock { state -> [CheckedContinuation<Void, Never>] in
            guard state.taskToken == token else { return [] }
            state.task = nil
            let pending = state.waiters.values.map(\.continuation)
            state.waiters.removeAll()
            return pending
        }
        for waiter in waiters { waiter.resume() }
    }

    private func waitForObservation(consumer: UUID) async {
        let waiterId = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let shouldResumeImmediately = observationState.withLock { state -> Bool in
                    if Task.isCancelled || state.task == nil || !state.consumers.contains(consumer) {
                        return true
                    }
                    state.waiters[waiterId] = ObservationWaiter(consumer: consumer, continuation: continuation)
                    return false
                }
                if shouldResumeImmediately {
                    continuation.resume()
                }
            }
        } onCancel: { [weak self] in
            guard let self else { return }
            let outcome = observationState.withLock { state -> (waiter: CheckedContinuation<Void, Never>?, cancelledLast: Bool) in
                let waiter = state.waiters.removeValue(forKey: waiterId)?.continuation
                state.consumers.remove(consumer)
                if state.consumers.isEmpty {
                    state.task?.cancel()
                    state.task = nil
                    return (waiter, true)
                }
                return (waiter, false)
            }
            outcome.waiter?.resume()
            if outcome.cancelledLast {
                Task { @MainActor [weak self] in
                    self?.finishStopIfNoObservers()
                }
            }
        }
        if Task.isCancelled {
            finishStopIfNoObservers(removing: consumer)
        }
    }

    private func finishStopIfNoObservers(removing consumer: UUID? = nil) {
        let isEmpty = observationState.withLock { state -> Bool in
            if let consumer { state.consumers.remove(consumer) }
            return state.consumers.isEmpty
        }
        guard isEmpty, isObserving else { return }
        stopObserving(preservingSnapshot: false)
    }

    private func subscribe(workspaceId: String, registration currentRegistration: Int) async {
        do {
            let result = try await connectionManager.request("events.subscribe", params: [
                "workspaceId": workspaceId,
                "eventTypes": ["changes:tracked", "changes:git-status", "git:*", "gitRoot:*"],
                "replaceGroup": replaceGroup
            ])
            guard let dictionary = result as? [String: Any],
                  let remoteId = dictionary["subscriptionId"] as? String, !remoteId.isEmpty else {
                throw WorkspaceChangesDecodingError.invalidChanges
            }
            guard registration == currentRegistration, isObserving, !Task.isCancelled else {
                Self.release(remoteId, via: connectionManager)
                return
            }
            subscriptionId = remoteId
        } catch {
            if registration == currentRegistration, !Task.isCancelled {
                AppLog.workspace.error("[WorkspaceChangesStore] events.subscribe failed: \(error)")
            }
        }
    }

    private func handleEvent(_ params: Any) {
        guard isObserving, let workspaceId,
              let envelope = params as? [String: Any] else { return }
        let event = envelope["event"] as? [String: Any] ?? envelope
        let data = event["data"] as? [String: Any] ?? [:]
        guard let type = event["type"] as? String,
              type == "changes:tracked" || type == "changes:git-status"
              || type.hasPrefix("git:") || type.hasPrefix("gitRoot:"),
              (data["workspaceId"] as? String ?? event["workspaceId"] as? String) == workspaceId else { return }
        if let subscriptionId, let receivedId = envelope["subscriptionId"] as? String,
           receivedId != subscriptionId { return }
        if !type.hasPrefix("gitRoot:"),
           let rootId = data["gitRootId"] as? String, rootId != selectedRootId { return }
        queueRefresh(workspaceId: workspaceId)
    }

    private func queueRefresh(workspaceId: String) {
        revision &+= 1
        isLoadingMore = false
        guard eventRefreshes.invalidate() else { return }
        let currentRegistration = registration
        Task { @MainActor [weak self] in
            guard let self, registration == currentRegistration else { return }
            while await eventRefreshes.run(isCurrent: { [weak self] in
                self?.registration == currentRegistration
            }, pass: { [weak self] _ in
                await self?.refresh(workspaceId: workspaceId)
            }) {}
        }
    }

    private static func release(_ subscriptionId: String, via connectionManager: ConnectionManagerRouting) {
        Task { @MainActor in
            do {
                _ = try await connectionManager.request("events.unsubscribe", params: ["subscriptionId": subscriptionId])
            } catch {
                AppLog.workspace.error("[WorkspaceChangesStore] events.unsubscribe failed: \(error)")
            }
        }
    }
}

extension WorkspaceChangesStore {
    private func refreshRoots(workspaceId: String, requestRevision: Int) async {
        do {
            let result = try await connectionManager.request("gitRoot.list", params: ["workspaceId": workspaceId])
            guard owns(requestRevision), !Task.isCancelled else { return }
            roots = try WorkspaceGitRoot.parseList(result)
            repositoryErrorMessage = nil
            if selectedRootId != nil, selectedRoot == nil {
                selectedRootId = nil
                clearRows()
                loadPhase = .loading(lastLoadedAt: nil)
            }
        } catch {
            guard owns(requestRevision), !Task.isCancelled, !(error is CancellationError),
                  let message = DiagnosticErrorOwnership.alertMessage(for: error) else { return }
            repositoryErrorMessage = "Couldn’t load repositories. \(message)"
        }
    }
}
