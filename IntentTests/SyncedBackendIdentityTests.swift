@testable import Intent
import Testing

// MARK: - Identity keys + access group

struct SyncedBackendIdentityTests {
    @Test func sharedAccessGroupRequiresPrefix() {
        #expect(SyncedBackendRegistry.sharedAccessGroup(appIdentifierPrefix: nil) == nil)
        #expect(SyncedBackendRegistry.sharedAccessGroup(appIdentifierPrefix: "") == nil)
        #expect(SyncedBackendRegistry.sharedAccessGroup(appIdentifierPrefix: "  ") == nil)
    }

    @Test func sharedAccessGroupJoinsPrefixAndSuffix() {
        #expect(
            SyncedBackendRegistry.sharedAccessGroup(appIdentifierPrefix: "TEAM123.")
                == "TEAM123.dev.intentapp.backends"
        )
        #expect(
            SyncedBackendRegistry.sharedAccessGroup(appIdentifierPrefix: "TEAM123")
                == "TEAM123.dev.intentapp.backends"
        )
    }
}
