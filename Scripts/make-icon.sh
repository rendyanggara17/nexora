#!/bin/bash
#
# Regenerate Nexora's app icon (asset catalog + AppIcon.icns fallback).
#
# Usage:
#   Scripts/make-icon.sh
#
# The artwork is drawn by Scripts/render-app-icon.swift. Edit that file to
# change the design, then run this script and rebuild the app.
#
# To use your own artwork instead, replace the ten icon_*.png files in
# Nexora/Resources/Assets.xcassets/AppIcon.appiconset/ with the same sizes and
# filenames, then run the iconutil step below (or just re-run this script after
# swapping the renderer's input).

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APPSET="$ROOT/Nexora/Resources/Assets.xcassets/AppIcon.appiconset"
ICNS="$ROOT/Nexora/Resources/AppIcon.icns"

STAGE="$(mktemp -d "${TMPDIR:-/tmp}/nexora-icon.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

swift "$ROOT/Scripts/render-app-icon.swift" "$APPSET"

ICONSET="$STAGE/AppIcon.iconset"
mkdir -p "$ICONSET"
cp "$APPSET"/icon_*.png "$ICONSET"/

iconutil -c icns "$ICONSET" -o "$ICNS"

echo "==> Updated $APPSET"
echo "==> Wrote $ICNS"
