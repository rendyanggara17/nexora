#!/bin/bash
#
# Create a Desktop shortcut (Finder alias) to the installed Nexora.app.
#
# Usage:
#   Scripts/make-shortcut.sh [path-to-Nexora.app]
#
# Default app path is /Applications/Nexora.app, falling back to
# ~/Applications/Nexora.app.

set -euo pipefail

if [[ $# -ge 1 ]]; then
  APP="$1"
elif [[ -d "/Applications/Nexora.app" ]]; then
  APP="/Applications/Nexora.app"
else
  APP="$HOME/Applications/Nexora.app"
fi

if [[ ! -d "$APP" ]]; then
  echo "error: $APP not found. Run Scripts/build-app.sh first." >&2
  exit 1
fi

DESKTOP="$HOME/Desktop"
ALIAS="$DESKTOP/Nexora"

if [[ -e "$ALIAS" || -L "$ALIAS" ]]; then
  echo "==> Shortcut already exists: $ALIAS"
  exit 0
fi

# Finder alias keeps a real macOS shortcut (moves with the target app).
osascript <<EOF
tell application "Finder"
    make alias file to POSIX file "$APP" at POSIX file "$DESKTOP"
end tell
EOF

echo "==> Desktop shortcut created: $ALIAS"
