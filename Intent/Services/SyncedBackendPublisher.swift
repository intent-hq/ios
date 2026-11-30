import Foundation
import Security

protocol SyncedKeychainWriting: SyncedKeychainListing {
    func add(_ attributes: [String: Any]) -> OSStatus
    func update(matching query: [String: Any], attributes: [String: Any]) -> OSStatus
    func delete(matching query: [String: Any]) -> OSStatus
}

extension SyncedKeychainWriting {
    func delete(matching _: [String: Any]) -> OSStatus { errSecUnimplemented }
}

extension SecItemSyncedKeychain: SyncedKeychainWriting {
    func delete(matching query: [String: Any]) -> OSStatus { SecItemDelete(query as CFDictionary) }

    func add(_ attributes: [String: Any]) -> OSStatus {
        SecItemAdd(attributes as CFDictionary, nil)
    }

    func update(matching query: [String: Any], attributes: [String: Any]) -> OSStatus {
        SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
    }
}

struct SyncedBackendPublisher {
    enum Outcome: Equatable {
        case published
        case retry
        case superseded(SyncedBackendRecord)
    }

    let keychain: any SyncedKeychainWriting
    let accessGroup: String?
    var now: () -> Date = Date.init

    private static let millisecondsPerSecond: Double = 1000

    static func production() -> Self? {
        guard !DemoMode.isEnabled,
              NSClassFromString("XCTestCase") == nil,
              !LaunchOptions.current.isTestOrPreviewHost
        else { return nil }
        return Self(keychain: SecItemSyncedKeychain(), accessGroup: SyncedBackendRegistry.resolveSharedAccessGroup())
    }

    func pairingClock(for connection: StoredConnection) -> Double {
        var clock = max(
            floor(now().timeIntervalSince1970 * Self.millisecondsPerSecond),
            max(connection.syncUpdatedAt ?? 0, connection.pendingSyncUpdatedAt ?? 0) + 1
        )
        if let target = target(for: connection), case .rows(let rows) = readRows() {
            for entry in rows.compactMap(Entry.init) where matches(entry, connection: connection, target: target) {
                clock = max(clock, entry.record.updatedAt + 1)
            }
        }
        return clock
    }

    func publish(_ connection: StoredConnection) -> Outcome {
        guard let clock = connection.pendingSyncUpdatedAt,
              let target = target(for: connection),
              case .rows(let rows) = readRows()
        else { return .retry }
        let entries = rows.compactMap(Entry.init)
        let winner = self.winner(in: entries, connection: connection, target: target)
        if let winner, winner.record.updatedAt >= clock {
            return acknowledges(connection, record: winner.record, clock: clock)
                ? .published : .superseded(winner.record)
        }
        let host = winner?.record.port == connection.server.port ? winner?.record.host ?? target.host : target.host
        let account = Self.account(host: host, port: connection.server.port)
        guard !rows.contains(where: { blocks($0, connection: connection, accounts: [target.account, account]) })
        else { return .retry }
        guard let payload = payload(connection, host: host, winner: winner, clock: clock) else { return .retry }
        return write(payload, account: account, rows: rows, exists: entries.contains { $0.account == account })
    }

    func publishRoutes(_ connection: StoredConnection) -> Outcome {
        guard let pending = connection.pendingRoutePublication,
              let target = target(for: connection), case .rows(let rows) = readRows(),
              let winner = self.winner(in: rows.compactMap(Entry.init), connection: connection, target: target)
        else { return .retry }
        guard !winner.record.deleted else { return .superseded(winner.record) }
        guard !rows.contains(where: { blocks($0, connection: connection, accounts: [target.account, winner.account]) })
        else { return .retry }
        let hosts = PersistenceManager.mergeHostLists(existing: winner.record.hosts, incoming: pending.hosts)
        let route = selectedRoute(pending, record: winner.record)
        if hosts == winner.record.hosts, route == winner.record.tcAddress { return .published }
        var object = winner.object
        object["hosts"] = hosts
        if let route { object["tcAddress"] = route }
        object["updatedAt"] = max(pending.updatedAt, winner.record.updatedAt + 1)
        guard let payload = try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]) else { return .retry }
        return write(payload, account: winner.account, rows: rows, exists: true)
    }

    private func selectedRoute(_ pending: PendingBackendRoutePublication, record: SyncedBackendRecord) -> String? {
        guard let desired = pending.tcAddress else { return record.tcAddress }
        if let remote = record.tcAddress, remote != desired, remote != pending.previousTcAddress,
           record.updatedAt >= (pending.tcUpdatedAt ?? pending.updatedAt) {
            return remote
        }
        return desired
    }

    func routeClock(for connection: StoredConnection) -> Double {
        max(
            floor(now().timeIntervalSince1970 * Self.millisecondsPerSecond),
            max(connection.syncUpdatedAt ?? 0, connection.pendingRoutePublication?.updatedAt ?? 0) + 1
        )
    }

    private func winner(in entries: [Entry], connection: StoredConnection, target: Target) -> Entry? {
        entries
            .filter { matches($0, connection: connection, target: target) }
            .reduce(nil as Entry?) { winner, entry in
                guard let winner else { return entry }
                return entry.record.wins(over: winner.record) ? entry : winner
            }
    }

    private func write(_ payload: Data, account: String, rows: [[String: Any]], exists: Bool) -> Outcome {
        guard let accessGroup else { return .retry }
        let query = Self.itemQuery(account: account, accessGroup: accessGroup)
        guard case .rows(let freshRows) = readRows(), Self.sameRows(rows, freshRows) else { return .retry }
        let status: OSStatus
        if exists {
            status = keychain.update(matching: query, attributes: [kSecValueData as String: payload])
        } else {
            var attributes = query
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            attributes[kSecValueData as String] = payload
            status = keychain.add(attributes)
        }
        return status == errSecSuccess ? .published : .retry
    }

    private func acknowledges(_ connection: StoredConnection, record: SyncedBackendRecord, clock: Double) -> Bool {
        record.updatedAt == clock && !record.deleted
            && record.token == connection.token
            && record.label == connection.displayName
            && record.port == connection.server.port
            && record.accountKey == target(for: connection)?.account
            && record.hosts == connection.server.hosts
            && SyncedBackendConnectionMerge.normalizeFingerprint(record.fingerprint)
                == SyncedBackendConnectionMerge.normalizeFingerprint(connection.server.certFingerprint)
            && record.tcAddress == SyncedBackendPayload.tunnelAddress(connection.server.tcAddress)
    }

    private struct Target {
        var host: String
        var account: String
    }

    private struct Entry {
        var account: String
        var object: [String: Any]
        var record: SyncedBackendRecord

        init?(_ row: [String: Any]) {
            guard let account = row[kSecAttrAccount as String] as? String,
                  let data = row[kSecValueData as String] as? Data,
                  let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let text = String(data: data, encoding: .utf8),
                  case .record(let record) = SyncedBackendPayload.parse(text),
                  record.accountKey == account
            else { return nil }
            self.account = account
            self.object = object
            self.record = record
        }
    }

    private func target(for connection: StoredConnection) -> Target? {
        guard connection.principal?.isOwner == true, !connection.token.isEmpty,
              !SyncedBackendConnectionMerge.normalizeFingerprint(connection.server.certFingerprint).isEmpty,
              let host = connection.server.hosts.compactMap(SyncedBackendConnectionMerge.usableHost).first
                ?? SyncedBackendPayload.tunnelAddress(connection.server.tcAddress)
        else { return nil }
        return Target(host: host, account: Self.account(host: host, port: connection.server.port))
    }

    private static func account(host: String, port: Int) -> String {
        "\(SyncedBackendConnectionMerge.normalizeHost(host)):\(port)"
    }

    private func matches(_ entry: Entry, connection: StoredConnection, target: Target) -> Bool {
        let fingerprint = SyncedBackendConnectionMerge.normalizeFingerprint(entry.record.fingerprint)
        return fingerprint == SyncedBackendConnectionMerge.normalizeFingerprint(connection.server.certFingerprint)
            || fingerprint.isEmpty && entry.account == target.account
    }

    private func blocks(_ row: [String: Any], connection: StoredConnection, accounts: [String]) -> Bool {
        let account = row[kSecAttrAccount as String] as? String ?? ""
        let data = row[kSecValueData as String] as? Data
        let object = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let fingerprint = SyncedBackendConnectionMerge.normalizeFingerprint(object?["fingerprint"] as? String)
        let localFingerprint = SyncedBackendConnectionMerge.normalizeFingerprint(connection.server.certFingerprint)
        guard accounts.contains(account) || fingerprint == localFingerprint else { return false }
        guard let entry = Entry(row) else { return true }
        return !fingerprint.isEmpty && fingerprint != localFingerprint
            || entry.record.accountKey != account
    }

    private func payload(_ connection: StoredConnection, host: String, winner: Entry?, clock: Double) -> Data? {
        var object = winner?.object ?? [
            "v": SyncedBackendPayload.version,
            "hostname": NSNull(),
            "detectHosts": true
        ]
        object["label"] = connection.displayName
        object["host"] = host
        object["hosts"] = PersistenceManager.mergeHostLists(
            existing: connection.server.hosts,
            incoming: winner?.record.hosts ?? []
        )
        object["port"] = connection.server.port
        object["fingerprint"] = connection.server.certFingerprint
        object["token"] = connection.token
        object["updatedAt"] = clock
        object["deleted"] = nil
        object["deletedAt"] = nil
        if let route = SyncedBackendPayload.tunnelAddress(connection.server.tcAddress) {
            object["tcAddress"] = route
        } else if object["tcAddress"] == nil {
            object["tcAddress"] = NSNull()
        }
        return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
    }

    static func itemQuery(account: String, accessGroup: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: SyncedBackendRegistry.service,
            kSecAttrAccessGroup as String: accessGroup,
            kSecAttrAccount as String: account,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrSynchronizable as String: true
        ]
    }

    private enum RegistryRows {
        case unknown
        case rows([[String: Any]])
    }

    private func readRows() -> RegistryRows {
        guard let accessGroup else { return .unknown }
        switch keychain.list(matching: SyncedBackendRegistry.listQuery(accessGroup: accessGroup)) {
        case .notFound: return .rows([])
        case .rows(let rows): return .rows(rows)
        case .failure: return .unknown
        }
    }

    private static func sameRows(_ lhs: [[String: Any]], _ rhs: [[String: Any]]) -> Bool {
        func signatures(_ rows: [[String: Any]]) -> [String] {
            rows
                .map { row in
                    let account = row[kSecAttrAccount as String] as? String ?? ""
                    let data = row[kSecValueData as String] as? Data ?? Data()
                    return "\(account)\u{1F}\(data.base64EncodedString())"
                }
                .sorted()
        }
        return signatures(lhs) == signatures(rhs)
    }
}
