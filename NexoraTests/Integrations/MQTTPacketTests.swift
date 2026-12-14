@testable import Nexora
import XCTest

final class MQTTPacketTests: XCTestCase {
    func testConnectRoundTripWithWillAndCredentials() throws {
        let packet = MQTTPacket.connect(
            MQTTConnect(
                clientID: "esp32-kamar",
                cleanSession: true,
                keepAlive: 30,
                username: "esp32-kamar",
                password: Data("secret".utf8),
                will: MQTTWill(
                    topic: "nexora/esp32-kamar/availability",
                    payload: Data("offline".utf8),
                    qos: 1,
                    retain: true
                )
            )
        )

        let decoded = try MQTTCodec.decode(MQTTCodec.encode(packet))
        XCTAssertEqual(decoded, packet)
    }

    func testPublishQoS1RoundTrip() throws {
        let packet = MQTTPacket.publish(
            MQTTPublish(
                topic: "nexora/esp32-kamar/light/state",
                payload: Data("true".utf8),
                qos: 1,
                retain: true,
                dup: false,
                packetID: 42
            )
        )

        let decoded = try MQTTCodec.decode(MQTTCodec.encode(packet))
        XCTAssertEqual(decoded, packet)
    }

    func testSubscribeAndUnsubscribeRoundTrip() throws {
        let subscribe = MQTTPacket.subscribe(
            MQTTSubscribe(
                packetID: 7,
                subscriptions: [
                    MQTTSubscription(filter: "nexora/esp32-kamar/#", qos: 1),
                    MQTTSubscription(filter: "nexora/esp32-kamar/+/state", qos: 0)
                ]
            )
        )
        XCTAssertEqual(try MQTTCodec.decode(MQTTCodec.encode(subscribe)), subscribe)

        let unsubscribe = MQTTPacket.unsubscribe(
            MQTTUnsubscribe(
                packetID: 8,
                filters: ["nexora/esp32-kamar/#"]
            )
        )
        XCTAssertEqual(try MQTTCodec.decode(MQTTCodec.encode(unsubscribe)), unsubscribe)
    }

    func testFrameLengthWaitsForCompletePacket() throws {
        let publish = MQTTCodec.encode(
            .publish(
                MQTTPublish(
                    topic: "nexora/esp32-kamar/light/state",
                    payload: Data(repeating: 0x41, count: 200),
                    qos: 0,
                    retain: false,
                    dup: false,
                    packetID: nil
                )
            )
        )

        XCTAssertNil(try MQTTCodec.frameLength(in: Data(publish.prefix(publish.count / 2))))
        XCTAssertEqual(try MQTTCodec.frameLength(in: publish), Optional(publish.count))
    }

    func testRemainingLengthUsesMultipleBytes() throws {
        let payload = Data(repeating: 0x42, count: 300)
        let data = MQTTCodec.encode(
            .publish(
                MQTTPublish(
                    topic: "nexora/esp32-kamar/sensor",
                    payload: payload,
                    qos: 0,
                    retain: false,
                    dup: false,
                    packetID: nil
                )
            )
        )

        XCTAssertGreaterThan(data.count, 300)
        XCTAssertEqual(try MQTTCodec.decode(data).publishPayloadForTesting, Optional(payload))
    }

    func testTopicMatchingSupportsPlusAndHash() {
        XCTAssertTrue(MQTTCodec.topicMatches(filter: "nexora/esp32-kamar/#", topic: "nexora/esp32-kamar"))
        XCTAssertTrue(MQTTCodec.topicMatches(filter: "nexora/esp32-kamar/#", topic: "nexora/esp32-kamar/light/state"))
        XCTAssertTrue(MQTTCodec.topicMatches(filter: "nexora/+/light/state", topic: "nexora/esp32-kamar/light/state"))
        XCTAssertFalse(MQTTCodec.topicMatches(filter: "nexora/+/light/state", topic: "nexora/esp32-kamar/fan/state"))
        XCTAssertFalse(MQTTCodec.topicMatches(filter: "nexora/esp32-kamar/light", topic: "nexora/esp32-kamar/light/state"))
        XCTAssertTrue(MQTTCodec.topicMatches(filter: "#", topic: "nexora/esp32-kamar/light"))
    }

    func testInvalidPublishTopicIsRejected() {
        let data = MQTTCodec.encode(
            .publish(
                MQTTPublish(
                    topic: "nexora/esp32-kamar/+",
                    payload: Data(),
                    qos: 0,
                    retain: false,
                    dup: false,
                    packetID: nil
                )
            )
        )

        XCTAssertThrowsError(try MQTTCodec.decode(data)) { error in
            guard case MQTTProtocolError.invalidTopic = error else {
                return XCTFail("Expected invalidTopic, got \(error)")
            }
        }
    }

    func testInvalidTopicFilterIsRejected() {
        let data = MQTTCodec.encode(
            .subscribe(
                MQTTSubscribe(
                    packetID: 1,
                    subscriptions: [MQTTSubscription(filter: "nexora/esp32-kamar/#/state", qos: 1)]
                )
            )
        )

        XCTAssertThrowsError(try MQTTCodec.decode(data)) { error in
            guard case MQTTProtocolError.invalidTopicFilter = error else {
                return XCTFail("Expected invalidTopicFilter, got \(error)")
            }
        }
    }

    func testOversizedPacketIsRejected() {
        let data = Data([0x30, 0xFF, 0x7F])

        XCTAssertThrowsError(try MQTTCodec.decode(data)) { error in
            guard case MQTTProtocolError.packetTooLarge = error else {
                return XCTFail("Expected packetTooLarge, got \(error)")
            }
        }
    }
}

private extension MQTTPacket {
    var publishPayloadForTesting: Data? {
        if case .publish(let publish) = self { return publish.payload }
        return nil
    }
}
