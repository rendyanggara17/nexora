import Darwin
import Foundation
import Network

/// Utilities for discovering local LAN IPv4 addresses and enforcing
/// LAN-only / loopback-only peer IP policies on incoming connections.
enum LANAddressUtilities {
    /// Returns active, non-loopback IPv4 addresses assigned to this Mac.
    static func activeLANIPv4Addresses() -> [String] {
        var ifaddrPointer: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddrPointer) == 0, let firstAddr = ifaddrPointer else {
            return []
        }
        defer { freeifaddrs(ifaddrPointer) }

        var addresses: [String] = []
        var seen = Set<String>()

        var cursor: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = cursor {
            let interface = current.pointee
            let flags = Int32(interface.ifa_flags)
            let isUpAndRunning = (flags & IFF_UP) != 0 && (flags & IFF_RUNNING) != 0
            let isLoopback = (flags & IFF_LOOPBACK) != 0
            let name = String(cString: interface.ifa_name)

            if isUpAndRunning,
               !isLoopback,
               isEligibleLANInterface(name),
               let addr = interface.ifa_addr,
               addr.pointee.sa_family == UInt8(AF_INET) {
                var ipv4 = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee }
                var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                if inet_ntop(AF_INET, &ipv4.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil {
                    let ip = String(cString: buffer)
                    if !ip.hasPrefix("127."), !ip.hasPrefix("169.254."), seen.insert(ip).inserted {
                        addresses.append(ip)
                    }
                }
            }

            cursor = interface.ifa_next
        }

        return addresses.sorted()
    }

    /// Physical LAN, Wi-Fi, and hotspot interfaces only.
    ///
    /// Tunnels (VPN), Apple peer-to-peer links, and cellular interfaces are
    /// excluded so Nexora never advertises or relies on an address that could
    /// route traffic off the local network or over a metered connection.
    static func isEligibleLANInterface(_ name: String) -> Bool {
        let excludedPrefixes = [
            "utun", "ipsec", "gif", "stf", "awdl", "llw",
            "pdp_ip", "tun", "tap", "lo"
        ]
        return !excludedPrefixes.contains { name.hasPrefix($0) }
    }

    /// Normalizes a remote `NWEndpoint` into a stable IP string for rate limiting
    /// and audit logging (without port or zone identifier).
    static func normalizedIPString(from endpoint: NWEndpoint) -> String {
        guard case .hostPort(let host, _) = endpoint else {
            return "unknown"
        }

        return normalizedIPString(from: host)
    }

    static func normalizedIPString(from host: NWEndpoint.Host) -> String {
        switch host {
        case .ipv4(let address):
            return ipv4String(from: address.rawValue) ?? address.debugDescription
        case .ipv6(let address):
            if let mapped = mappedIPv4Bytes(from: address.rawValue),
               let ipv4 = ipv4String(from: mapped) {
                return ipv4
            }
            return stripZoneID(from: address.debugDescription)
        case .name(let name, _):
            return stripZoneID(from: name)
        @unknown default:
            return "unknown"
        }
    }

    /// Verifies that the remote peer endpoint satisfies the configured LAN bind scope.
    static func isAllowedRemoteEndpoint(_ endpoint: NWEndpoint, scope: LANBindScope) -> Bool {
        guard case .hostPort(let host, _) = endpoint else {
            return false
        }
        return isAllowedRemoteHost(host, scope: scope)
    }

    static func isAllowedRemoteHost(_ host: NWEndpoint.Host, scope: LANBindScope) -> Bool {
        switch host {
        case .ipv4(let address):
            return isAllowedIPv4(address.rawValue, scope: scope)
        case .ipv6(let address):
            return isAllowedIPv6(address.rawValue, scope: scope)
        case .name(let name, _):
            let clean = stripZoneID(from: name)
            var v4 = in_addr()
            if inet_pton(AF_INET, clean, &v4) == 1 {
                let bytes = withUnsafeBytes(of: v4.s_addr) { Data($0) }
                return isAllowedIPv4(bytes, scope: scope)
            }
            var v6 = in6_addr()
            if inet_pton(AF_INET6, clean, &v6) == 1 {
                let bytes = withUnsafeBytes(of: v6) { Data($0) }
                return isAllowedIPv6(bytes, scope: scope)
            }
            return clean.caseInsensitiveCompare("localhost") == .orderedSame
        @unknown default:
            return false
        }
    }

    private static func isAllowedIPv4(_ bytes: Data, scope: LANBindScope) -> Bool {
        guard bytes.count == 4 else { return false }
        let b0 = bytes[bytes.startIndex]
        let b1 = bytes[bytes.index(bytes.startIndex, offsetBy: 1)]

        // 127.0.0.0/8 (loopback)
        if b0 == 127 {
            return true
        }

        guard scope == .lan else {
            return false
        }

        // 10.0.0.0/8
        if b0 == 10 { return true }
        // 172.16.0.0/12
        if b0 == 172, (16...31).contains(b1) { return true }
        // 192.168.0.0/16
        if b0 == 192, b1 == 168 { return true }
        // 169.254.0.0/16 (link-local)
        if b0 == 169, b1 == 254 { return true }

        return false
    }

    private static func isAllowedIPv6(_ bytes: Data, scope: LANBindScope) -> Bool {
        guard bytes.count == 16 else { return false }

        // Handle IPv4-mapped IPv6 addresses (::ffff:a.b.c.d)
        if let mapped = mappedIPv4Bytes(from: bytes) {
            return isAllowedIPv4(mapped, scope: scope)
        }

        // ::1 (loopback)
        let isLoopback = bytes.prefix(15).allSatisfy { $0 == 0 } && bytes.last == 1
        if isLoopback {
            return true
        }

        guard scope == .lan else {
            return false
        }

        let b0 = bytes[bytes.startIndex]
        let b1 = bytes[bytes.index(bytes.startIndex, offsetBy: 1)]

        // fe80::/10 (link-local)
        if b0 == 0xFE, (b1 & 0xC0) == 0x80 {
            return true
        }

        // fc00::/7 (Unique Local Address)
        if (b0 & 0xFE) == 0xFC {
            return true
        }

        return false
    }

    private static func mappedIPv4Bytes(from ipv6: Data) -> Data? {
        guard ipv6.count == 16 else { return nil }
        let prefix = ipv6.prefix(10)
        let ffff = ipv6.dropFirst(10).prefix(2)
        guard prefix.allSatisfy({ $0 == 0 }), Array(ffff) == [0xFF, 0xFF] else {
            return nil
        }
        return Data(ipv6.suffix(4))
    }

    private static func ipv4String(from bytes: Data) -> String? {
        guard bytes.count == 4 else { return nil }
        let values = Array(bytes)
        return "\(values[0]).\(values[1]).\(values[2]).\(values[3])"
    }

    private static func stripZoneID(from host: String) -> String {
        if let percentIndex = host.firstIndex(of: "%") {
            return String(host[..<percentIndex])
        }
        return host
    }
}
