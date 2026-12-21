#if DEBUG
import Foundation

extension DemoFixtures {
    private static var workspaceCreationKeys: [WorkspaceRepositorySource: String] = [:]

    static func workspaceCreationResponse(for method: String, params: [String: Any]) -> Any {
        switch method {
        case "github.authStatus":
            return ["isConfigured": !LaunchOptions.current.contains("--demo-github-disconnected")]
        case "host.directoryStatus":
            let path = params["path"] as? String ?? ""
            return ["exists": path.hasSuffix("/existing-project") || workspaceCreationKeys[.newRepository(path: path)] != nil, "path": path]
        case "workspace.create":
            return workspaceCreateResponse(params: params)
        case "repo.list":
            return recentReposResponse()
        case "git.getBranches":
            return [
                "branches": ["main", "experiment/offline"],
                "remoteBranches": [String](),
                "currentBranch": "main",
                "defaultBranch": "main"
            ]
        case "github.repos.list":
            return [
                "repos": [
                    ["owner": "nova-labs", "name": "console", "defaultBranch": "main"],
                    ["owner": "nova-labs", "name": "docs", "defaultBranch": "main"]
                ]
            ]
        case "github.repos.search" where params["query"] as? String == "archive":
            return ["repos": [["owner": "nova-labs", "name": "archive", "defaultBranch": "main"]]]
        case "github.branches.list", "github.branches.listCached":
            return ["branches": ["main", "feature/docs"], "defaultBranch": "main"]
        default:
            return providerOptionsResponse(for: method, params: params)
        }
    }

    private static func providerOptionsResponse(for method: String, params: [String: Any]) -> Any {
        switch method {
        case "providers.catalog":
            let providers = ["auggie", "codex"].map { id in
                ["id": id, "visible": true, "canBeDisabled": true] as [String: Any]
            }
            return ["providers": providers]
        case "settings.get" where params["path"] as? String == "providers.enabled":
            return ["path": "providers.enabled", "value": ["auggie": true, "codex": true]]
        case "settings.get" where params["path"] as? String == "model.defaultProvider":
            return ["path": "model.defaultProvider", "value": "codex"]
        case "host.providerAuthStatus":
            let providers = ["auggie", "codex"].map { id in
                ["id": id, "authenticated": true] as [String: Any]
            }
            return ["providers": providers]
        case "models.list":
            let provider = params["providerId"] as? String ?? "auggie"
            if LaunchOptions.current.contains("--demo-model-catalog-empty") {
                return ["models": [[String: Any]]()]
            }
            return [
                "models": [
                    ["id": "default-model", "name": "Default Model", "provider": provider, "isDefault": true],
                    [
                        "id": "named-model", "name": "Named Model", "provider": provider, "isDefault": false,
                        "effortLevels": ["low", "medium", "high"]
                    ]
                ]
            ]
        default:
            return [String: Any]()
        }
    }

    private static func recentReposResponse() -> Any {
        var repos: [[String: Any]] = []
        if LaunchOptions.current.contains("--demo-local-repos") {
            repos += [
                [
                    "path": "/Users/demo/Developer/local-notes",
                    "name": "local-notes",
                    "addedAt": "2026-08-01T10:00:00Z",
                    "lastUsedAt": "2026-08-10T10:00:00Z"
                ],
                [
                    "path": "/Users/demo/Developer/sandbox",
                    "name": "sandbox",
                    "owner": "nova-labs",
                    "addedAt": "2026-08-01T10:00:00Z",
                    "lastUsedAt": "2026-08-09T10:00:00Z"
                ]
            ]
        }
        if LaunchOptions.current.contains("--demo-recent-repos") {
            let names = ["console", "mobile", "web", "design", "api", "billing", "analytics", "infra", "cli", "auth", "sdk", "examples"]
            repos += names.map { ["owner": "nova-labs", "name": $0, "defaultBranch": "main"] }
        }
        return ["repos": repos]
    }

    private static func workspaceCreateResponse(params: [String: Any]) -> Any {
        if params["isNewRepo"] as? Bool == true {
            guard let path = params["repositoryPath"] as? String else { return [String: Any]() }
            return workspaceCreationRetryResponse(source: .newRepository(path: path), path: path, params: params)
        }
        if params["githubUrl"] == nil,
           let path = params["repositoryPath"] as? String,
           let branch = params["baseRef"] as? String {
            return ["workspace": ["id": "demo-local-workspace", "title": GitHubRepo.folderName(from: path), "repositoryPath": path, "branch": branch]]
        }
        guard LaunchOptions.current.contains("--demo-github-create-retry"),
              let url = params["githubUrl"] as? String, let branch = params["baseRef"] as? String else { return [String: Any]() }
        return workspaceCreationRetryResponse(source: .github(url: url, baseRef: branch), path: "~/Developer/console", params: params)
    }

    private static func workspaceCreationRetryResponse(source: WorkspaceRepositorySource, path: String, params: [String: Any]) -> Any {
        guard let key = params["idempotencyKey"] as? String else { return [String: Any]() }
        if workspaceCreationKeys[source] == key {
            return ["workspace": ["id": "demo-retried-workspace", "title": "My New Project", "repositoryPath": path]]
        }
        workspaceCreationKeys[source] = key
        return [String: Any]()
    }
}

extension DemoFixtures {
    // MARK: - Specialists

    static var specialists: [[String: Any]] {
        [
            [
                "id": "implementor",
                "name": "Implementor",
                "description": "Implements a scoped task end to end."
            ],
            [
                "id": "verifier",
                "name": "Verifier",
                "description": "Reviews and verifies completed work."
            ]
        ]
    }
}
#endif
