@testable import Nexora
import XCTest

final class IoTNodeAuthenticatorTests: XCTestCase {
    func testAuthenticatesAgainstCachedTokenHash() {
        let authenticator = IoTNodeAuthenticator()
        authenticator.replace([
            IoTNodeCredential(
                node: node(clientID: "esp32-kamar", name: "Kamar"),
                tokenHash: DeviceSecretHasher.hash("nxr_secret")
            )
        ])

        let identity = authenticator.authenticate(username: "ESP32-KAMAR", password: "nxr_secret")
        XCTAssertEqual(identity?.nodeID, "esp32-kamar")
        XCTAssertEqual(identity?.displayName, "Kamar")
        XCTAssertNil(authenticator.authenticate(username: "esp32-kamar", password: "wrong"))
        XCTAssertNil(authenticator.authenticate(username: "esp32-dapur", password: "nxr_secret"))
    }

    func testReplaceRevokesRemovedNodesImmediately() {
        let authenticator = IoTNodeAuthenticator()
        authenticator.replace([
            IoTNodeCredential(
                node: node(clientID: "esp32-kamar", name: "Kamar"),
                tokenHash: DeviceSecretHasher.hash("nxr_secret")
            )
        ])
        XCTAssertNotNil(authenticator.authenticate(username: "esp32-kamar", password: "nxr_secret"))

        authenticator.replace([])

        XCTAssertNil(authenticator.authenticate(username: "esp32-kamar", password: "nxr_secret"))
        XCTAssertEqual(authenticator.activeNodeCount, 0)
    }

    private func node(clientID: String, name: String) -> IoTNode {
        IoTNode(
            id: UUID(),
            clientID: clientID,
            name: name,
            createdAt: Date(),
            lastSeenAt: nil,
            revokedAt: nil
        )
    }
}
