@testable import Nexora
import Network
import XCTest

final class LANAddressUtilitiesTests: XCTestCase {
    func testAllowsPrivateLANAndLoopbackAndRejectsPublicIPs() {
        XCTAssertTrue(LANAddressUtilities.isAllowedRemoteHost(.ipv4(IPv4Address("127.0.0.1")!), scope: .lan))
        XCTAssertTrue(LANAddressUtilities.isAllowedRemoteHost(.ipv4(IPv4Address("192.168.1.50")!), scope: .lan))
        XCTAssertTrue(LANAddressUtilities.isAllowedRemoteHost(.ipv4(IPv4Address("10.0.0.15")!), scope: .lan))
        XCTAssertTrue(LANAddressUtilities.isAllowedRemoteHost(.ipv4(IPv4Address("172.16.5.4")!), scope: .lan))
        XCTAssertTrue(LANAddressUtilities.isAllowedRemoteHost(.ipv6(IPv6Address("::1")!), scope: .lan))
        XCTAssertTrue(LANAddressUtilities.isAllowedRemoteHost(.ipv6(IPv6Address("::ffff:192.168.1.50")!), scope: .lan))
        XCTAssertTrue(LANAddressUtilities.isAllowedRemoteHost(.ipv6(IPv6Address("fe80::1")!), scope: .lan))

        XCTAssertFalse(LANAddressUtilities.isAllowedRemoteHost(.ipv4(IPv4Address("8.8.8.8")!), scope: .lan))
        XCTAssertFalse(LANAddressUtilities.isAllowedRemoteHost(.ipv4(IPv4Address("172.32.0.1")!), scope: .lan))
        XCTAssertFalse(LANAddressUtilities.isAllowedRemoteHost(.ipv6(IPv6Address("2001:4860:4860::8888")!), scope: .lan))
        XCTAssertFalse(LANAddressUtilities.isAllowedRemoteHost(.ipv6(IPv6Address("::ffff:8.8.8.8")!), scope: .lan))
    }

    func testOnlyPhysicalLANInterfacesAreAdvertised() {
        XCTAssertTrue(LANAddressUtilities.isEligibleLANInterface("en0"))
        XCTAssertTrue(LANAddressUtilities.isEligibleLANInterface("en1"))
        XCTAssertTrue(LANAddressUtilities.isEligibleLANInterface("ap1"))
        XCTAssertTrue(LANAddressUtilities.isEligibleLANInterface("bridge0"))

        XCTAssertFalse(LANAddressUtilities.isEligibleLANInterface("utun0"))
        XCTAssertFalse(LANAddressUtilities.isEligibleLANInterface("ipsec0"))
        XCTAssertFalse(LANAddressUtilities.isEligibleLANInterface("awdl0"))
        XCTAssertFalse(LANAddressUtilities.isEligibleLANInterface("pdp_ip0"))
        XCTAssertFalse(LANAddressUtilities.isEligibleLANInterface("tun0"))
        XCTAssertFalse(LANAddressUtilities.isEligibleLANInterface("lo0"))
    }

    func testLoopbackScopeRejectsPrivateLANPeers() {
        XCTAssertTrue(LANAddressUtilities.isAllowedRemoteHost(.ipv4(IPv4Address("127.0.0.1")!), scope: .loopbackOnly))
        XCTAssertTrue(LANAddressUtilities.isAllowedRemoteHost(.ipv6(IPv6Address("::1")!), scope: .loopbackOnly))
        XCTAssertTrue(LANAddressUtilities.isAllowedRemoteHost(.ipv6(IPv6Address("::ffff:127.0.0.1")!), scope: .loopbackOnly))

        XCTAssertFalse(LANAddressUtilities.isAllowedRemoteHost(.ipv4(IPv4Address("192.168.1.50")!), scope: .loopbackOnly))
        XCTAssertFalse(LANAddressUtilities.isAllowedRemoteHost(.ipv6(IPv6Address("fe80::1")!), scope: .loopbackOnly))
    }
}
