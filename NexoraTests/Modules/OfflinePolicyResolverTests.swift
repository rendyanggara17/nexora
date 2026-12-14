@testable import Nexora
import XCTest

final class OfflinePolicyResolverTests: XCTestCase {
    func testRecommendedPolicies() {
        XCTAssertEqual(OfflinePolicyResolver.policy(for: "Shared/Documents/report.pdf"), .alwaysOffline)
        XCTAssertEqual(OfflinePolicyResolver.policy(for: "Shared/Images/photo.jpg"), .onDemand)
        XCTAssertEqual(OfflinePolicyResolver.policy(for: "Shared/Projects/app"), .onDemand)
        XCTAssertEqual(OfflinePolicyResolver.policy(for: "Shared/Downloads/installer.dmg"), .onDemand)
        XCTAssertEqual(OfflinePolicyResolver.policy(for: "Shared/Videos/clip.mov"), .cloudFirst)
        XCTAssertEqual(OfflinePolicyResolver.policy(for: "Personal/Work/notes.md"), .alwaysOffline)
        XCTAssertEqual(OfflinePolicyResolver.policy(for: "Personal/Finance/budget.numbers"), .alwaysOffline)
        XCTAssertEqual(OfflinePolicyResolver.policy(for: "Personal/Archive/old.zip"), .cloudFirst)
        XCTAssertEqual(OfflinePolicyResolver.policy(for: "Devices/iPhone/photo.jpg"), .onDemand)
        XCTAssertEqual(OfflinePolicyResolver.policy(for: "Loose/file.txt"), .onDemand)
    }

    func testPEBNamespaceIsIgnored() {
        XCTAssertEqual(OfflinePolicyResolver.policy(for: "PEB/Shared/Documents/a.txt"), .alwaysOffline)
        XCTAssertEqual(OfflinePolicyResolver.policy(for: "PEB/Shared/Videos/a.mov"), .cloudFirst)
        XCTAssertEqual(OfflinePolicyResolver.policy(for: "peb/Personal/Finance/a.xlsx"), .alwaysOffline)
    }

    func testSectionsResolveFromRelativePath() {
        XCTAssertEqual(FileSection.resolve(relativePath: "Shared/Documents/a.txt"), .shared)
        XCTAssertEqual(FileSection.resolve(relativePath: "PEB/Personal/Work/a.txt"), .personal)
        XCTAssertEqual(FileSection.resolve(relativePath: "PEB/Devices/iPhone/a.jpg"), .devices)
        XCTAssertEqual(FileSection.resolve(relativePath: "PEB/PEB-System/Index/a.json"), .other)
        XCTAssertEqual(FileSection.resolve(relativePath: "Loose/a.txt"), .other)
    }
}
