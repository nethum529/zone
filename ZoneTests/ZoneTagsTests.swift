import Foundation
import Testing
@testable import Zone

@MainActor
struct ZoneTagsTests {
    private func withTags(_ body: (ZoneTags, UserDefaults) throws -> Void) rethrows {
        let suite = "ZoneTagsTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(ZoneTags(defaults: defaults), defaults)
    }

    @Test func existingMainAndBackupTagsArePreserved() throws {
        try withTags { _, defaults in
            defaults.set("existing", forKey: ZoneLock.Keys.tagID)
            defaults.set("Desk", forKey: "mainTagName")
            defaults.set("backup", forKey: "backupTagID")
            let tags = ZoneTags(defaults: defaults)
            #expect(tags.all == [ZoneTag(id: .nfc("existing"), name: "Desk"), ZoneTag(id: .nfc("backup"))])
            #expect(tags.contains(.nfc("existing")))
            #expect(tags.contains(.nfc("backup")))
            try tags.add(.nfc("new"))
            let reloaded = ZoneTags(defaults: defaults)
            #expect(reloaded.all.map(\.id) == [.nfc("existing"), .nfc("backup"), .nfc("new")])
            #expect(reloaded.tag(.nfc("existing"))?.name == "Desk")
            #expect(defaults.string(forKey: ZoneLock.Keys.tagID) == nil)
        }
    }

    @Test func everySavedTagIsAcceptedAfterReload() throws {
        try withTags { tags, defaults in
            try tags.add(.nfc("one"))
            try tags.add(.nfc("two"))
            try tags.add(.nfc("three"), name: "Keychain")
            let reloaded = ZoneTags(defaults: defaults)
            #expect(reloaded.contains(.nfc("one")))
            #expect(reloaded.contains(.nfc("two")))
            #expect(reloaded.contains(.nfc("three")))
            #expect(reloaded.tag(.nfc("three"))?.name == "Keychain")
            #expect(!reloaded.contains(.nfc("unknown")))
            #expect(!reloaded.contains(.nfc("")))
        }
    }

    @Test func replacementRevokesOnlyTheOldTag() throws {
        try withTags { tags, defaults in
            try tags.add(.nfc("main"))
            try tags.add(.nfc("old"), name: "Desk")
            try tags.replace(.nfc("old"), with: .nfc("new"))
            let reloaded = ZoneTags(defaults: defaults)
            #expect(reloaded.contains(.nfc("main")))
            #expect(reloaded.contains(.nfc("new")))
            #expect(!reloaded.contains(.nfc("old")))
            #expect(reloaded.tag(.nfc("new"))?.name == "Desk")
        }
    }

    @Test func deletePersistsAndKeepsTheLastTag() throws {
        try withTags { tags, defaults in
            try tags.add(.nfc("main"))
            try tags.add(.nfc("backup"))
            try tags.delete(.nfc("main"))
            let reloaded = ZoneTags(defaults: defaults)
            #expect(!reloaded.contains(.nfc("main")))
            #expect(reloaded.contains(.nfc("backup")))
            #expect(throws: ZoneTagError.lastTag) { try reloaded.delete(.nfc("backup")) }
            #expect(reloaded.contains(.nfc("backup")))
        }
    }

    @Test func tagsMustBeDifferent() throws {
        try withTags { tags, _ in
            try tags.add(.nfc("main"))
            #expect(throws: ZoneTagError.alreadyRegistered) { try tags.add(.nfc("main")) }
            try tags.add(.nfc("backup"))
            #expect(throws: ZoneTagError.alreadyRegistered) { try tags.replace(.nfc("main"), with: .nfc("backup")) }
            #expect(throws: ZoneTagError.emptyTag) { try tags.add(.nfc("")) }
            #expect(tags.all.map(\.id) == [.nfc("main"), .nfc("backup")])
        }
    }

    @Test(arguments: [ZoneLock.Keys.zonedSince, ZoneLock.Keys.relockAt])
    func protectedChangesRejectMissingOrUnknownProof(lockKey: String) throws {
        try withTags { tags, defaults in
            try tags.add(.nfc("main"))
            let lockDate = Date.now
            defaults.set(lockDate, forKey: lockKey)
            #expect(throws: ZoneTagError.verificationRequired) { try tags.add(.nfc("backup")) }
            #expect(throws: ZoneTagError.verificationRequired) { try tags.replace(.nfc("main"), with: .nfc("new")) }
            #expect(throws: ZoneTagError.verificationRequired) {
                try tags.add(.nfc("backup"), verifiedBy: .nfc("unknown"))
            }
            try tags.add(.nfc("backup"), verifiedBy: .nfc("main"))
            #expect(throws: ZoneTagError.verificationRequired) { try tags.delete(.nfc("backup")) }
            #expect(throws: ZoneTagError.verificationRequired) {
                try tags.delete(.nfc("backup"), verifiedBy: .nfc("unknown"))
            }
            #expect(tags.all.map(\.id) == [.nfc("main"), .nfc("backup")])
            #expect(defaults.object(forKey: lockKey) as? Date == lockDate)
        }
    }

    @Test(arguments: [ZoneLock.Keys.zonedSince, ZoneLock.Keys.relockAt], [ZoneKey.nfc("main"), .nfc("backup")])
    func anyTagCanApproveEachProtectedChange(lockKey: String, savedID: ZoneKey) throws {
        try withTags { tags, defaults in
            try tags.add(.nfc("main"))
            try tags.add(.nfc("backup"))
            let lockDate = Date.now
            defaults.set(lockDate, forKey: lockKey)
            try tags.add(.nfc("third"), verifiedBy: savedID)
            try tags.replace(.nfc("third"), with: .nfc("new"), verifiedBy: savedID)
            #expect(tags.contains(.nfc("new")))
            #expect(!tags.contains(.nfc("third")))
            try tags.delete(.nfc("new"), verifiedBy: savedID)
            #expect(!tags.contains(.nfc("new")))
            #expect(tags.all.map(\.id) == [.nfc("main"), .nfc("backup")])
            #expect(defaults.object(forKey: lockKey) as? Date == lockDate)
        }
    }

    @Test func lockStartingDuringChangeStillNeedsVerification() throws {
        try withTags { tags, defaults in
            try tags.add(.nfc("main"))
            #expect(!tags.requiresVerification)
            defaults.set(Date.now, forKey: ZoneLock.Keys.zonedSince)
            #expect(throws: ZoneTagError.verificationRequired) { try tags.add(.nfc("backup")) }
            #expect(!tags.contains(.nfc("backup")))
        }
    }

    @Test func replacedTagCannotApproveLaterChanges() throws {
        try withTags { tags, defaults in
            try tags.add(.nfc("main"))
            try tags.add(.nfc("old"))
            defaults.set(Date.now, forKey: ZoneLock.Keys.zonedSince)
            try tags.replace(.nfc("old"), with: .nfc("new"), verifiedBy: .nfc("old"))
            #expect(throws: ZoneTagError.verificationRequired) {
                try tags.delete(.nfc("new"), verifiedBy: .nfc("old"))
            }
            #expect(tags.contains(.nfc("new")))
        }
    }
}
