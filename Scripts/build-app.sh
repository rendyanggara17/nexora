#!/bin/bash
#
# Build Nexora into a standalone Nexora.app and install it outside Xcode.
#
# Usage:
#   Scripts/build-app.sh                 # Release build, install to /Applications (or ~/Applications)
#   DEST=~/Desktop/Nexora.app Scripts/build-app.sh
#
# The build prefers xcodebuild when a full Xcode is selected, and falls back to
# plain swiftc (Command Line Tools only). No Xcode project needs to be open.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

APP_NAME="Nexora"
BUNDLE_ID="com.nexora.app"
MIN_MACOS="14.0"
ENTITLEMENTS="$ROOT/Config/Nexora.entitlements"
BASE_INFO_PLIST="$ROOT/Config/Info.plist"

# --- pick install destination -------------------------------------------------
if [[ -n "${DEST:-}" ]]; then
  APP_PATH="$DEST"
elif [[ -w /Applications ]]; then
  APP_PATH="/Applications/$APP_NAME.app"
else
  mkdir -p "$HOME/Applications"
  APP_PATH="$HOME/Applications/$APP_NAME.app"
fi

# --- version from CHANGELOG ---------------------------------------------------
VERSION="$(grep -m1 '^## \[' "$ROOT/CHANGELOG.md" | sed -E 's/^## \[([^]]+)\].*/\1/')"
VERSION="${VERSION:-0.0.0}"

# Build in a scratch dir. Avoid the project folder when it lives in a
# File Provider directory (Desktop/Documents under iCloud), because FinderInfo
# xattrs re-added there make codesign reject the bundle.
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/nexora-build.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

echo "==> Nexora $VERSION"
echo "==> Staging: $STAGE"

# --- compile ------------------------------------------------------------------
# Prefer a full Xcode even when xcode-select still points at Command Line Tools.
if ! xcodebuild -version >/dev/null 2>&1 &&
   [[ -d /Applications/Xcode.app/Contents/Developer ]]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi

if xcodebuild -version >/dev/null 2>&1; then
  echo "==> Building with xcodebuild (full Xcode)"
  xcodebuild \
    -project "$ROOT/Nexora.xcodeproj" \
    -scheme "$APP_NAME" \
    -configuration Release \
    -destination "platform=macOS" \
    -derivedDataPath "$STAGE/DerivedData" \
    build
  BUILT_APP="$STAGE/DerivedData/Build/Products/Release/$APP_NAME.app"
  [[ -d "$BUILT_APP" ]] || { echo "error: xcodebuild produced no app" >&2; exit 1; }
  ditto --norsrc "$BUILT_APP" "$STAGE/$APP_NAME.app"
else
  echo "==> xcodebuild unavailable, building with swiftc"
  SDK="$(xcrun --show-sdk-path)"
  mkdir -p "$STAGE/$APP_NAME.app/Contents/MacOS" "$STAGE/$APP_NAME.app/Contents/Resources"

  # Compile a single module. Keep the project's Swift 5 language mode and
  # minimal strict concurrency, matching the Xcode target settings.
  # shellcheck disable=SC2046
  swiftc \
    -sdk "$SDK" \
    -target "arm64-apple-macos$MIN_MACOS" \
    -swift-version 5 \
    -strict-concurrency=minimal \
    -parse-as-library \
    -O -whole-module-optimization \
    $(find "$ROOT/Nexora" -name '*.swift' | sort) \
    -o "$STAGE/$APP_NAME.app/Contents/MacOS/$APP_NAME"

  # Synthesize the Info.plist keys Xcode would normally generate, keeping the
  # project-specific keys (ATS, Bonjour, Local Network usage) from Config.
  PLIST="$STAGE/$APP_NAME.app/Contents/Info.plist"
  cp "$BASE_INFO_PLIST" "$PLIST"
  PB=/usr/libexec/PlistBuddy
  $PB -c "Add :CFBundleDevelopmentRegion string en" "$PLIST"
  $PB -c "Add :CFBundleExecutable string $APP_NAME" "$PLIST"
  $PB -c "Add :CFBundleIdentifier string $BUNDLE_ID" "$PLIST"
  $PB -c "Add :CFBundleInfoDictionaryVersion string 6.0" "$PLIST"
  $PB -c "Add :CFBundleName string $APP_NAME" "$PLIST"
  $PB -c "Add :CFBundlePackageType string APPL" "$PLIST"
  $PB -c "Add :CFBundleShortVersionString string $VERSION" "$PLIST"
  $PB -c "Add :CFBundleVersion string 1" "$PLIST"
  $PB -c "Add :LSMinimumSystemVersion string $MIN_MACOS" "$PLIST"
  $PB -c "Add :LSApplicationCategoryType string public.app-category.productivity" "$PLIST"
  $PB -c "Add :NSHighResolutionCapable bool true" "$PLIST"
  $PB -c "Add :NSPrincipalClass string NSApplication" "$PLIST"
fi

# --- install + sign -----------------------------------------------------------
echo "==> Installing to $APP_PATH"
mkdir -p "$(dirname "$APP_PATH")"
rm -rf "$APP_PATH"
ditto --norsrc "$STAGE/$APP_NAME.app" "$APP_PATH"

# Keep the bundle version in step with CHANGELOG even if the Xcode project
# settings lag behind.
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP_PATH/Contents/Info.plist"

# The asset catalog is compiled by xcodebuild, but the swiftc fallback does not
# compile Assets.xcassets. Ship the .icns as well so the icon works in both
# build paths.
ICON_SRC="$ROOT/Nexora/Resources/AppIcon.icns"
if [[ -f "$ICON_SRC" ]]; then
  mkdir -p "$APP_PATH/Contents/Resources"
  cp "$ICON_SRC" "$APP_PATH/Contents/Resources/AppIcon.icns"
  PB=/usr/libexec/PlistBuddy
  if ! "$PB" -c "Print :CFBundleIconFile" "$APP_PATH/Contents/Info.plist" >/dev/null 2>&1; then
    "$PB" -c "Add :CFBundleIconFile string AppIcon" "$APP_PATH/Contents/Info.plist"
  fi
fi

# File Provider may re-add FinderInfo; strip xattrs before signing.
xattr -cr "$APP_PATH"
codesign --force --sign - --entitlements "$ENTITLEMENTS" "$APP_PATH"
codesign --verify --deep --strict "$APP_PATH"

echo "==> Built and signed: $APP_PATH"
echo "==> Launch with: open \"$APP_PATH\""
