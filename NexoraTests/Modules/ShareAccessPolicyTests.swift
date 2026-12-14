@testable import Nexora
import XCTest

final class ShareAccessPolicyTests: XCTestCase {
    func testEmptyPolicyAllowsEverything() {
        XCTAssertTrue(ShareAccessPolicy.allowAll.allows(.read, at: "Docs"))
        XCTAssertTrue(ShareAccessPolicy.allowAll.allows(.upload, at: "Docs/file.txt"))
        XCTAssertTrue(ShareAccessPolicy.allowAll.allows(.manage, at: ""))
    }

    func testMostSpecificRuleWins() {
        let policy = ShareAccessPolicy(rules: [
            ShareFolderRule(path: "", canRead: true, canUpload: true, canManage: true),
            ShareFolderRule(path: "Docs", canRead: true, canUpload: false, canManage: false),
            ShareFolderRule(path: "Docs/Private", canRead: false, canUpload: false, canManage: false)
        ])

        XCTAssertTrue(policy.allows(.upload, at: "Pictures/a.jpg"))
        XCTAssertTrue(policy.allows(.read, at: "Docs"))
        XCTAssertFalse(policy.allows(.upload, at: "Docs/new.txt"))
        XCTAssertFalse(policy.allows(.read, at: "Docs/Private/secret.txt"))
    }

    func testRuleDoesNotMatchSiblingPrefix() {
        let policy = ShareAccessPolicy(rules: [
            ShareFolderRule(path: "Docs", canRead: false)
        ])

        XCTAssertFalse(policy.allows(.read, at: "Docs"))
        XCTAssertFalse(policy.allows(.read, at: "Docs/a.txt"))
        XCTAssertTrue(policy.allows(.read, at: "Docs2/a.txt"))
    }

    func testNormalizesPathsAndRoundTripsThroughJSON() throws {
        let rule = ShareFolderRule(
            path: " /Docs//Private/ ",
            canRead: true,
            canUpload: false,
            canManage: false
        )
        XCTAssertEqual(rule.path, "Docs/Private")

        let policy = ShareAccessPolicy(rules: [rule])
        let data = try JSONEncoder().encode(policy)
        let decoded = try JSONDecoder().decode(ShareAccessPolicy.self, from: data)

        XCTAssertEqual(decoded, policy)
        XCTAssertFalse(decoded.allows(.upload, at: "Docs/Private/file.txt"))
    }

    func testUpsertAndRemove() {
        var policy = ShareAccessPolicy()
        let rule = ShareFolderRule(path: "Docs", canRead: true, canUpload: true)
        policy.upsert(rule)
        XCTAssertEqual(policy.rules.count, 1)

        var updated = rule
        updated.canUpload = false
        policy.upsert(updated)
        XCTAssertEqual(policy.rules.count, 1)
        XCTAssertFalse(policy.allows(.upload, at: "Docs/file.txt"))

        policy.remove(id: rule.id)
        XCTAssertTrue(policy.rules.isEmpty)
        XCTAssertTrue(policy.allows(.upload, at: "Docs/file.txt"))
    }
}
