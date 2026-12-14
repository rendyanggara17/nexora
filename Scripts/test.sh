#!/bin/bash
#
# Run the Nexora unit test suite without opening Xcode.
#
# Usage:
#   Scripts/test.sh            # full suite
#   Scripts/test.sh Notes      # -only-testing filter (substring match)

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

if ! xcodebuild -version >/dev/null 2>&1; then
  if [[ -d /Applications/Xcode.app/Contents/Developer ]]; then
    export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  else
    echo "error: xcodebuild needs a full Xcode installation." >&2
    exit 1
  fi
fi

FILTER="${1:-}"
DERIVED="${DERIVED_DATA:-${TMPDIR:-/tmp}/nexora-tests}"
ARGS=(
  -project Nexora.xcodeproj
  -scheme Nexora
  -configuration Debug
  -destination "platform=macOS"
  -derivedDataPath "$DERIVED"
  test
)

if [[ -n "$FILTER" ]]; then
  ARGS+=("-only-testing:NexoraTests/$FILTER")
fi

xcodebuild "${ARGS[@]}"
