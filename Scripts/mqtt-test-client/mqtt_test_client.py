#!/usr/bin/env python3
"""Nexora MQTT 3.1.1 interoperability client.

A dependency-free test client for the built-in Nexora broker. It speaks the
same MQTT 3.1.1 subset the broker implements (CONNECT, PUBLISH QoS 0/1,
SUBSCRIBE, UNSUBSCRIBE, PING, DISCONNECT, retained messages and last will).

The default scenario plays one home node and a second connection acting as a
peer publisher. It checks:

  1. TLS connection and token authentication (CONNACK return code 0)
  2. Wildcard SUBSCRIBE granted at QoS 1
  3. Retained QoS 1 state publish and PUBACK
  4. PINGREQ / PINGRESP
  5. A /set command delivered to the node
  6. Node /ack publish accepted
  7. Retained state delivered to a late subscriber
  8. Last will (offline) delivered after an abrupt disconnect
  9. Retained offline availability for late subscribers
 10. ACL rejection for a publish outside nexora/<node>/
 11. ACL rejection for a SUBSCRIBE outside the node prefix
 12. Wrong token rejected with CONNACK return code 4

Usage against the real Nexora app:

  # Copy the PEM from Nexora > Settings > LAN Server > Copy Certificate
  python3 Scripts/mqtt-test-client/mqtt_test_client.py \
      --host 192.168.1.10 --port 8883 \
      --ca ~/Downloads/nexora-ca.pem \
      --node-id esp32-kamar --token 'ONE_TIME_TOKEN'

  # Or pin the SHA-256 fingerprint shown in Settings:
  python3 Scripts/mqtt-test-client/mqtt_test_client.py \
      --host 192.168.1.10 --port 8883 \
      --fingerprint 'AA:BB:...' \
      --node-id esp32-kamar --token 'ONE_TIME_TOKEN'

Only the Python standard library is used, so it runs on macOS, Linux, and
Raspberry Pi without pip installs. Python 3.9 or newer is recommended.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import socket
import ssl
import struct
import sys
import time
import traceback
import uuid
from contextlib import contextmanager
from dataclasses import dataclass, field
from datetime import datetime, timezone
from typing import Any, Callable, Dict, List, Optional, Sequence, Tuple

CONNECT = 1
CONNACK = 2
PUBLISH = 3
PUBACK = 4
SUBSCRIBE = 8
SUBACK = 9
UNSUBSCRIBE = 10
UNSUBACK = 11
PINGREQ = 12
PINGRESP = 13
DISCONNECT = 14

QOS0 = 0
QOS1 = 1

MAX_PACKET_BYTES = 1024 * 1024


class MQTTError(RuntimeError):
    pass


class ConnectionClosed(MQTTError):
    pass


def encode_utf8(value: str) -> bytes:
    raw = value.encode("utf-8")
    if len(raw) > 0xFFFF:
        raise MQTTError("UTF-8 field is too long")
    return struct.pack("!H", len(raw)) + raw


def encode_remaining_length(value: int) -> bytes:
    if value < 0 or value > 268_435_455:
        raise MQTTError("Invalid remaining length: %d" % value)
    encoded = bytearray()
    while True:
        digit = value % 128
        value //= 128
        if value > 0:
            digit |= 0x80
        encoded.append(digit)
        if value == 0:
            return bytes(encoded)


@dataclass
class Message:
    packet_type: int
    flags: int
    payload: bytes
    topic: Optional[str] = None
    packet_id: Optional[int] = None
    qos: int = 0
    retain: bool = False
    dup: bool = False
    return_code: Optional[int] = None
    return_codes: List[int] = field(default_factory=list)


class MQTTClient:
    def __init__(
        self,
        host: str,
        port: int,
        *,
        ca_file: Optional[str] = None,
        fingerprint: Optional[str] = None,
        insecure: bool = False,
        tls_server_name: Optional[str] = None,
        timeout: float = 10.0,
        verbose: bool = False,
    ) -> None:
        self.host = host
        self.port = port
        self.ca_file = ca_file
        self.fingerprint = normalize_fingerprint(fingerprint) if fingerprint else None
        self.insecure = insecure
        self.tls_server_name = tls_server_name or host
        self.timeout = timeout
        self.verbose = verbose
        self.sock: Optional[ssl.SSLSocket] = None
        self.next_packet_id = 1
        self._receive_buffer = bytearray()

    # ------------------------------------------------------------------ setup

    def connect(
        self,
        *,
        client_id: str,
        username: str,
        password: str,
        keepalive: int = 30,
        clean_session: bool = True,
        will: Optional[Tuple[str, bytes, int, bool]] = None,
    ) -> int:
        raw = socket.create_connection((self.host, self.port), timeout=self.timeout)
        raw.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)

        context = self._ssl_context()
        try:
            self.sock = context.wrap_socket(raw, server_hostname=self.tls_server_name)
        except Exception:
            raw.close()
            raise

        self.sock.settimeout(self.timeout)
        self._verify_fingerprint()

        flags = 0x02 if clean_session else 0x00  # clean session
        if will is not None:
            flags |= 0x04
            flags |= (will[2] & 0x03) << 3
            if will[3]:
                flags |= 0x20
        if username:
            flags |= 0x80
        if password:
            flags |= 0x40

        payload = bytearray()
        payload += encode_utf8(client_id)
        if will is not None:
            payload += encode_utf8(will[0])
            payload += struct.pack("!H", len(will[1])) + will[1]
        payload += encode_utf8(username)
        payload += struct.pack("!H", len(password.encode("utf-8"))) + password.encode("utf-8")

        variable_header = (
            encode_utf8("MQTT")
            + bytes([4])  # MQTT 3.1.1
            + bytes([flags])
            + struct.pack("!H", keepalive)
        )
        self._send_packet(CONNECT << 4, bytes(variable_header) + bytes(payload))

        message = self.read_message()
        if message.packet_type != CONNACK:
            raise MQTTError("Expected CONNACK, received packet type %d" % message.packet_type)
        return int(message.return_code or 0)

    def _ssl_context(self) -> ssl.SSLContext:
        if self.fingerprint is not None or self.insecure:
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
            context.check_hostname = False
            context.verify_mode = ssl.CERT_NONE
            return context

        if self.ca_file:
            context = ssl.create_default_context(cafile=self.ca_file)
        else:
            context = ssl.create_default_context()
        context.check_hostname = True
        context.verify_mode = ssl.CERT_REQUIRED
        context.minimum_version = ssl.TLSVersion.TLSv1_2
        return context

    def _verify_fingerprint(self) -> None:
        if self.fingerprint is None:
            return
        assert self.sock is not None
        certificate = self.sock.getpeercert(binary_form=True)
        if not certificate:
            raise MQTTError("TLS peer did not present a certificate")
        actual = normalize_fingerprint(hashlib.sha256(certificate).hexdigest())
        if actual != self.fingerprint:
            raise MQTTError(
                "Certificate fingerprint mismatch: expected %s, got %s"
                % (self.fingerprint, actual)
            )
        log("TLS certificate fingerprint verified", self.verbose)

    # --------------------------------------------------------------- commands

    def subscribe(self, filters: Sequence[Tuple[str, int]]) -> List[int]:
        packet_id = self._take_packet_id()
        payload = bytearray(struct.pack("!H", packet_id))
        for topic_filter, qos in filters:
            payload += encode_utf8(topic_filter)
            payload += bytes([qos & 0x03])
        self._send_packet((SUBSCRIBE << 4) | 0x02, bytes(payload))

        message = self.expect(
            SUBACK,
            lambda item: item.packet_id == packet_id,
            description="SUBACK",
        )
        return message.return_codes

    def unsubscribe(self, filters: Sequence[str]) -> None:
        packet_id = self._take_packet_id()
        payload = bytearray(struct.pack("!H", packet_id))
        for topic_filter in filters:
            payload += encode_utf8(topic_filter)
        self._send_packet((UNSUBSCRIBE << 4) | 0x02, bytes(payload))
        self.expect(UNSUBACK, lambda item: item.packet_id == packet_id, description="UNSUBACK")

    def publish(
        self,
        topic: str,
        payload: Any,
        *,
        qos: int = QOS0,
        retain: bool = False,
        wait_for_puback: bool = False,
    ) -> Optional[int]:
        if isinstance(payload, str):
            body = payload.encode("utf-8")
        elif isinstance(payload, (bytes, bytearray)):
            body = bytes(payload)
        else:
            body = json.dumps(payload, separators=(",", ":")).encode("utf-8")

        header = bytearray(encode_utf8(topic))
        packet_id = None
        if qos > 0:
            packet_id = self._take_packet_id()
            header += struct.pack("!H", packet_id)
        header += body

        first_byte = (PUBLISH << 4) | ((qos & 0x03) << 1) | (1 if retain else 0)
        self._send_packet(first_byte, bytes(header))

        if wait_for_puback and packet_id is not None:
            self.expect(PUBACK, lambda item: item.packet_id == packet_id, description="PUBACK")
        return packet_id

    def ping(self) -> None:
        self._send_packet(PINGREQ << 4, b"")
        self.expect(PINGRESP, description="PINGRESP")

    def disconnect(self) -> None:
        if self.sock is None:
            return
        try:
            self._send_packet(DISCONNECT << 4, b"")
        except Exception:
            pass
        self.close()

    def close(self) -> None:
        if self.sock is not None:
            try:
                self.sock.close()
            except Exception:
                pass
            self.sock = None

    def abort(self) -> None:
        """Close without DISCONNECT so the broker publishes the last will."""
        if self.sock is None:
            return
        try:
            self.sock.setsockopt(
                socket.SOL_SOCKET,
                socket.SO_LINGER,
                struct.pack("ii", 1, 0),
            )
        except Exception:
            pass
        self.close()

    # ---------------------------------------------------------------- receive

    def read_message(self, timeout: Optional[float] = None) -> Message:
        if self.sock is None:
            raise ConnectionClosed("Socket is not connected")

        previous_timeout = self.sock.gettimeout()
        if timeout is not None:
            self.sock.settimeout(max(0.05, timeout))
        try:
            first = self._recv_exact(1)[0]
            remaining = self._read_remaining_length()
            if remaining > MAX_PACKET_BYTES:
                raise MQTTError("Incoming packet is too large: %d bytes" % remaining)
            body = self._recv_exact(remaining) if remaining else b""
        finally:
            if self.sock is not None:
                try:
                    self.sock.settimeout(previous_timeout)
                except Exception:
                    pass

        packet_type = first >> 4
        flags = first & 0x0F
        message = Message(packet_type=packet_type, flags=flags, payload=body)

        if packet_type == CONNACK:
            if len(body) != 2:
                raise MQTTError("Malformed CONNACK")
            message.return_code = body[1]
        elif packet_type == PUBLISH:
            message.retain = bool(flags & 0x01)
            message.qos = (flags >> 1) & 0x03
            message.dup = bool(flags & 0x08)
            if message.qos == 3:
                raise MQTTError("Malformed PUBLISH QoS bits")
            if len(body) < 2:
                raise MQTTError("Malformed PUBLISH")
            topic_length = struct.unpack("!H", body[0:2])[0]
            offset = 2
            if len(body) < offset + topic_length:
                raise MQTTError("Malformed PUBLISH topic")
            message.topic = body[offset : offset + topic_length].decode("utf-8", "replace")
            offset += topic_length
            if message.qos > 0:
                if len(body) < offset + 2:
                    raise MQTTError("Malformed PUBLISH packet identifier")
                message.packet_id = struct.unpack("!H", body[offset : offset + 2])[0]
                offset += 2
            message.payload = body[offset:]
        elif packet_type == PUBACK:
            if len(body) != 2:
                raise MQTTError("Malformed PUBACK")
            message.packet_id = struct.unpack("!H", body[0:2])[0]
        elif packet_type == SUBACK:
            if len(body) < 2:
                raise MQTTError("Malformed SUBACK")
            message.packet_id = struct.unpack("!H", body[0:2])[0]
            message.return_codes = list(body[2:])
        elif packet_type == UNSUBACK:
            if len(body) != 2:
                raise MQTTError("Malformed UNSUBACK")
            message.packet_id = struct.unpack("!H", body[0:2])[0]
        elif packet_type == PINGRESP:
            if body:
                raise MQTTError("Malformed PINGRESP")

        return message

    def expect(
        self,
        packet_type: int,
        predicate: Optional[Callable[[Message], bool]] = None,
        *,
        description: Optional[str] = None,
        timeout: Optional[float] = None,
    ) -> Message:
        deadline = time.monotonic() + (timeout if timeout is not None else self.timeout)
        label = description or "packet type %d" % packet_type
        while True:
            remaining = deadline - time.monotonic()
            if remaining <= 0:
                raise MQTTError("Timed out waiting for %s" % label)
            try:
                message = self.read_message(remaining)
            except socket.timeout as exc:
                raise MQTTError("Timed out waiting for %s" % label) from exc

            # A subscriber must acknowledge inbound QoS 1 messages. Doing it
            # here keeps every test step simple and mirrors real firmware.
            if message.packet_type == PUBLISH and message.qos == 1:
                if message.packet_id is not None:
                    self._send_packet(
                        PUBACK << 4,
                        struct.pack("!H", message.packet_id),
                    )

            if message.packet_type == packet_type and (
                predicate is None or predicate(message)
            ):
                return message

            if self.verbose:
                log("Ignoring packet type %d while waiting for %s" % (message.packet_type, label), True)

    def wait_for_close(self, timeout: float = 5.0) -> bool:
        if self.sock is None:
            return True
        self.sock.settimeout(max(0.05, timeout))
        try:
            data = self.sock.recv(1)
            return data == b""
        except socket.timeout:
            return False
        except (ConnectionResetError, BrokenPipeError, ssl.SSLError, OSError):
            return True

    # ---------------------------------------------------------------- helpers

    def _take_packet_id(self) -> int:
        value = self.next_packet_id
        self.next_packet_id = 1 if value >= 0xFFFF else value + 1
        return value

    def _send_packet(self, first_byte: int, payload: bytes) -> None:
        if self.sock is None:
            raise ConnectionClosed("Socket is not connected")
        packet = bytes([first_byte]) + encode_remaining_length(len(payload)) + payload
        self.sock.sendall(packet)
        if self.verbose:
            log("Sent packet type %d (%d bytes)" % (first_byte >> 4, len(packet)), True)

    def _recv_exact(self, length: int) -> bytes:
        if self.sock is None:
            raise ConnectionClosed("Socket is not connected")
        chunks = bytearray()
        while len(chunks) < length:
            try:
                chunk = self.sock.recv(length - len(chunks))
            except socket.timeout:
                raise
            except ssl.SSLError as exc:
                raise ConnectionClosed("TLS connection closed: %s" % exc) from exc
            except OSError as exc:
                raise ConnectionClosed("Socket closed: %s" % exc) from exc
            if not chunk:
                raise ConnectionClosed("Broker closed the connection")
            chunks += chunk
        return bytes(chunks)

    def _read_remaining_length(self) -> int:
        multiplier = 1
        value = 0
        for _ in range(4):
            byte = self._recv_exact(1)[0]
            value += (byte & 0x7F) * multiplier
            if not byte & 0x80:
                return value
            multiplier *= 128
        raise MQTTError("Malformed remaining length")


def normalize_fingerprint(value: str) -> str:
    cleaned = "".join(character for character in value if character.isalnum()).upper()
    if len(cleaned) != 64:
        raise MQTTError("SHA-256 fingerprint must contain 64 hexadecimal characters")
    return cleaned


def log(message: str, verbose: bool = True) -> None:
    if verbose:
        print("[client] %s" % message, flush=True)


class CheckRunner:
    def __init__(self) -> None:
        self.results: List[Dict[str, Any]] = []
        self.started = time.monotonic()

    @contextmanager
    def step(self, name: str):
        started = time.monotonic()
        try:
            yield
        except Exception as exc:  # noqa: BLE001 - report the failing check
            elapsed = time.monotonic() - started
            self.results.append(
                {
                    "name": name,
                    "ok": False,
                    "seconds": round(elapsed, 3),
                    "error": "%s: %s" % (type(exc).__name__, exc),
                }
            )
            print("[FAIL] %s -> %s" % (name, exc), flush=True)
            raise
        else:
            elapsed = time.monotonic() - started
            self.results.append({"name": name, "ok": True, "seconds": round(elapsed, 3)})
            print("[PASS] %s (%.2fs)" % (name, elapsed), flush=True)

    @property
    def passed(self) -> int:
        return sum(1 for result in self.results if result["ok"])

    @property
    def failed(self) -> int:
        return sum(1 for result in self.results if not result["ok"])


def require(condition: bool, message: str) -> None:
    if not condition:
        raise MQTTError(message)


def utc_timestamp() -> str:
    return datetime.now(timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")


def run_scenario(args: argparse.Namespace, runner: CheckRunner) -> Dict[str, Any]:
    node = args.node_id
    token = args.token
    username = args.username or node
    suffix = uuid.uuid4().hex[:8]
    device_client_id = "%s-device-%s" % (node, suffix)
    peer_client_id = "%s-peer-%s" % (node, suffix)
    probe_client_id = "%s-probe-%s" % (node, suffix)
    acl_client_id = "%s-acl-%s" % (node, suffix)
    bad_client_id = "%s-bad-%s" % (node, suffix)

    base = "nexora/%s" % node
    state_topic = "%s/livingroom/light/state" % base
    set_topic = "%s/livingroom/light/set" % base
    ack_topic = "%s/ack" % base
    availability_topic = "%s/availability" % base
    foreign_topic = "nexora/other-%s/livingroom/light/state" % suffix

    command_id = str(uuid.uuid4())
    command = {
        "id": command_id,
        "value": True,
        "expires_at": datetime.now(timezone.utc).timestamp() + 10,
    }

    def make_client() -> MQTTClient:
        return MQTTClient(
            args.host,
            args.port,
            ca_file=args.ca,
            fingerprint=args.fingerprint,
            insecure=args.insecure,
            tls_server_name=args.tls_server_name,
            timeout=args.timeout,
            verbose=args.verbose,
        )

    device: Optional[MQTTClient] = None
    peer: Optional[MQTTClient] = None
    probe: Optional[MQTTClient] = None
    probe2: Optional[MQTTClient] = None
    acl_client: Optional[MQTTClient] = None

    try:
        with runner.step("1. TLS connect and token authentication"):
            device = make_client()
            return_code = device.connect(
                client_id=device_client_id,
                username=username,
                password=token,
                keepalive=30,
                will=(availability_topic, b"offline", QOS1, True),
            )
            require(return_code == 0, "CONNACK return code %d, expected 0" % return_code)

        with runner.step("2. Wildcard SUBSCRIBE granted at QoS 1"):
            codes = device.subscribe([(base + "/#", QOS1)])
            require(codes == [QOS1], "SUBACK return codes %r, expected [1]" % codes)

        with runner.step("3. Retained state publish and PUBACK"):
            packet_id = device.publish(
                state_topic,
                b"true",
                qos=QOS1,
                retain=True,
                wait_for_puback=True,
            )
            require(packet_id is not None, "PUBLISH did not use a packet identifier")

        with runner.step("4. PINGREQ and PINGRESP"):
            device.ping()

        with runner.step("5. Peer connection with the same node token"):
            peer = make_client()
            return_code = peer.connect(
                client_id=peer_client_id,
                username=username,
                password=token,
                keepalive=30,
            )
            require(return_code == 0, "CONNACK return code %d, expected 0" % return_code)
            codes = peer.subscribe([(availability_topic, QOS1), (set_topic, QOS1)])
            require(codes == [QOS1, QOS1], "SUBACK return codes %r, expected [1, 1]" % codes)

        with runner.step("6. /set command delivered with id and value"):
            peer.publish(set_topic, command, qos=QOS1, wait_for_puback=True)
            incoming = device.expect(
                PUBLISH,
                lambda item: item.topic == set_topic,
                description="set command",
            )
            decoded = json.loads(incoming.payload.decode("utf-8"))
            require(decoded.get("id") == command_id, "command id did not round-trip")
            require(decoded.get("value") is True, "command value did not round-trip")
            require(
                isinstance(decoded.get("expires_at"), (int, float)),
                "command expires_at is missing",
            )

        with runner.step("7. Node /ack publish accepted at QoS 1"):
            device.publish(
                ack_topic,
                {"id": command_id, "status": "ok"},
                qos=QOS1,
                wait_for_puback=True,
            )

        with runner.step("8. Retained state delivered to a late subscriber"):
            probe = make_client()
            return_code = probe.connect(
                client_id=probe_client_id,
                username=username,
                password=token,
                keepalive=30,
            )
            require(return_code == 0, "CONNACK return code %d, expected 0" % return_code)
            codes = probe.subscribe([(state_topic, QOS1)])
            require(codes == [QOS1], "SUBACK return codes %r, expected [1]" % codes)
            retained = probe.expect(
                PUBLISH,
                lambda item: item.topic == state_topic,
                description="retained state",
            )
            require(retained.retain, "retained flag was not set")
            require(retained.payload == b"true", "retained payload %r, expected b'true'" % retained.payload)
            probe.disconnect()
            probe = None

        with runner.step("9. Last will (offline) after abrupt disconnect"):
            device.abort()
            device = None
            will_message = peer.expect(
                PUBLISH,
                lambda item: item.topic == availability_topic and item.payload == b"offline",
                description="last will offline",
            )
            require(will_message.payload == b"offline", "unexpected last will payload")

        with runner.step("10. Retained offline availability for a late subscriber"):
            probe2 = make_client()
            return_code = probe2.connect(
                client_id="%s-late-%s" % (node, suffix),
                username=username,
                password=token,
                keepalive=30,
            )
            require(return_code == 0, "CONNACK return code %d, expected 0" % return_code)
            codes = probe2.subscribe([(availability_topic, QOS1)])
            require(codes == [QOS1], "SUBACK return codes %r, expected [1]" % codes)
            retained = probe2.expect(
                PUBLISH,
                lambda item: item.topic == availability_topic,
                description="retained availability",
            )
            require(retained.retain, "retained flag was not set")
            require(
                retained.payload == b"offline",
                "retained availability %r, expected b'offline'" % retained.payload,
            )
            probe2.disconnect()
            probe2 = None

        with runner.step("11. SUBSCRIBE outside node prefix returns 0x80"):
            codes = peer.subscribe([("nexora/other-%s/#" % suffix, QOS1)])
            require(codes == [0x80], "SUBACK return codes %r, expected [128]" % codes)

        with runner.step("12. Publish outside node prefix closes the session"):
            acl_client = make_client()
            return_code = acl_client.connect(
                client_id=acl_client_id,
                username=username,
                password=token,
                keepalive=30,
            )
            require(return_code == 0, "CONNACK return code %d, expected 0" % return_code)
            acl_client.publish(foreign_topic, b"true", qos=QOS0)
            require(
                acl_client.wait_for_close(args.timeout),
                "broker did not close the ACL-violating connection",
            )
            acl_client.close()
            acl_client = None

        with runner.step("13. Wrong token rejected with CONNACK 4"):
            bad_client = make_client()
            return_code = bad_client.connect(
                client_id=bad_client_id,
                username=username,
                password=token + "-wrong",
                keepalive=30,
            )
            require(return_code == 4, "CONNACK return code %d, expected 4" % return_code)
            bad_client.close()

        peer.disconnect()
        peer = None

        summary = {
            "ok": True,
            "target": "%s:%d" % (args.host, args.port),
            "node_id": node,
            "checks": runner.results,
            "passed": runner.passed,
            "failed": runner.failed,
            "seconds": round(time.monotonic() - runner.started, 2),
            "finished_at": utc_timestamp(),
        }
        return summary
    finally:
        for client in (device, peer, probe, probe2, acl_client):
            if client is not None:
                client.close()


def parse_args(argv: Optional[Sequence[str]] = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Dependency-free MQTT 3.1.1 test client for the Nexora Home broker.",
    )
    parser.add_argument("--host", default="127.0.0.1", help="broker host (default: 127.0.0.1)")
    parser.add_argument("--port", type=int, default=8883, help="broker TLS port (default: 8883)")
    parser.add_argument("--ca", help="PEM file used to verify the broker certificate")
    parser.add_argument(
        "--fingerprint",
        help="SHA-256 certificate fingerprint; disables CA verification and pins instead",
    )
    parser.add_argument(
        "--insecure",
        action="store_true",
        help="disable TLS certificate verification (testing only)",
    )
    parser.add_argument(
        "--tls-server-name",
        help="override the TLS server name / SNI (useful with a LAN IP)",
    )
    parser.add_argument("--node-id", required=True, help="provisioned node client ID")
    parser.add_argument("--token", required=True, help="one-time node token from Settings/Home")
    parser.add_argument("--username", help="MQTT username (defaults to --node-id)")
    parser.add_argument("--timeout", type=float, default=10.0, help="per-step timeout in seconds")
    parser.add_argument("--json-out", help="write a machine-readable result file")
    parser.add_argument("--verbose", action="store_true", help="print every MQTT packet sent")
    return parser.parse_args(argv)


def main(argv: Optional[Sequence[str]] = None) -> int:
    args = parse_args(argv)
    runner = CheckRunner()

    if not args.ca and not args.fingerprint and not args.insecure:
        print(
            "error: provide --ca (Settings > LAN Server > Copy Certificate), "
            "--fingerprint, or --insecure",
            file=sys.stderr,
        )
        return 2
    if args.insecure and not args.fingerprint:
        print("warning: TLS certificate verification is disabled", file=sys.stderr)

    print("Nexora MQTT test client", flush=True)
    print("Target: %s:%d" % (args.host, args.port), flush=True)
    print("Node:   %s" % args.node_id, flush=True)
    print("", flush=True)

    summary: Dict[str, Any]
    try:
        summary = run_scenario(args, runner)
    except Exception as exc:  # noqa: BLE001 - top-level CLI report
        summary = {
            "ok": False,
            "target": "%s:%d" % (args.host, args.port),
            "node_id": args.node_id,
            "checks": runner.results,
            "passed": runner.passed,
            "failed": max(1, runner.failed),
            "seconds": round(time.monotonic() - runner.started, 2),
            "finished_at": utc_timestamp(),
            "error": "%s: %s" % (type(exc).__name__, exc),
        }
        if args.verbose:
            traceback.print_exc()

    print("", flush=True)
    print(
        "Summary: %d passed, %d failed in %.2fs"
        % (summary["passed"], summary["failed"], summary["seconds"]),
        flush=True,
    )
    if summary.get("error"):
        print("Error: %s" % summary["error"], flush=True)

    if args.json_out:
        directory = os.path.dirname(os.path.abspath(args.json_out))
        if directory:
            os.makedirs(directory, exist_ok=True)
        with open(args.json_out, "w", encoding="utf-8") as handle:
            json.dump(summary, handle, indent=2, sort_keys=True)
            handle.write("\n")

    if summary["ok"] and summary["failed"] == 0:
        print("ALL CHECKS PASSED", flush=True)
        return 0
    print("CHECKS FAILED", flush=True)
    return 1


if __name__ == "__main__":
    sys.exit(main())
