#!/bin/bash
#
# End-to-end test: external Python MQTT client against the real Swift broker.
#
# The Nexora app and its XCTest host run inside App Sandbox, which forbids
# spawning Python. This script compiles a tiny unsandboxed harness from the
# same MQTT/TLS sources, starts it on loopback with a temporary self-signed
# certificate, and runs Scripts/mqtt-test-client/mqtt_test_client.py against it.
#
# Usage:
#   Scripts/test-mqtt-client.sh
#   Scripts/test-mqtt-client.sh --verbose
#   KEEP=1 Scripts/test-mqtt-client.sh   # keep temp files for inspection
#
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if ! xcrun --find swiftc >/dev/null 2>&1; then
  if [[ -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  else
    echo "error: swiftc needs a full Xcode installation." >&2
    exit 1
  fi
fi

PYTHON="${PYTHON:-}"
if [[ -z "$PYTHON" ]]; then
  PYTHON="$(command -v python3 || true)"
fi
if [[ -z "$PYTHON" || ! -x "$PYTHON" ]]; then
  PYTHON="/usr/bin/python3"
fi
if [[ ! -x "$PYTHON" ]]; then
  echo "error: Python 3 is required to run the test client." >&2
  exit 1
fi

NODE_ID="${MQTT_TEST_NODE_ID:-esp32-e2e}"
TOKEN="${MQTT_TEST_TOKEN:-nexora-e2e-$(uuidgen | tr '[:upper:]' '[:lower:]')}"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/nexora-mqtt-e2e.XXXXXX")"
HOST_PID=""

cleanup() {
  local status=$?
  if [[ -n "$HOST_PID" ]] && kill -0 "$HOST_PID" >/dev/null 2>&1; then
    kill "$HOST_PID" >/dev/null 2>&1 || true
    wait "$HOST_PID" 2>/dev/null || true
  fi
  if [[ "${KEEP:-0}" != "1" ]]; then
    rm -rf "$TMP"
  else
    echo "info: kept temporary files in $TMP" >&2
  fi
  exit "$status"
}
trap cleanup EXIT INT TERM

HOST_BIN="$TMP/MQTTTestHost"
SOURCES=(
  "Nexora/Core/Logging/Logging.swift"
  "Nexora/Integrations/LAN/LANAddressUtilities.swift"
  "Nexora/Integrations/LAN/X509CertificateGenerator.swift"
  "Nexora/Integrations/MQTT/MQTTPacket.swift"
  "Nexora/Integrations/MQTT/MQTTBroker.swift"
  "Nexora/Integrations/MQTT/MQTTNetworkServer.swift"
  "Scripts/mqtt-test-client/MQTTTestHost.swift"
)

echo "Compiling Swift broker harness..."
xcrun swiftc -O -parse-as-library -o "$HOST_BIN" "${SOURCES[@]}"

"$HOST_BIN" \
  --node-id "$NODE_ID" \
  --token "$TOKEN" \
  --ca-out "$TMP/nexora-ca.pem" \
  --ready-file "$TMP/ready.json" \
  >"$TMP/host.log" 2>&1 &
HOST_PID=$!

for _ in $(seq 1 100); do
  [[ -f "$TMP/ready.json" ]] && break
  if ! kill -0 "$HOST_PID" >/dev/null 2>&1; then
    echo "error: broker harness exited during startup." >&2
    cat "$TMP/host.log" >&2
    exit 1
  fi
  sleep 0.1
done

if [[ ! -f "$TMP/ready.json" ]]; then
  echo "error: broker harness did not become ready." >&2
  cat "$TMP/host.log" >&2
  exit 1
fi

PORT="$("$PYTHON" - "$TMP/ready.json" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(json.load(handle)["port"])
PY
)"
FINGERPRINT="$("$PYTHON" - "$TMP/ready.json" <<'PY'
import json
import sys
with open(sys.argv[1], "r", encoding="utf-8") as handle:
    print(json.load(handle)["fingerprint"])
PY
)"

# Apple's /usr/bin/python3 links LibreSSL 2.8, which refuses a self-signed leaf
# with basicConstraints CA:FALSE as a trust anchor. Modern OpenSSL 3 accepts it.
# Fall back to explicit SHA-256 pinning so the harness works with either one.
TLS_MODE="$("$PYTHON" - <<'PY'
import ssl
print("fingerprint" if ssl.OPENSSL_VERSION.startswith("LibreSSL") else "ca")
PY
)"
TLS_ARGS=(--ca "$TMP/nexora-ca.pem")
if [[ "$TLS_MODE" == "fingerprint" ]]; then
  TLS_ARGS=(--fingerprint "$FINGERPRINT")
  echo "note: this Python uses LibreSSL; verifying the broker by pinned fingerprint."
fi

echo "Broker ready on 127.0.0.1:$PORT (TLS, node $NODE_ID)"
echo ""

set +e
"$PYTHON" "Scripts/mqtt-test-client/mqtt_test_client.py" \
  --host 127.0.0.1 \
  --port "$PORT" \
  "${TLS_ARGS[@]}" \
  --node-id "$NODE_ID" \
  --token "$TOKEN" \
  --json-out "$TMP/result.json" \
  "$@"
STATUS=$?
set -e

if [[ -s "$TMP/host.log" && "${KEEP:-0}" == "1" ]]; then
  echo ""
  echo "Broker harness log:"
  cat "$TMP/host.log"
fi

exit "$STATUS"
