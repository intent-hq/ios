import Foundation

struct GitHubRepo: Identifiable, Equatable {
    let owner: String
    let name: String
    let htmlUrl: String?
    let defaultBranch: String?
    let updatedAt: String?
    let localPath: String?

    init(
        owner: String,
        name: String,
        htmlUrl: String? = nil,
        defaultBranch: String? = nil,
        updatedAt: String? = nil,
        localPath: String? = nil
    ) {
        self.owner = owner
        self.name = name
        self.htmlUrl = htmlUrl
        self.defaultBranch = defaultBranch
        self.updatedAt = updatedAt
        self.localPath = localPath
    }

    var isLocal: Bool { localPath != nil }

    var id: String {
        if let localPath { return "local:\(localPath)" }
        return fullName
    }

    var githubFullName: String? {
        guard !owner.isEmpty, !name.isEmpty else { return nil }
        return "\(owner)/\(name)"
    }

    var fullName: String {
        if let localPath { return localPath }
        return "\(owner)/\(name)"
    }

    var avatarOwner: String? {
        guard !isLocal, !owner.isEmpty else { return nil }
        return owner
    }

    var branchCacheKey: String {
        if let localPath { return "local:\(localPath)" }
        return "\(owner)/\(name)".lowercased()
    }

    var dedupeKey: String {
        if let localPath { return "local:\(localPath)" }
        return id.lowercased()
    }

    func matches(queryPrefix: String) -> Bool {
        fullName.lowercased().hasPrefix(queryPrefix)
            || name.lowercased().hasPrefix(queryPrefix)
            || (githubFullName?.lowercased().hasPrefix(queryPrefix) ?? false)
    }

    static func isDaemonManagedCheckoutPath(_ path: String) -> Bool {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        return normalized.contains("/.clones/") || normalized.contains("/.repo-cache/")
    }

    static func folderName(from path: String) -> String {
        path.split { $0 == "/" || $0 == "\\" }
            .last
            .map(String.init) ?? ""
    }

    static func parseRepo(_ dict: [String: Any]) -> Self? {
        guard let owner = dict["owner"] as? String,
              let name = dict["name"] as? String,
              !owner.isEmpty, !name.isEmpty else { return nil }
        return Self(
            owner: owner,
            name: name,
            htmlUrl: dict["htmlUrl"] as? String,
            defaultBranch: dict["defaultBranch"] as? String,
            updatedAt: dict["updatedAt"] as? String
        )
    }

    static func parseRecentRepo(_ dict: [String: Any]) -> Self? {
        let path = (dict["path"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let path, !path.isEmpty {
            guard !isDaemonManagedCheckoutPath(path) else { return nil }
            let rawName = (dict["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = (rawName?.isEmpty == false ? rawName : nil) ?? folderName(from: path)
            guard !name.isEmpty else { return nil }
            let owner = (dict["owner"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return Self(
                owner: owner,
                name: name,
                htmlUrl: dict["htmlUrl"] as? String,
                defaultBranch: dict["defaultBranch"] as? String,
                updatedAt: (dict["lastUsedAt"] as? String) ?? (dict["updatedAt"] as? String),
                localPath: path
            )
        }
        return parseRepo(dict)
    }
}

struct GitHubBranchListing: Equatable {
    let branches: [String]
    let defaultBranch: String?
}

struct GitHubBranchLoadState: Equatable {
    var listing: GitHubBranchListing?
    var paint: GitHubBranchListing?
    var error: String?

    var displayed: GitHubBranchListing? { listing ?? paint }
}
