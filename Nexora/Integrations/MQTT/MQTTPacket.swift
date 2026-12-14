import Foundation

enum MQTTProtocolError: LocalizedError, Equatable {
    case incompletePacket
    case malformed(String)
    case unsupportedProtocolLevel(UInt8)
    case unsupportedPacketType(UInt8)
    case packetTooLarge(Int)
    case invalidTopic(String)
    case invalidTopicFilter(String)
    case qosNotSupported(UInt8)

    var errorDescription: String? {
        switch self {
        case .incompletePacket:
            return "The MQTT packet is incomplete."
        case .malformed(let reason):
            return "Malformed MQTT packet: \(reason)"
        case .unsupportedProtocolLevel(let level):
            return "Unsupported MQTT protocol level \(level)."
        case .unsupportedPacketType(let type):
            return "Unsupported MQTT packet type \(type)."
        case .packetTooLarge(let size):
            return "MQTT packet of \(size) bytes exceeds the limit."
        case .invalidTopic(let topic):
            return "Invalid MQTT topic '\(topic)'."
        case .invalidTopicFilter(let filter):
            return "Invalid MQTT topic filter '\(filter)'."
        case .qosNotSupported(let qos):
            return "MQTT QoS \(qos) is not supported."
        }
    }
}

struct MQTTWill: Equatable, Sendable {
    let topic: String
    let payload: Data
    let qos: UInt8
    let retain: Bool
}

struct MQTTConnect: Equatable, Sendable {
    let clientID: String
    let cleanSession: Bool
    let keepAlive: UInt16
    let username: String?
    let password: Data?
    let will: MQTTWill?
}

struct MQTTConnack: Equatable, Sendable {
    let sessionPresent: Bool
    let returnCode: UInt8

    static let accepted = MQTTConnack(sessionPresent: false, returnCode: 0)
    static let badCredentials = MQTTConnack(sessionPresent: false, returnCode: 4)
    static let notAuthorized = MQTTConnack(sessionPresent: false, returnCode: 5)
}

struct MQTTPublish: Equatable, Sendable {
    let topic: String
    let payload: Data
    let qos: UInt8
    let retain: Bool
    let dup: Bool
    let packetID: UInt16?
}

struct MQTTSubscription: Equatable, Sendable {
    let filter: String
    let qos: UInt8
}

struct MQTTSubscribe: Equatable, Sendable {
    let packetID: UInt16
    let subscriptions: [MQTTSubscription]
}

struct MQTTSuback: Equatable, Sendable {
    let packetID: UInt16
    let returnCodes: [UInt8]
}

struct MQTTUnsubscribe: Equatable, Sendable {
    let packetID: UInt16
    let filters: [String]
}

enum MQTTPacket: Equatable, Sendable {
    case connect(MQTTConnect)
    case connack(MQTTConnack)
    case publish(MQTTPublish)
    case puback(UInt16)
    case subscribe(MQTTSubscribe)
    case suback(MQTTSuback)
    case unsubscribe(MQTTUnsubscribe)
    case unsuback(UInt16)
    case pingreq
    case pingresp
    case disconnect
}

/// MQTT 3.1.1 wire codec.
///
/// The broker only needs a deliberately small subset: QoS 0/1, retained
/// messages, a last will, keep-alive, clean sessions, and `+` / `#` wildcards.
/// Packets are capped so a single node cannot force a large allocation.
enum MQTTCodec {
    static let maximumPacketSize = 8 * 1024

    // MARK: - Framing

    /// Returns the total byte length of the first complete packet, or `nil`
    /// while more bytes are still needed.
    static func frameLength(in buffer: Data) throws -> Int? {
        let bytes = [UInt8](buffer)
        guard !bytes.isEmpty else { return nil }

        guard let remaining = try readRemainingLength(bytes, from: 1) else {
            return nil
        }

        if remaining.value > maximumPacketSize {
            throw MQTTProtocolError.packetTooLarge(remaining.value)
        }

        let total = 1 + remaining.bytesRead + remaining.value
        guard bytes.count >= total else { return nil }
        return total
    }

    // MARK: - Decode

    static func decode(_ data: Data) throws -> MQTTPacket {
        let bytes = [UInt8](data)
        guard bytes.count >= 2 else { throw MQTTProtocolError.incompletePacket }

        guard let remaining = try readRemainingLength(bytes, from: 1) else {
            throw MQTTProtocolError.incompletePacket
        }

        if remaining.value > maximumPacketSize {
            throw MQTTProtocolError.packetTooLarge(remaining.value)
        }

        let headerLength = 1 + remaining.bytesRead
        guard bytes.count == headerLength + remaining.value else {
            throw MQTTProtocolError.malformed("Packet length does not match the remaining length.")
        }

        let type = bytes[0] >> 4
        let flags = bytes[0] & 0x0F
        var reader = Reader(bytes: bytes, index: headerLength)

        switch type {
        case 1:
            return .connect(try decodeConnect(&reader))
        case 2:
            let sessionPresent = try reader.uint8() & 0x01 != 0
            let returnCode = try reader.uint8()
            try requireEmpty(&reader, packet: "CONNACK")
            return .connack(
                MQTTConnack(sessionPresent: sessionPresent, returnCode: returnCode)
            )
        case 3:
            return .publish(try decodePublish(&reader, flags: flags))
        case 4:
            let packetID = try reader.uint16()
            try requireEmpty(&reader, packet: "PUBACK")
            return .puback(packetID)
        case 8:
            return .subscribe(try decodeSubscribe(&reader, flags: flags))
        case 9:
            let packetID = try reader.uint16()
            var returnCodes: [UInt8] = []
            while reader.remaining > 0 {
                returnCodes.append(try reader.uint8())
            }
            return .suback(MQTTSuback(packetID: packetID, returnCodes: returnCodes))
        case 10:
            return .unsubscribe(try decodeUnsubscribe(&reader, flags: flags))
        case 11:
            let packetID = try reader.uint16()
            try requireEmpty(&reader, packet: "UNSUBACK")
            return .unsuback(packetID)
        case 12:
            try requireEmpty(&reader, packet: "PINGREQ")
            return .pingreq
        case 13:
            try requireEmpty(&reader, packet: "PINGRESP")
            return .pingresp
        case 14:
            try requireEmpty(&reader, packet: "DISCONNECT")
            return .disconnect
        case 5, 6, 7:
            throw MQTTProtocolError.qosNotSupported(2)
        default:
            throw MQTTProtocolError.unsupportedPacketType(type)
        }
    }

    // MARK: - Encode

    static func encode(_ packet: MQTTPacket) -> Data {
        switch packet {
        case .connect(let connect):
            return encodeConnect(connect)
        case .connack(let connack):
            return assemble(type: 2, flags: 0, body: [
                connack.sessionPresent ? 1 : 0,
                connack.returnCode
            ])
        case .publish(let publish):
            return encodePublish(publish)
        case .puback(let packetID):
            return assemble(type: 4, flags: 0, body: uint16Bytes(packetID))
        case .subscribe(let subscribe):
            var writer = Writer()
            writer.uint16(subscribe.packetID)
            for subscription in subscribe.subscriptions {
                writer.string(subscription.filter)
                writer.uint8(subscription.qos)
            }
            return assemble(type: 8, flags: 0x02, body: writer.bytes)
        case .suback(let suback):
            var writer = Writer()
            writer.uint16(suback.packetID)
            for code in suback.returnCodes {
                writer.uint8(code)
            }
            return assemble(type: 9, flags: 0, body: writer.bytes)
        case .unsubscribe(let unsubscribe):
            var writer = Writer()
            writer.uint16(unsubscribe.packetID)
            for filter in unsubscribe.filters {
                writer.string(filter)
            }
            return assemble(type: 10, flags: 0x02, body: writer.bytes)
        case .unsuback(let packetID):
            return assemble(type: 11, flags: 0, body: uint16Bytes(packetID))
        case .pingreq:
            return assemble(type: 12, flags: 0, body: [])
        case .pingresp:
            return assemble(type: 13, flags: 0, body: [])
        case .disconnect:
            return assemble(type: 14, flags: 0, body: [])
        }
    }

    // MARK: - Topic helpers

    static func isValidTopicName(_ topic: String) -> Bool {
        !topic.isEmpty
            && !topic.contains("\0")
            && !topic.contains("+")
            && !topic.contains("#")
    }

    static func isValidTopicFilter(_ filter: String) -> Bool {
        guard !filter.isEmpty, !filter.contains("\0") else { return false }

        let levels = filter.split(separator: "/", omittingEmptySubsequences: false)
        for (index, level) in levels.enumerated() {
            if level.contains("#") {
                guard level == "#", index == levels.count - 1 else { return false }
            }
            if level.contains("+") {
                guard level == "+" else { return false }
            }
        }

        return true
    }

    static func topicMatches(filter: String, topic: String) -> Bool {
        let filterLevels = filter
            .split(separator: "/", omittingEmptySubsequences: false)
            .map(String.init)
        let topicLevels = topic
            .split(separator: "/", omittingEmptySubsequences: false)
            .map(String.init)

        var filterIndex = 0
        var topicIndex = 0

        while filterIndex < filterLevels.count {
            let level = filterLevels[filterIndex]

            if level == "#" {
                return filterIndex == filterLevels.count - 1
            }

            guard topicIndex < topicLevels.count else { return false }

            if level != "+" && level != topicLevels[topicIndex] {
                return false
            }

            filterIndex += 1
            topicIndex += 1
        }

        return topicIndex == topicLevels.count
    }

    // MARK: - Private decode helpers

    private static func decodeConnect(_ reader: inout Reader) throws -> MQTTConnect {
        let protocolName = try reader.string()
        let level = try reader.uint8()
        let connectFlags = try reader.uint8()
        let keepAlive = try reader.uint16()

        guard protocolName == "MQTT" else {
            throw MQTTProtocolError.malformed("Unsupported protocol name '\(protocolName)'.")
        }
        guard level == 4 else {
            throw MQTTProtocolError.unsupportedProtocolLevel(level)
        }
        guard connectFlags & 0x01 == 0 else {
            throw MQTTProtocolError.malformed("Reserved CONNECT flag is set.")
        }

        let usernameFlag = connectFlags & 0x80 != 0
        let passwordFlag = connectFlags & 0x40 != 0
        let willRetain = connectFlags & 0x20 != 0
        let willQoS = (connectFlags >> 3) & 0x03
        let willFlag = connectFlags & 0x04 != 0
        let cleanSession = connectFlags & 0x02 != 0

        if !willFlag && (willQoS != 0 || willRetain) {
            throw MQTTProtocolError.malformed("Will flags are set without a will.")
        }
        if willQoS > 2 {
            throw MQTTProtocolError.malformed("Invalid will QoS.")
        }
        if passwordFlag && !usernameFlag {
            throw MQTTProtocolError.malformed("Password flag requires the username flag.")
        }

        let clientID = try reader.string()

        var will: MQTTWill?
        if willFlag {
            let topic = try reader.string()
            guard isValidTopicName(topic) else {
                throw MQTTProtocolError.invalidTopic(topic)
            }
            let payload = try reader.binary()
            will = MQTTWill(topic: topic, payload: payload, qos: willQoS, retain: willRetain)
        }

        let username = usernameFlag ? try reader.string() : nil
        let password = passwordFlag ? try reader.binary() : nil

        try requireEmpty(&reader, packet: "CONNECT")

        return MQTTConnect(
            clientID: clientID,
            cleanSession: cleanSession,
            keepAlive: keepAlive,
            username: username,
            password: password,
            will: will
        )
    }

    private static func decodePublish(_ reader: inout Reader, flags: UInt8) throws -> MQTTPublish {
        let duplicate = flags & 0x08 != 0
        let qos = (flags >> 1) & 0x03
        let retain = flags & 0x01 != 0

        guard qos != 3 else { throw MQTTProtocolError.qosNotSupported(3) }
        guard qos <= 1 else { throw MQTTProtocolError.qosNotSupported(qos) }

        let topic = try reader.string()
        guard isValidTopicName(topic) else {
            throw MQTTProtocolError.invalidTopic(topic)
        }

        var packetID: UInt16?
        if qos > 0 {
            packetID = try reader.uint16()
            if packetID == 0 {
                throw MQTTProtocolError.malformed("PUBLISH packet identifier must not be zero.")
            }
        }

        return MQTTPublish(
            topic: topic,
            payload: reader.rest(),
            qos: qos,
            retain: retain,
            dup: duplicate,
            packetID: packetID
        )
    }

    private static func decodeSubscribe(_ reader: inout Reader, flags: UInt8) throws -> MQTTSubscribe {
        guard flags == 0x02 else {
            throw MQTTProtocolError.malformed("SUBSCRIBE must use fixed flags 0x02.")
        }

        let packetID = try reader.uint16()
        guard packetID != 0 else {
            throw MQTTProtocolError.malformed("SUBSCRIBE packet identifier must not be zero.")
        }

        var subscriptions: [MQTTSubscription] = []
        while reader.remaining > 0 {
            let filter = try reader.string()
            guard isValidTopicFilter(filter) else {
                throw MQTTProtocolError.invalidTopicFilter(filter)
            }
            let qos = try reader.uint8()
            guard qos <= 2 else { throw MQTTProtocolError.qosNotSupported(qos) }
            subscriptions.append(MQTTSubscription(filter: filter, qos: qos))
        }

        guard !subscriptions.isEmpty else {
            throw MQTTProtocolError.malformed("SUBSCRIBE carries no topic filters.")
        }

        return MQTTSubscribe(packetID: packetID, subscriptions: subscriptions)
    }

    private static func decodeUnsubscribe(_ reader: inout Reader, flags: UInt8) throws -> MQTTUnsubscribe {
        guard flags == 0x02 else {
            throw MQTTProtocolError.malformed("UNSUBSCRIBE must use fixed flags 0x02.")
        }

        let packetID = try reader.uint16()
        guard packetID != 0 else {
            throw MQTTProtocolError.malformed("UNSUBSCRIBE packet identifier must not be zero.")
        }

        var filters: [String] = []
        while reader.remaining > 0 {
            let filter = try reader.string()
            guard isValidTopicFilter(filter) else {
                throw MQTTProtocolError.invalidTopicFilter(filter)
            }
            filters.append(filter)
        }

        guard !filters.isEmpty else {
            throw MQTTProtocolError.malformed("UNSUBSCRIBE carries no topic filters.")
        }

        return MQTTUnsubscribe(packetID: packetID, filters: filters)
    }

    private static func requireEmpty(_ reader: inout Reader, packet: String) throws {
        guard reader.remaining == 0 else {
            throw MQTTProtocolError.malformed("\(packet) has trailing bytes.")
        }
    }

    // MARK: - Private encode helpers

    private static func encodeConnect(_ connect: MQTTConnect) -> Data {
        var writer = Writer()
        writer.string("MQTT")
        writer.uint8(4)

        var flags: UInt8 = 0
        if connect.cleanSession { flags |= 0x02 }
        if let will = connect.will {
            flags |= 0x04
            flags |= (will.qos & 0x03) << 3
            if will.retain { flags |= 0x20 }
        }
        if connect.username != nil { flags |= 0x80 }
        if connect.password != nil { flags |= 0x40 }

        writer.uint8(flags)
        writer.uint16(connect.keepAlive)
        writer.string(connect.clientID)

        if let will = connect.will {
            writer.string(will.topic)
            writer.binary(will.payload)
        }
        if let username = connect.username {
            writer.string(username)
        }
        if let password = connect.password {
            writer.binary(password)
        }

        return assemble(type: 1, flags: 0, body: writer.bytes)
    }

    private static func encodePublish(_ publish: MQTTPublish) -> Data {
        var flags: UInt8 = 0
        if publish.dup { flags |= 0x08 }
        flags |= (publish.qos & 0x03) << 1
        if publish.retain { flags |= 0x01 }

        var writer = Writer()
        writer.string(publish.topic)
        if publish.qos > 0 {
            writer.uint16(publish.packetID ?? 0)
        }
        writer.raw(publish.payload)

        return assemble(type: 3, flags: flags, body: writer.bytes)
    }

    private static func assemble(type: UInt8, flags: UInt8, body: [UInt8]) -> Data {
        var data = Data([(type << 4) | (flags & 0x0F)])
        data.append(contentsOf: encodedRemainingLength(body.count))
        data.append(contentsOf: body)
        return data
    }

    private static func encodedRemainingLength(_ value: Int) -> [UInt8] {
        var remaining = value
        var bytes: [UInt8] = []

        repeat {
            var byte = UInt8(remaining % 128)
            remaining /= 128
            if remaining > 0 { byte |= 0x80 }
            bytes.append(byte)
        } while remaining > 0

        return bytes
    }

    private static func uint16Bytes(_ value: UInt16) -> [UInt8] {
        [UInt8(value >> 8), UInt8(value & 0xFF)]
    }

    private static func readRemainingLength(
        _ bytes: [UInt8],
        from index: Int
    ) throws -> (value: Int, bytesRead: Int)? {
        var multiplier = 1
        var value = 0
        var offset = index
        var bytesRead = 0

        while true {
            guard offset < bytes.count else { return nil }
            let byte = Int(bytes[offset])
            offset += 1
            bytesRead += 1

            value += (byte & 0x7F) * multiplier

            if byte & 0x80 == 0 { break }

            multiplier *= 128
            if bytesRead > 4 {
                throw MQTTProtocolError.malformed("Remaining length uses more than four bytes.")
            }
        }

        return (value, bytesRead)
    }

    // MARK: - Private types

    private struct Reader {
        let bytes: [UInt8]
        var index: Int

        var remaining: Int { bytes.count - index }

        mutating func uint8() throws -> UInt8 {
            guard index < bytes.count else { throw MQTTProtocolError.incompletePacket }
            defer { index += 1 }
            return bytes[index]
        }

        mutating func uint16() throws -> UInt16 {
            let high = try uint8()
            let low = try uint8()
            return (UInt16(high) << 8) | UInt16(low)
        }

        mutating func data(count: Int) throws -> Data {
            guard count >= 0, remaining >= count else {
                throw MQTTProtocolError.incompletePacket
            }
            let start = index
            index += count
            return Data(bytes[start..<index])
        }

        mutating func string() throws -> String {
            let length = Int(try uint16())
            let data = try data(count: length)
            guard let value = String(data: data, encoding: .utf8) else {
                throw MQTTProtocolError.malformed("String is not valid UTF-8.")
            }
            return value
        }

        mutating func binary() throws -> Data {
            let length = Int(try uint16())
            return try data(count: length)
        }

        mutating func rest() -> Data {
            let start = index
            index = bytes.count
            return Data(bytes[start..<bytes.count])
        }
    }

    private struct Writer {
        var bytes: [UInt8] = []

        mutating func uint8(_ value: UInt8) {
            bytes.append(value)
        }

        mutating func uint16(_ value: UInt16) {
            bytes.append(UInt8(value >> 8))
            bytes.append(UInt8(value & 0xFF))
        }

        mutating func string(_ value: String) {
            let data = Data(value.utf8)
            uint16(UInt16(clamping: data.count))
            bytes.append(contentsOf: data)
        }

        mutating func binary(_ data: Data) {
            uint16(UInt16(clamping: data.count))
            bytes.append(contentsOf: data)
        }

        mutating func raw(_ data: Data) {
            bytes.append(contentsOf: data)
        }
    }
}
