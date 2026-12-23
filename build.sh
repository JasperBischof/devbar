#!/bin/bash
# Builds DevBar.app. With --install it also replaces /Applications/DevBar.app and opens it.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
app=build/DevBar.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp .build/release/DevBar "$app/Contents/MacOS/DevBar"
cp Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"

if [[ "${1:-}" == "--install" ]]; then
    # A plain kill leaves the servers running; the new version picks them up again.
    pkill -x DevBar && sleep 1 || true
    rm -rf /Applications/DevBar.app
    cp -R "$app" /Applications/DevBar.app
    open /Applications/DevBar.app
    echo "Installed /Applications/DevBar.app"
else
    echo "Built $app"
fi
