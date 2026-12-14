import Foundation

struct WorkspaceProposalEdits: Equatable {
    var title: String
    var initialPrompt: String
    var githubRepository: String?
    var baseRef: String?
    var specialist: String?
    var provider: String?
    var model: String?
    var reasoningEffort: String?
}

struct WorkspaceCreationProposal {
    private let params: [String: Any]
    private let preview: [String: AnyCodable]

    init?(_ proposal: ActionProposal) {
        guard proposal.kind == "workspace-create",
              proposal.payload["operation"]?.stringValue == "workspace.create",
              let params = proposal.payload["params"]?.value as? [String: Any] else { return nil }
        self.params = params
        preview = proposal.preview.workspaceCreate
    }

    var isSibling: Bool { preview["mode"]?.stringValue == "sibling" }
    var title: String { params["title"] as? String ?? preview["title"]?.stringValue ?? "" }
    var initialPrompt: String {
        if let prompt = initialAgent["prompt"] as? String ?? preview["initialPrompt"]?.stringValue { return prompt }
        return params["initialMessage"] as? String ?? params["initialPrompt"] as? String
            ?? params["prompt"] as? String ?? params["message"] as? String ?? ""
    }
    var repository: String { githubURL ?? repositoryPath ?? "" }
    var branch: String? { params["baseRef"] as? String }
    var specialist: String? { initialAgent["specialist"] as? String ?? preview["specialist"]?.stringValue ?? params["specialist"] as? String }
    var provider: String? { initialAgent["provider"] as? String }
    var model: String? { initialAgent["model"] as? String }
    var reasoningEffort: String? { initialAgent["reasoningEffort"] as? String }
    var edits: WorkspaceProposalEdits {
        WorkspaceProposalEdits(
            title: title,
            initialPrompt: initialPrompt,
            baseRef: branch,
            specialist: specialist,
            provider: provider,
            model: model,
            reasoningEffort: reasoningEffort
        )
    }
    var githubFullName: String? {
        if let name = githubURL.flatMap(Self.githubFullName(from:)) { return name }
        guard let owner = params["repositoryOwner"] as? String, let name = params["repositoryName"] as? String,
              !owner.isEmpty, !name.isEmpty else { return nil }
        return "\(owner)/\(name)"
    }

    static func githubFullName(from url: String) -> String? {
        guard let components = URLComponents(string: url), components.host?.lowercased() == "github.com" else { return nil }
        let parts = components.path.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        let name = parts[1].hasSuffix(".git") ? String(parts[1].dropLast(".git".count)) : parts[1]
        return name.isEmpty ? nil : "\(parts[0])/\(name)"
    }

    private var initialAgent: [String: Any] { params["initialAgent"] as? [String: Any] ?? [:] }
    private var repositoryPath: String? {
        params["repositoryPath"] as? String ?? (isSibling ? nil : preview["repoPath"]?.stringValue)
    }
    private var githubURL: String? {
        params["githubUrl"] as? String ?? (isSibling ? nil : preview["githubUrl"]?.stringValue)
    }

    func request(edits: WorkspaceProposalEdits, fallbackKey: String) throws -> [String: Any] {
        var result = params
        let title = edits.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let prompt = edits.initialPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !repository.isEmpty else { throw WorkspaceProposalError.missingRepository }
        result["title"] = title.isEmpty ? nil : title
        let clonePath = params["clonePath"] as? String ?? (isSibling ? nil : preview["clonePath"]?.stringValue)
        result["githubUrl"] = githubURL
        result["clonePath"] = clonePath
        result["repositoryPath"] = githubURL?.isEmpty == false && (clonePath ?? "").isEmpty ? nil : repositoryPath
        if result["isNewRepo"] == nil, !isSibling { result["isNewRepo"] = preview["isNewRepo"]?.value }
        if result["scope"] == nil, !isSibling { result["scope"] = preview["scope"]?.stringValue }
        if let repository = edits.githubRepository, repository != githubFullName {
            for key in ["repositoryPath", "clonePath", "repositoryOwner", "repositoryName", "isNewRepo", "prNumber"] {
                result[key] = nil
            }
            result["githubUrl"] = "https://github.com/\(repository)"
        }
        result["baseRef"] = edits.baseRef
        let key = (params["idempotencyKey"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        result["idempotencyKey"] = key?.isEmpty == false ? params["idempotencyKey"] : fallbackKey
        var agent = initialAgent
        agent.removeValue(forKey: "agentId")
        let specialist = edits.specialist ?? self.specialist
        if specialist != self.specialist { agent["name"] = nil }
        agent["provider"] = edits.provider
        agent["model"] = edits.provider == nil ? nil : edits.model
        agent["reasoningEffort"] = edits.model == nil ? nil : edits.reasoningEffort
        agent["prompt"] = prompt.isEmpty ? nil : prompt
        agent["specialist"] = specialist
        agent["name"] = agent["name"] as? String ?? "Agent"
        agent["agentType"] = agent["agentType"] as? String ?? "workspace"
        var metadata = agent["metadata"] as? [String: Any] ?? [:]
        metadata["isInitialAgent"] = true
        if let specialist { metadata["specialist"] = specialist }
        agent["metadata"] = metadata
        result["initialAgent"] = agent
        return result
    }
}

enum WorkspaceProposalError: LocalizedError {
    case missingRepository

    var errorDescription: String? { "This proposal is missing its repository. Ask the agent to propose it again." }
}
