import Foundation
import Observation

@MainActor
@Observable final class WorkspaceProviderOptions {
    enum State: Equatable {
        case failed
        case idle
        case loaded([ProviderInfo])
        case loading
    }

    struct DecodedOptions: Equatable {
        let providers: [ProviderInfo]
        let knownDisplayNames: [String: String]
        let baseDisplayNames: [String: String]
    }

    private(set) var state: State = .idle
    private(set) var hasAttemptedLoad = false
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    private var generation = 0
    private var knownDisplayNames: [String: String] = [:]
    private var baseDisplayNames: [String: String] = [:]
    private let connectionManager: ConnectionManagerRouting

    var providers: [ProviderInfo] {
        guard case let .loaded(providers) = state else { return [] }
        return providers
    }

    var isLoading: Bool { state == .idle || state == .loading }

    var guidance: String? {
        switch state {
        case .failed:
            "Couldn’t load provider settings from this host. Retry, or check that the host is up to date."
        case .loaded where providers.isEmpty:
            "No providers are enabled on this host. Enable a provider in the Intent desktop app, then retry."
        default:
            nil
        }
    }

    init(connectionManager: ConnectionManagerRouting) {
        self.connectionManager = connectionManager
    }

    func displayName(for providerId: String) -> String {
        if let known = knownDisplayNames[providerId] { return known }
        if case .loaded = state, ProviderInfo.isProfileReference(providerId) {
            let baseId = ProviderInfo.baseProviderId(for: providerId)
            let baseName = baseDisplayNames[baseId] ?? ProviderInfo.displayName(for: baseId)
            return ProviderInfo.profileDisplayName(baseDisplayName: baseName, profileName: "Removed profile")
        }
        return ProviderInfo.displayName(for: providerId)
    }

    func invalidate() {
        generation &+= 1
        loadTask = nil
        knownDisplayNames = [:]
        baseDisplayNames = [:]
        state = .idle
    }

    func reloadIfNeeded() async {
        guard hasAttemptedLoad else { return }
        await load()
    }

    func load() async {
        hasAttemptedLoad = true
        if let loadTask {
            await loadTask.value
            return
        }
        let startedAt = generation
        state = .loading
        let task = Task { await fetch(generation: startedAt) }
        loadTask = task
        await task.value
        guard startedAt == generation else { return }
        loadTask = nil
    }

    private func fetch(generation startedAt: Int) async {
        do {
            guard startedAt == generation else { return }
            let catalog = try await connectionManager.request("providers.catalog")
            guard startedAt == generation else { return }
            let settings = try await connectionManager.request("settings.get", params: ["path": "providers.enabled"])
            guard startedAt == generation else { return }
            let authentication = try await connectionManager.request(
                "host.providerAuthStatus",
                params: ["includeProfiles": true]
            )
            guard startedAt == generation else { return }
            let decoded = try Self.decodeCatalog(catalog: catalog, settings: settings, authentication: authentication)
            knownDisplayNames = decoded.knownDisplayNames
            baseDisplayNames = decoded.baseDisplayNames
            state = .loaded(decoded.providers)
        } catch {
            guard startedAt == generation else { return }
            knownDisplayNames = [:]
            baseDisplayNames = [:]
            state = .failed
            AppLog.agents.error("[WorkspaceProviderOptions] provider settings load failed: \(error)")
        }
    }

    static func decode(catalog: Any, settings: Any, authentication: Any) throws -> [ProviderInfo] {
        try decodeCatalog(catalog: catalog, settings: settings, authentication: authentication).providers
    }

    static func decodeCatalog(catalog: Any, settings: Any, authentication: Any) throws -> DecodedOptions {
        let decoder = JSONDecoder()
        let catalog = try decoder.decode(Catalog.self, from: JSONSerialization.data(withJSONObject: catalog))
        let settings = try decoder.decode(Enablement.self, from: JSONSerialization.data(withJSONObject: settings))
        let authentication = try decoder.decode(
            Authentication.self, from: JSONSerialization.data(withJSONObject: authentication)
        )
        guard settings.path == "providers.enabled",
              Set(catalog.providers.map(\.id)).count == catalog.providers.count,
              catalog.providers.allSatisfy({ !$0.id.isEmpty }) else {
            throw CocoaError(.coderReadCorrupt)
        }
        let profilesByBase = groupProfiles(catalog.profiles, catalogEntries: catalog.providers)
        let names = resolveDisplayNames(
            catalogEntries: catalog.providers,
            profilesByBase: profilesByBase,
            defaultNames: catalog.defaultNames
        )
        let authById = authenticationLookup(authentication.providers)
        let enabledProviders = catalog.providers.filter { entry in
            entry.visible && (!entry.canBeDisabled || settings.value[entry.id] == true)
        }
        let providers = enabledProviders.flatMap { entry -> [ProviderInfo] in
            let defaultInfo = ProviderInfo(
                id: entry.id,
                authenticated: authById[entry.id] ?? .unknown,
                displayName: names.known[entry.id]
            )
            let profileInfos = (profilesByBase[entry.id] ?? []).map { profile in
                ProviderInfo(
                    id: profile.providerRef,
                    authenticated: authById[profile.providerRef] ?? .unknown,
                    displayName: names.known[profile.providerRef]
                )
            }
            return [defaultInfo] + profileInfos
        }
        return DecodedOptions(
            providers: providers,
            knownDisplayNames: names.known,
            baseDisplayNames: names.base
        )
    }
}

private extension WorkspaceProviderOptions {
    static func groupProfiles(_ profiles: [ProfileEntry], catalogEntries: [CatalogEntry]) -> [String: [ProfileEntry]] {
        let profileCapable = Set(catalogEntries.filter(\.supportsProfiles).map(\.id))
        var seenRefs = Set<String>()
        var grouped: [String: [ProfileEntry]] = [:]
        for profile in profiles {
            let trimmedName = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard profileCapable.contains(profile.baseProviderId),
                  !profile.providerRef.isEmpty,
                  profile.providerRef != profile.baseProviderId,
                  !trimmedName.isEmpty,
                  seenRefs.insert(profile.providerRef).inserted else {
                continue
            }
            grouped[profile.baseProviderId, default: []].append(profile)
        }
        return grouped
    }

    static func resolveDisplayNames(
        catalogEntries: [CatalogEntry],
        profilesByBase: [String: [ProfileEntry]],
        defaultNames: [String: String]
    ) -> (known: [String: String], base: [String: String]) {
        var known: [String: String] = [:]
        var base: [String: String] = [:]
        for entry in catalogEntries {
            let baseName = trimmedNonEmpty(entry.displayName) ?? ProviderInfo.displayName(for: entry.id)
            base[entry.id] = baseName
            let baseProfiles = profilesByBase[entry.id] ?? []
            if baseProfiles.isEmpty {
                known[entry.id] = baseName
                continue
            }
            let defaultName = trimmedNonEmpty(defaultNames[entry.id]) ?? "Default"
            known[entry.id] = ProviderInfo.profileDisplayName(baseDisplayName: baseName, profileName: defaultName)
            for profile in baseProfiles {
                let profileName = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
                known[profile.providerRef] = ProviderInfo.profileDisplayName(
                    baseDisplayName: baseName,
                    profileName: profileName
                )
            }
        }
        return (known, base)
    }

    static func authenticationLookup(_ entries: [AuthenticationEntry]) -> [String: ProviderAuthentication] {
        entries.reduce(into: [:]) { lookup, entry in
            guard lookup[entry.id] == nil else { return }
            switch entry.authenticated {
            case true: lookup[entry.id] = .signedIn
            case false: lookup[entry.id] = .signedOut
            case nil: lookup[entry.id] = .unknown
            }
        }
    }

    static func trimmedNonEmpty(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    struct Catalog: Decodable {
        let providers: [CatalogEntry]
        let profiles: [ProfileEntry]
        let defaultNames: [String: String]

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CatalogCodingKeys.self)
            providers = try container.decode([CatalogEntry].self, forKey: .providers)
            profiles = try container.decodeIfPresent([ProfileEntry].self, forKey: .profiles) ?? []
            defaultNames = try container.decodeIfPresent([String: String].self, forKey: .defaultNames) ?? [:]
        }
    }

    enum CatalogCodingKeys: String, CodingKey {
        case defaultNames
        case profiles
        case providers
    }

    struct CatalogEntry: Decodable {
        let id: String
        let visible: Bool
        let canBeDisabled: Bool
        let displayName: String?
        let supportsProfiles: Bool

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CatalogEntryCodingKeys.self)
            id = try container.decode(String.self, forKey: .id)
            visible = try container.decode(Bool.self, forKey: .visible)
            canBeDisabled = try container.decode(Bool.self, forKey: .canBeDisabled)
            displayName = try container.decodeIfPresent(String.self, forKey: .displayName)
            supportsProfiles = try container.decodeIfPresent(Bool.self, forKey: .supportsProfiles) ?? false
        }
    }

    enum CatalogEntryCodingKeys: String, CodingKey {
        case canBeDisabled
        case displayName
        case id
        case supportsProfiles
        case visible
    }

    struct ProfileEntry: Decodable {
        let providerRef: String
        let baseProviderId: String
        let name: String
    }

    struct Enablement: Decodable {
        let path: String
        let value: [String: Bool]

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: EnablementCodingKeys.self)
            path = try container.decode(String.self, forKey: .path)
            value = try container.decodeNil(forKey: .value) ? [:] : container.decode([String: Bool].self, forKey: .value)
        }
    }

    enum EnablementCodingKeys: String, CodingKey {
        case path
        case value
    }

    struct Authentication: Decodable {
        let providers: [AuthenticationEntry]
    }

    struct AuthenticationEntry: Decodable {
        let id: String
        // swiftlint:disable:next discouraged_optional_boolean
        let authenticated: Bool?
    }
}
