import Foundation
import Security
import Testing

@testable import Intent

final class FakeSyncedKeychain: SyncedKeychainListing, @unchecked Sendable {
    var outcome: SyncedKeychainListOutcome
    private(set) var capturedQueries: [[String: Any]] = []

    init(outcome: SyncedKeychainListOutcome = .notFound) {
        self.outcome = outcome
    }

    func list(matching query: [String: Any]) -> SyncedKeychainListOutcome {
        capturedQueries.append(query)
        return outcome
    }
}

private func row(account: String, payload: String) -> [String: Any] {
    [
        kSecAttrAccount as String: account,
        kSecValueData as String: Data(payload.utf8)
    ]
}

private let kLivePayload = """
    {"v": 1, "label": "Mac Studio", "host": "192.168.1.20", \
    "hosts": ["192.168.1.20", "10.0.0.5"], "port": 8843, \
    "fingerprint": "ab:cd:ef", "hostname": "mac-studio.local", \
    "detectHosts": false, "token": "secret-token", "updatedAt": 1700000000000, \
    "someFutureField": {"nested": true}}
    """

// MARK: - Payload parsing

struct SyncedBackendPayloadTests {
    @Test(arguments: [
        "not json at all",
        "[1, 2, 3]",
        "null",
        #"{"label": "no version", "host": "h", "port": 1, "fingerprint": "f", "updatedAt": 5}"#,
        #"{"v": "1", "label": "L", "host": "h", "port": 1, "fingerprint": "f", "updatedAt": 5}"#,
        #"{"v": true, "label": "L", "host": "h", "port": 1, "fingerprint": "f", "updatedAt": 5}"#,
        #"{"v": 1, "host": "h", "port": 1, "fingerprint": "f", "updatedAt": 5}"#,
        #"{"v": 1, "label": "L", "host": "", "port": 1, "fingerprint": "f", "updatedAt": 5}"#,
        #"{"v": 1, "label": "L", "host": "   ", "port": 1, "fingerprint": "f", "updatedAt": 5}"#,
        #"{"v": 1, "label": "L", "host": "h", "port": "1", "fingerprint": "f", "updatedAt": 5}"#,
        #"{"v": 1, "label": "L", "host": "h", "port": true, "fingerprint": "f", "updatedAt": 5}"#,
        #"{"v": 1, "label": "L", "host": "h", "port": 1, "updatedAt": 5}"#,
        #"{"v": 1, "label": "L", "host": "h", "port": 1, "fingerprint": "f"}"#,
        #"{"v": 1, "label": "L", "host": "h", "port": 1, "fingerprint": "f", "updatedAt": "5"}"#
    ])
    func malformedPayloadIsInvalid(payload: String) {
        #expect(SyncedBackendPayload.parse(payload) == .invalid)
    }
}

// MARK: - Registry list

struct SyncedBackendRegistryTests {
    private func registry(_ keychain: FakeSyncedKeychain, group: String? = "T.dev.intentapp.backends")
        -> SyncedBackendRegistry {
        SyncedBackendRegistry(keychain: keychain, accessGroup: group)
    }

    private let now = Date(timeIntervalSince1970: 1)

    @Test func listQueryIsGroupScopedAndSynchronizableAny() {
        let query = SyncedBackendRegistry.listQuery(accessGroup: "T.dev.intentapp.backends")
        #expect(query[kSecClass as String] as? String == kSecClassGenericPassword as String)
        #expect(query[kSecAttrService as String] as? String == "com.cloudlands.intent.backends")
        #expect(query[kSecAttrAccessGroup as String] as? String == "T.dev.intentapp.backends")
        #expect(query[kSecUseDataProtectionKeychain as String] as? Bool == true)
        #expect(
            query[kSecAttrSynchronizable as String] as? String
                == kSecAttrSynchronizableAny as String
        )
        #expect(query[kSecMatchLimit as String] as? String == kSecMatchLimitAll as String)
        #expect(query[kSecReturnAttributes as String] as? Bool == true)
        #expect(query[kSecReturnData as String] as? Bool == true)
    }

    @Test func listSendsTheGroupScopedQuery() {
        let keychain = FakeSyncedKeychain()
        _ = registry(keychain).listLiveBackends()
        #expect(keychain.capturedQueries.count == 1)
        let query = keychain.capturedQueries.first ?? [:]
        #expect(query[kSecAttrAccessGroup as String] as? String == "T.dev.intentapp.backends")
        #expect(query[kSecAttrService as String] as? String == "com.cloudlands.intent.backends")
    }

    @Test func unresolvedAccessGroupIsUnavailableWithoutQuerying() {
        let keychain = FakeSyncedKeychain()
        let result = registry(keychain, group: nil).listLiveBackends()
        #expect(result == .unavailable(.accessGroupUnresolved))
        #expect(keychain.capturedQueries.isEmpty)
    }

    @Test(arguments: [errSecMissingEntitlement, errSecNotAvailable, errSecInteractionNotAllowed])
    func secItemFailureIsUnavailableNotEmpty(status: OSStatus) {
        let keychain = FakeSyncedKeychain(outcome: .failure(status))
        #expect(registry(keychain).listLiveBackends() == .unavailable(.keychainError(status)))
    }

    @Test func notFoundAndZeroRowsAreEmptyNotUnavailable() {
        #expect(
            registry(FakeSyncedKeychain(outcome: .notFound)).listLiveBackends()
                == .available([])
        )
        #expect(
            registry(FakeSyncedKeychain(outcome: .rows([]))).listLiveBackends()
                == .available([])
        )
    }

    @Test func filtersTombstonesNewerVersionAndMalformedRows() {
        let keychain = FakeSyncedKeychain(outcome: .rows([
            row(account: "192.168.1.20:8843", payload: kLivePayload),
            row(
                account: "10.0.0.9:9000",
                payload: #"{"v": 1, "label": "Gone", "host": "10.0.0.9", "port": 9000, "#
                    + #""fingerprint": "dd", "updatedAt": 2, "deleted": true}"#
            ),
            row(account: "10.0.0.8:9000", payload: #"{"v": 9, "future": true}"#),
            row(account: "10.0.0.7:9000", payload: "not json"),
            [kSecAttrAccount as String: "row-without-data"]
        ]))
        guard case .available(let records) = registry(keychain).listLiveBackends(now: now) else {
            Issue.record("expected .available")
            return
        }
        #expect(records.count == 1)
        #expect(records.first?.label == "Mac Studio")
    }

    @Test func collapsesSameFingerprintToNewestRecord() {
        let old = #"{"v": 1, "label": "Old Addr", "host": "10.0.0.1", "port": 1, "#
            + #""fingerprint": "aa:bb", "updatedAt": 100}"#
        let new = #"{"v": 1, "label": "New Addr", "host": "10.0.0.2", "port": 2, "#
            + #""fingerprint": " aa:bb ", "updatedAt": 200}"#
        let keychain = FakeSyncedKeychain(outcome: .rows([
            row(account: "10.0.0.1:1", payload: old),
            row(account: "10.0.0.2:2", payload: new)
        ]))
        guard case .available(let records) = registry(keychain).listLiveBackends() else {
            Issue.record("expected .available")
            return
        }
        #expect(records.count == 1)
        #expect(records.first?.label == "New Addr")
    }

    @Test func newestTombstoneSuppressesOlderLiveRecordForSameFingerprint() {
        let live = #"{"v": 1, "label": "Live", "host": "10.0.0.1", "port": 1, "#
            + #""fingerprint": "aa", "updatedAt": 100}"#
        let tombstone = #"{"v": 1, "label": "Dead", "host": "10.0.0.2", "port": 2, "#
            + #""fingerprint": "aa", "updatedAt": 200, "deleted": true}"#
        let keychain = FakeSyncedKeychain(outcome: .rows([
            row(account: "10.0.0.1:1", payload: live),
            row(account: "10.0.0.2:2", payload: tombstone)
        ]))
        #expect(registry(keychain).listLiveBackends(now: now) == .available([]))
    }

    @Test func newerLiveRecordSurvivesOlderTombstoneForSameFingerprint() {
        let tombstone = #"{"v": 1, "label": "Dead", "host": "10.0.0.1", "port": 1, "#
            + #""fingerprint": "aa", "updatedAt": 100, "deleted": true}"#
        let live = #"{"v": 1, "label": "Back", "host": "10.0.0.2", "port": 2, "#
            + #""fingerprint": "aa", "updatedAt": 200}"#
        let keychain = FakeSyncedKeychain(outcome: .rows([
            row(account: "10.0.0.1:1", payload: tombstone),
            row(account: "10.0.0.2:2", payload: live)
        ]))
        guard case .available(let records) = registry(keychain).listLiveBackends(now: now) else {
            Issue.record("expected .available")
            return
        }
        #expect(records.count == 1)
        #expect(records.first?.label == "Back")
    }

    @Test func equalClockTombstoneWinsRegardlessOfRowOrder() {
        let live = #"{"v": 1, "label": "Live", "host": "10.0.0.1", "port": 1, "#
            + #""fingerprint": "aa", "updatedAt": 100}"#
        let tombstone = #"{"v": 1, "label": "Dead", "host": "10.0.0.2", "port": 2, "#
            + #""fingerprint": "aa", "updatedAt": 100, "deleted": true}"#
        let liveFirst = FakeSyncedKeychain(outcome: .rows([
            row(account: "10.0.0.1:1", payload: live),
            row(account: "10.0.0.2:2", payload: tombstone)
        ]))
        let tombstoneFirst = FakeSyncedKeychain(outcome: .rows([
            row(account: "10.0.0.2:2", payload: tombstone),
            row(account: "10.0.0.1:1", payload: live)
        ]))
        #expect(registry(liveFirst).listLiveBackends(now: now) == .available([]))
        #expect(registry(tombstoneFirst).listLiveBackends(now: now) == .available([]))
    }

    @Test func equalClockLiveTieBreaksByAccountKeyRegardlessOfRowOrder() {
        let smaller = #"{"v": 1, "label": "Smaller", "host": "10.0.0.1", "port": 1, "#
            + #""fingerprint": "aa", "updatedAt": 100}"#
        let larger = #"{"v": 1, "label": "Larger", "host": "10.0.0.2", "port": 2, "#
            + #""fingerprint": "aa", "updatedAt": 100}"#
        for rows in [
            [row(account: "10.0.0.1:1", payload: smaller), row(account: "10.0.0.2:2", payload: larger)],
            [row(account: "10.0.0.2:2", payload: larger), row(account: "10.0.0.1:1", payload: smaller)]
        ] {
            let keychain = FakeSyncedKeychain(outcome: .rows(rows))
            guard case .available(let records) = registry(keychain).listLiveBackends() else {
                Issue.record("expected .available")
                return
            }
            #expect(records.map(\.label) == ["Larger"])
        }
    }

    @Test func accountTieBreakNormalizesHostCaseAndWhitespace() {
        let smaller = #"{"v": 1, "label": "Smaller", "host": " MAC-A.local ", "port": 1, "#
            + #""fingerprint": "aa", "updatedAt": 100}"#
        let larger = #"{"v": 1, "label": "Larger", "host": "mac-b.local", "port": 1, "#
            + #""fingerprint": "aa", "updatedAt": 100}"#
        let keychain = FakeSyncedKeychain(outcome: .rows([
            row(account: "mac-b.local:1", payload: larger),
            row(account: "mac-a.local:1", payload: smaller)
        ]))
        guard case .available(let records) = registry(keychain).listLiveBackends() else {
            Issue.record("expected .available")
            return
        }
        #expect(records.map(\.label) == ["Larger"])
    }

    @Test func blankFingerprintsKeyByHostPort() {
        let firstPayload = #"{"v": 1, "label": "A", "host": "10.0.0.1", "port": 1, "#
            + #""fingerprint": "", "updatedAt": 100}"#
        let secondPayload = #"{"v": 1, "label": "B", "host": "10.0.0.2", "port": 2, "#
            + #""fingerprint": "", "updatedAt": 100}"#
        let keychain = FakeSyncedKeychain(outcome: .rows([
            row(account: "10.0.0.1:1", payload: firstPayload),
            row(account: "10.0.0.2:2", payload: secondPayload)
        ]))
        guard case .available(let records) = registry(keychain).listLiveBackends() else {
            Issue.record("expected .available")
            return
        }
        #expect(records.map(\.label) == ["A", "B"])
    }

    @Test func listBackendsIncludesWinningTombstones() {
        let live = #"{"v": 1, "label": "Live", "host": "10.0.0.1", "port": 1, "#
            + #""fingerprint": "aa", "updatedAt": 100}"#
        let tombstone = #"{"v": 1, "label": "Dead", "host": "10.0.0.2", "port": 2, "#
            + #""fingerprint": "bb", "updatedAt": 200, "deleted": true}"#
        let keychain = FakeSyncedKeychain(outcome: .rows([
            row(account: "10.0.0.1:1", payload: live),
            row(account: "10.0.0.2:2", payload: tombstone)
        ]))
        guard case .available(let records) = registry(keychain).listBackends(now: now) else {
            Issue.record("expected .available")
            return
        }
        #expect(records.map(\.label) == ["Live", "Dead"])
        #expect(records.map(\.deleted) == [false, true])
    }

    @Test func listBackendsCollapsesToWinningTombstonePerKey() {
        let live = #"{"v": 1, "label": "Live", "host": "10.0.0.1", "port": 1, "#
            + #""fingerprint": "aa", "updatedAt": 100}"#
        let tombstone = #"{"v": 1, "label": "Dead", "host": "10.0.0.2", "port": 2, "#
            + #""fingerprint": "aa", "updatedAt": 200, "deleted": true}"#
        let keychain = FakeSyncedKeychain(outcome: .rows([
            row(account: "10.0.0.1:1", payload: live),
            row(account: "10.0.0.2:2", payload: tombstone)
        ]))
        guard case .available(let records) = registry(keychain).listBackends(now: now) else {
            Issue.record("expected .available")
            return
        }
        #expect(records.map(\.label) == ["Dead"])
    }

    // MARK: - Tombstone TTL

    @Test func expiredTombstoneIsSkippedAndStopsHidingOlderLiveRecords() {
        let ttl = SyncedBackendRecord.tombstoneTTLMs
        let live = #"{"v": 1, "label": "Live", "host": "10.0.0.1", "port": 1, "#
            + #""fingerprint": "aa", "updatedAt": 100}"#
        let tombstone = #"{"v": 1, "label": "Dead", "host": "10.0.0.2", "port": 2, "#
            + #""fingerprint": "aa", "updatedAt": 200, "deleted": true}"#
        let keychain = FakeSyncedKeychain(outcome: .rows([
            row(account: "10.0.0.1:1", payload: live),
            row(account: "10.0.0.2:2", payload: tombstone)
        ]))

        let beforeExpiry = Date(timeIntervalSince1970: (200 + ttl - 1000) / 1000)
        guard case .available(let before) = registry(keychain).listBackends(now: beforeExpiry)
        else {
            Issue.record("expected .available")
            return
        }
        #expect(before.map(\.label) == ["Dead"])

        let pastExpiry = Date(timeIntervalSince1970: (200 + ttl + 1000) / 1000)
        guard case .available(let after) = registry(keychain).listBackends(now: pastExpiry) else {
            Issue.record("expected .available")
            return
        }
        #expect(after.map(\.label) == ["Live"])
    }

    @Test func listBackendsUnavailableMirrorsLiveList() {
        #expect(
            registry(FakeSyncedKeychain(), group: nil).listBackends()
                == .unavailable(.accessGroupUnresolved)
        )
        let failing = FakeSyncedKeychain(outcome: .failure(errSecNotAvailable))
        #expect(
            registry(failing).listBackends()
                == .unavailable(.keychainError(errSecNotAvailable))
        )
    }
}
