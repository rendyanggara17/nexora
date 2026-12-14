#!/bin/bash
#
# Sample the resident memory of a running Nexora process.
#
# Usage:
#   Scripts/measure-memory.sh [seconds] [interval]
#
# Defaults: 30 seconds, 1 second. Prints min/average/max RSS in MB.

set -euo pipefail

DURATION="${1:-30}"
INTERVAL="${2:-1}"

PID="$(pgrep -f "Nexora.app/Contents/MacOS/Nexora" | head -1 || true)"

if [[ -z "$PID" ]]; then
  echo "error: Nexora is not running. Launch it with: open /Applications/Nexora.app" >&2
  exit 1
fi

echo "Sampling Nexora (PID $PID) for ${DURATION}s every ${INTERVAL}s..."

samples=()
end=$((SECONDS + DURATION))
while (( SECONDS < end )); do
  rss="$(ps -o rss= -p "$PID" | tr -d ' ')"
  [[ -n "$rss" ]] || break
  samples+=("$rss")
  sleep "$INTERVAL"
done

if (( ${#samples[@]} == 0 )); then
  echo "error: no samples collected." >&2
  exit 1
fi

printf '%s\n' "${samples[@]}" | awk '
  { sum += $1; count += 1; if (count == 1 || $1 < min) min = $1; if ($1 > max) max = $1 }
  END {
    printf "RSS min:  %.1f MB\n", min / 1024
    printf "RSS avg:  %.1f MB\n", sum / count / 1024
    printf "RSS max:  %.1f MB\n", max / 1024
  }
'

# RSS includes shared framework pages. macOS Activity Monitor reports the
# physical footprint, which is the fair comparison against other apps.
if command -v footprint >/dev/null 2>&1; then
  FP_OUTPUT="$(footprint -p "$PID" 2>/dev/null || true)"
  FP_CURRENT="$(printf '%s\n' "$FP_OUTPUT" | awk -F': ' '/phys_footprint:/ && !/peak/ {print $2; exit}')"
  FP_PEAK="$(printf '%s\n' "$FP_OUTPUT" | awk -F': ' '/phys_footprint_peak:/ {print $2; exit}')"

  if [[ -n "$FP_CURRENT" ]]; then
    echo "Footprint (Activity Monitor memory): ${FP_CURRENT}"
  fi
  if [[ -n "$FP_PEAK" ]]; then
    echo "Footprint peak: ${FP_PEAK}"
  fi
fi
