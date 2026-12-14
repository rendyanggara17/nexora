# MQTT Test Client

An external, dependency-free MQTT 3.1.1 client for the built-in Nexora Home
broker. It is test tooling, not part of the Swift app target and not linked into
the app bundle.

## Why Python

The client uses only the Python standard library (`socket`, `ssl`, `struct`,
`json`, `uuid`, `hashlib`). It runs on macOS, Linux, and Raspberry Pi without
`pip`, Paho, OpenSSL command-line tools, or a package manager. C++ would add a
build system and TLS dependency without improving the broker coverage.

## Files

| Path | Purpose |
|---|---|
| `Scripts/mqtt-test-client/mqtt_test_client.py` | The client and its 13-check scenario |
| `Scripts/mqtt-test-client/MQTTTestHost.swift` | Small unsandboxed harness that reuses the real broker/TLS sources |
| `Scripts/test-mqtt-client.sh` | Compiles the harness, starts it on loopback, and runs the client |

The harness exists because the Nexora app and its XCTest host run inside App
Sandbox. macOS denies `process-exec` from that host, so an XCTest case cannot
spawn Python. The script compiles the same `MQTTPacket`, `MQTTBroker`,
`MQTTNetworkServer`, `X509CertificateGenerator`, and logging sources into a
plain command-line process, with no copied broker implementation.

## Run against the real app

1. Open **Nexora → Settings → Home MQTT Broker** and enable the broker.
2. Open **Home**, add a node (for example `esp32-kamar`), and copy the one-time
   token. It is shown only once.
3. In **Settings → LAN Server**, copy the TLS certificate to a file, for
   example `~/Downloads/nexora-ca.pem`.
4. Run:

```sh
python3 Scripts/mqtt-test-client/mqtt_test_client.py \
  --host 192.168.1.10 \
  --port 8883 \
  --ca ~/Downloads/nexora-ca.pem \
  --node-id esp32-kamar \
  --token 'ONE_TIME_TOKEN'
```

Use `--host 127.0.0.1` when the broker is set to **This Mac only
(localhost)**.

To verify by certificate fingerprint instead of a CA file:

```sh
python3 Scripts/mqtt-test-client/mqtt_test_client.py \
  --host 192.168.1.10 \
  --port 8883 \
  --fingerprint 'AA:BB:CC:...' \
  --node-id esp32-kamar \
  --token 'ONE_TIME_TOKEN'
```

The fingerprint is shown in **Settings → LAN Server** and is also printed by
the harness. Pinned mode disables CA validation and then compares the SHA-256
digest of the peer certificate, so it still authenticates the server.

## Run the automated harness

```sh
Scripts/test-mqtt-client.sh              # builds and runs everything
Scripts/test-mqtt-client.sh --verbose    # print every MQTT packet
KEEP=1 Scripts/test-mqtt-client.sh       # keep cert, logs, and result JSON
```

The script:

1. compiles `Scripts/mqtt-test-client/MQTTTestHost.swift` and the real MQTT/TLS
   sources with `swiftc`;
2. starts the broker on an ephemeral port with a temporary self-signed
   certificate, a random token, and a loopback-only peer policy;
3. waits for the readiness JSON file;
4. runs the Python client with either the temporary CA file or the pinned
   fingerprint;
5. stops the harness and removes temporary files.

No fixed port is used, so the script does not collide with a running Nexora
broker on `8883`.

## Check matrix

| # | Check | What it proves |
|---|---|---|
| 1 | TLS connect and token authentication | TLS 1.2+ handshake, CONNECT encoding, CONNACK `0` |
| 2 | Wildcard SUBSCRIBE at QoS 1 | `nexora/<node>/#` is accepted and granted `1` |
| 3 | Retained state publish and PUBACK | QoS 1 PUBLISH, packet identifier, PUBACK, retained store |
| 4 | PINGREQ and PINGRESP | Keep-alive path |
| 5 | Peer connection with the same node token | More than one session per node with distinct client IDs |
| 6 | `/set` command delivered with id and value | Host-command topic routing and JSON payload integrity |
| 7 | Node `/ack` at QoS 1 | Acknowledgment topic accepted by the broker |
| 8 | Retained state delivered to a late subscriber | Retained replay with the retain flag set |
| 9 | Last will after an abrupt disconnect | LWT published as `offline` after a TCP RST |
| 10 | Retained offline availability for a late subscriber | LWT retained for nodes that connect later |
| 11 | SUBSCRIBE outside the node prefix | SUBACK `0x80`; no cross-node subscription |
| 12 | Publish outside the node prefix | Broker closes the ACL-violating session |
| 13 | Wrong token | CONNACK `4` (bad user name or password) |

## Last verified result

- Date: **2026-12-12**
- Host: macOS, Apple silicon
- Broker: Swift `MQTTBroker` + `MQTTNetworkServer`, TLS, ephemeral port,
  loopback-only peer policy
- Python: 3.14.10 (OpenSSL 3.5.9) and Apple Python 3.9 (LibreSSL pinning path)
- Result: **13 passed, 0 failed**; `ALL CHECKS PASSED`

```text
[PASS] 1. TLS connect and token authentication
[PASS] 2. Wildcard SUBSCRIBE granted at QoS 1
[PASS] 3. Retained state publish and PUBACK
[PASS] 4. PINGREQ and PINGRESP
[PASS] 5. Peer connection with the same node token
[PASS] 6. /set command delivered with id and value
[PASS] 7. Node /ack publish accepted at QoS 1
[PASS] 8. Retained state delivered to a late subscriber
[PASS] 9. Last will (offline) after abrupt disconnect
[PASS] 10. Retained offline availability for a late subscriber
[PASS] 11. SUBSCRIBE outside node prefix returns 0x80
[PASS] 12. Publish outside node prefix closes the session
[PASS] 13. Wrong token rejected with CONNACK 4

Summary: 13 passed, 0 failed in 0.01s
ALL CHECKS PASSED
```

The Swift unit/integration suite is separate: **246 tests, 0 failures**,
including a real loopback `NWListener` CONNACK test.

## Troubleshooting

### `CERTIFICATE_VERIFY_FAILED` with `unable to get local issuer certificate`

Apple's `/usr/bin/python3` uses LibreSSL 2.8. It refuses a self-signed leaf
certificate with `basicConstraints CA:FALSE` even when that certificate is in
the CA file. Nexora's host certificate is such a leaf. Use one of:

- a Python build linked against OpenSSL 3 (Homebrew, python.org, or Conda);
- `--fingerprint` to pin the server certificate instead of using a CA file;
- an explicit `--insecure` only for a throwaway local test.

`Scripts/test-mqtt-client.sh` detects LibreSSL and switches to fingerprint
pinning automatically.

### `Connection refused`

The broker is stopped, the port is wrong, or **This Mac only (localhost)** is
selected and the client is using a LAN address. Start the broker in
**Settings → Home MQTT Broker** and check the status line.

### `CONNACK return code 4`

The username or token is wrong. Provision a new node, or rotate the existing
node token, then copy the new one-time token. The token is not recoverable after
the sheet closes.

### `CONNACK return code 5`

The node is not authorized, or its will topic escapes
`nexora/<nodeID>/`. Use the exact node client ID and keep the last will inside
that prefix.

### ACL disconnect at check 12

This is expected. The broker closes a session that publishes outside
`nexora/<nodeID>/`; check 12 passes when the socket closes without a PUBACK.

## Limits

- The client tests the broker subset only: QoS 0/1, retained, LWT, keep-alive,
  clean sessions, and `+`/`#`. It does not test QoS 2, MQTT 5, persistent
  sessions, WebSocket MQTT, or clustering, because the broker does not
  implement them.
- It is a protocol and integration test, not a hardware test. ESP32/STM32/
  Arduino/Jetson TLS trust, relay wiring, sensors, and 24-hour memory behavior
  still require real hardware.
- It does not configure the app for you. Enabling the broker, adding a node,
  and copying the certificate/token remain explicit user actions.
