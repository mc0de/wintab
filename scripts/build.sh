#!/usr/bin/env bash
# Builds build/WinTab.app. Pass --install to copy it to /Applications and (re)launch.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
APP=build/WinTab.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/WinTab "$APP/Contents/MacOS/WinTab"
cp Resources/Info.plist "$APP/Contents/Info.plist"

KC="$HOME/Library/Keychains/wintab-signing.keychain-db"
if [ -f "$KC" ]; then
    security unlock-keychain -p wintab "$KC"
    codesign --force --keychain "$KC" --sign "WinTab Local Signing" "$APP"
else
    echo "warning: no local signing identity (run scripts/make-cert.sh); signing ad-hoc," \
         "permissions must be re-granted after each rebuild" >&2
    codesign --force --sign - "$APP"
fi
codesign --verify "$APP"
echo "Built $APP"

if [ "${1:-}" = "--install" ]; then
    pkill -x WinTab 2>/dev/null && sleep 0.5 || true
    rm -rf /Applications/WinTab.app
    cp -R "$APP" /Applications/WinTab.app
    open /Applications/WinTab.app
    echo "Installed and launched /Applications/WinTab.app"
fi
