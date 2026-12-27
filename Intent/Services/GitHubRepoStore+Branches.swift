import Foundation

extension GitHubRepoStore {
    // MARK: - Branches

    func branchState(owner: String, repo: String) -> GitHubBranchLoadState {
        branchCache[Self.branchKey(owner: owner, repo: repo)]?.state ?? GitHubBranchLoadState()
    }

    func branchState(for repo: GitHubRepo) -> GitHubBranchLoadState {
        branchCache[repo.branchCacheKey]?.state ?? GitHubBranchLoadState()
    }

    func cachedBranchListing(owner: String, repo: String) -> GitHubBranchListing? {
        branchState(owner: owner, repo: repo).listing
    }

    func cachedBranchListing(for repo: GitHubRepo) -> GitHubBranchListing? {
        branchState(for: repo).listing
    }

    func loadPickerBranches(for repo: GitHubRepo, now: Date = Date()) async {
        if let path = repo.localPath {
            if let entry = branchCache[repo.branchCacheKey],
               let listing = entry.state.listing, !listing.branches.isEmpty,
               Self.isFreshForPicker(entry.updatedAt, now: now) {
                return
            }
            _ = try? await loadLocalBranchListing(path: path)
            return
        }
        warmRepoCache(owner: repo.owner, repo: repo.name)
        if let entry = branchCache[Self.branchKey(owner: repo.owner, repo: repo.name)],
           let listing = entry.state.listing, !listing.branches.isEmpty,
           Self.isFreshForPicker(entry.updatedAt, now: now) {
            return
        }
        _ = try? await loadBranchListing(owner: repo.owner, repo: repo.name, defaultBranch: repo.defaultBranch)
    }

    @discardableResult
    func loadLocalBranchListing(path: String) async throws -> GitHubBranchListing {
        let key = Self.localBranchKey(path: path)
        if let inFlight = branchLoadTasks[key] {
            return try await inFlight.value
        }
        let generation = loadGeneration
        if branchCache[key]?.state.listing == nil {
            branchCache[key] = BranchCacheEntry(state: GitHubBranchLoadState())
        }
        let task = Task<GitHubBranchListing, Error> { [self] in
            try await fetchLocalBranchListing(path: path)
        }
        branchLoadTasks[key] = task
        defer {
            if generation == loadGeneration, branchLoadTasks[key] == task {
                branchLoadTasks[key] = nil
            }
        }
        do {
            let listing = try await task.value
            if generation == loadGeneration {
                branchCache[key] = BranchCacheEntry(state: GitHubBranchLoadState(listing: listing))
            }
            return listing
        } catch {
            if generation == loadGeneration, branchCache[key]?.state.listing == nil {
                branchCache[key] = BranchCacheEntry(state: GitHubBranchLoadState(error: error.localizedDescription))
            }
            throw error
        }
    }

    func fetchLocalBranchListing(path: String) async throws -> GitHubBranchListing {
        let result = try await connectionManager.request("git.getBranches", params: [
            "repoPath": path,
            "includeRemote": false
        ])
        let dict = result as? [String: Any]
        let branches = dict?["branches"] as? [String] ?? []
        let rawDefault = (dict?["defaultBranch"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let rawCurrent = (dict?["currentBranch"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        let defaultBranch: String? = if let rawDefault, branches.contains(rawDefault) {
            rawDefault
        } else if let rawCurrent, branches.contains(rawCurrent) {
            rawCurrent
        } else {
            rawDefault ?? rawCurrent
        }
        return GitHubBranchListing(branches: branches, defaultBranch: defaultBranch)
    }

    @discardableResult
    func loadBranchListing(
        owner: String, repo: String, defaultBranch: String? = nil
    ) async throws -> GitHubBranchListing {
        let key = Self.branchKey(owner: owner, repo: repo)
        if let inFlight = branchLoadTasks[key] {
            return try await inFlight.value
        }
        let generation = loadGeneration
        if branchCache[key]?.state.listing == nil {
            branchCache[key] = BranchCacheEntry(state: GitHubBranchLoadState(paint: branchCache[key]?.state.paint))
            paintCachedBranches(owner: owner, repo: repo, key: key, generation: generation)
        }
        let task = Task<GitHubBranchListing, Error> { [self] in
            var resolvedDefault = defaultBranch
            if resolvedDefault == nil {
                resolvedDefault = await fetchDefaultBranch(owner: owner, repo: repo)
            }
            let branches = try await fetchRemoteBranches(owner: owner, repo: repo)
            return GitHubBranchListing(branches: branches, defaultBranch: resolvedDefault)
        }
        branchLoadTasks[key] = task
        defer {
            if generation == loadGeneration, branchLoadTasks[key] == task {
                branchLoadTasks[key] = nil
            }
        }
        do {
            let listing = try await task.value
            if generation == loadGeneration {
                branchCache[key] = BranchCacheEntry(state: GitHubBranchLoadState(listing: listing))
            }
            return listing
        } catch {
            if generation == loadGeneration, branchCache[key]?.state.listing == nil {
                branchCache[key] = BranchCacheEntry(state: GitHubBranchLoadState(error: error.localizedDescription))
            }
            throw error
        }
    }

    private func paintCachedBranches(owner: String, repo: String, key: String, generation: Int) {
        latestBranchPaintTask = Task { [self] in
            guard let paint = await fetchCachedBranches(owner: owner, repo: repo),
                  generation == loadGeneration,
                  let state = branchCache[key]?.state, state.listing == nil, state.error == nil
            else { return }
            branchCache[key]?.state.paint = paint
        }
    }

    func fetchCachedBranches(owner: String, repo: String) async -> GitHubBranchListing? {
        do {
            let result = try await connectionManager.request("github.branches.listCached", params: [
                "owner": owner,
                "repo": repo
            ])
            guard let branches = (result as? [String: Any])?["branches"] as? [String],
                  !branches.isEmpty else { return nil }
            let defaultBranch = (result as? [String: Any])?["defaultBranch"] as? String
            return GitHubBranchListing(
                branches: branches,
                defaultBranch: defaultBranch.flatMap { $0.isEmpty ? nil : $0 }
            )
        } catch {
            AppLog.github.info("[GitHubRepoStore] github.branches.listCached miss: \(error)")
            return nil
        }
    }

    @discardableResult
    func warmRepoCache(owner: String, repo: String) -> Task<Void, Never>? {
        guard warmedRepos.insert(Self.branchKey(owner: owner, repo: repo)).inserted else { return nil }
        return Task { [self] in
            do {
                _ = try await connectionManager.request("repo.warmCache", params: [
                    "githubUrl": "https://github.com/\(owner)/\(repo)"
                ])
            } catch {
                AppLog.github.info("[GitHubRepoStore] repo.warmCache failed (ignored): \(error)")
            }
        }
    }

    private static func branchKey(owner: String, repo: String) -> String {
        "\(owner)/\(repo)".lowercased()
    }

    private static func localBranchKey(path: String) -> String {
        "local:\(path)"
    }

    func fetchRemoteBranches(owner: String, repo: String, prefix: String? = nil) async throws -> [String] {
        var params: [String: Any] = [
            "owner": owner,
            "repo": repo,
            "limit": Self.branchesLimit
        ]
        if let prefix, !prefix.isEmpty {
            params["prefix"] = prefix
        }
        let result = try await connectionManager.request("github.branches.list", params: params)
        return (result as? [String: Any])?["branches"] as? [String] ?? []
    }

    // MARK: - Query rewrite

    static func rewriteSearchQuery(_ input: String) -> String {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        guard let slash = trimmed.firstIndex(of: "/") else { return trimmed }
        let owner = trimmed[..<slash].trimmingCharacters(in: .whitespaces)
        let name = trimmed[trimmed.index(after: slash)...].trimmingCharacters(in: .whitespaces)
        switch (owner.isEmpty, name.isEmpty) {
        case (false, false): return "\(name) user:\(owner)"
        case (false, true): return "user:\(owner)"
        case (true, false): return name
        case (true, true): return ""
        }
    }
}
