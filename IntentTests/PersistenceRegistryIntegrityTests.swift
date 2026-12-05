import Foundation
@testable import Intent
import Testing

@Suite("Undecodable connection registry", .serialized)
struct PersistenceRegistryIntegrityTests {
    private let manager = PersistenceManager.shared
    private let undecodableBlob = Data("{\"v\": 99, \"schema\": \"future\"}".utf8)

    init() { _ = TestKeychainStorage.installed }

    private func reset() {
        manager.deleteFromKeychain(account: manager.keychainAccountConnections)
        manager.deleteFromKeychain(account: manager.keychainAccountServer)
        manager.deleteFromKeychain(account: manager.keychainAccountToken)
        manager.defaults.removeObject(forKey: manager.activeConnectionIdKey)
    }

    private func server(host: String = "10.0.0.1") -> PairedServer {
        PairedServer(hosts: [host], port: 4242, name: "daemon", pairedAt: Date())
    }

    private func seed() {
        #expect(
            manager.saveDataToKeychain(
                data: undecodableBlob,
                account: manager.keychainAccountConnections
            )
        )
    }

    private func storedBlob() -> Data? {
        manager.loadDataFromKeychain(account: manager.keychainAccountConnections)
    }

    @Test func undecodableBlobReadsAsEmptyButIsFlagged() {
        reset(); defer { reset() }; seed()
        #expect(manager.isConnectionRegistryUndecodable())
        #expect(manager.loadConnections().isEmpty)
        #expect(manager.activeConnection() == nil)
        #expect(storedBlob() == undecodableBlob)
    }

    @Test func writesResumeOnceBlobIsDecodableAgain() {
        reset(); defer { reset() }; seed()
        #expect(
            !manager.upsertConnectionWithOutcome(
                StoredConnection(server: server(), token: "tok")
            ).persisted
        )
        manager.deleteFromKeychain(account: manager.keychainAccountConnections)
        #expect(!manager.isConnectionRegistryUndecodable())
        let outcome = manager.upsertConnectionWithOutcome(
            StoredConnection(server: server(), token: "tok")
        )
        #expect(outcome.persisted)
        #expect(!outcome.registryUndecodable)
        #expect(manager.loadConnections().count == 1)
    }
}
