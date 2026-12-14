@testable import Nexora
import XCTest

final class DeviceSecretTests: XCTestCase {
    func testPairingCodeCanonicalization() {
        XCTAssertEqual(DeviceSecretHasher.canonicalPairingCode("abcd-efgh"), "ABCDEFGH")
        XCTAssertEqual(DeviceSecretHasher.canonicalPairingCode(" ABCD EFGH "), "ABCDEFGH")
        XCTAssertEqual(DeviceSecretHasher.canonicalPairingCode("ab-cd-ef-gh"), "ABCDEFGH")
        XCTAssertEqual(DeviceSecretHasher.canonicalPairingCode("ab0i1l"), "AB")
    }

    func testHashIsStableSHA256Hex() {
        let first = DeviceSecretHasher.hash("nxr_token")
        let second = DeviceSecretHasher.hash("nxr_token")

        XCTAssertEqual(first, second)
        XCTAssertEqual(first.count, 64)
        XCTAssertTrue(first.allSatisfy { $0.isHexDigit })
        XCTAssertNotEqual(first, DeviceSecretHasher.hash("nxr_other"))
    }

    func testSystemGeneratorProducesUsableSecrets() {
        let generator = SystemDeviceSecretGenerator()

        let code = generator.makePairingCode()
        XCTAssertEqual(code.count, 9)
        XCTAssertEqual(code.filter { $0 == "-" }.count, 1)
        XCTAssertEqual(DeviceSecretHasher.canonicalPairingCode(code).count, 8)

        let token = generator.makeCredentialToken()
        XCTAssertTrue(token.hasPrefix("nxr_"))
        XCTAssertGreaterThan(token.count, 40)
        XCTAssertFalse(token.contains("="))
        XCTAssertFalse(token.contains("+"))
        XCTAssertFalse(token.contains("/"))

        XCTAssertNotEqual(token, generator.makeCredentialToken())
    }
}
