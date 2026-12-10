#!/bin/bash
# Builds Snapper5000.app (in build/) from Sources/. Needs Xcode's command line tools.
#   ./build.sh             build it
#   ./build.sh --install   build it, put it in /Applications (quitting the running copy) and open it
#   ./build.sh --test      build it and run the self-test (writes build/selftest.png and build/uitest-*.png)
set -euo pipefail
cd "$(dirname "$0")"
APP="build/Snapper5000.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/icon.iconset
xcrun swiftc -O -swift-version 5 -target arm64-apple-macos14.0 Sources/*.swift -o "$APP/Contents/MacOS/Snapper5000"
cp Info.plist "$APP/Contents/Info.plist"

# the icon: drawn once, then every size macOS wants
if [ ! -f build/AppIcon.icns ] || [ MakeIcon.swift -nt build/AppIcon.icns ]; then
  xcrun swift MakeIcon.swift build/icon-1024.png
  for s in 16 32 128 256 512; do
    sips -z $s $s build/icon-1024.png --out build/icon.iconset/icon_${s}x${s}.png >/dev/null
    sips -z $((s * 2)) $((s * 2)) build/icon-1024.png --out build/icon.iconset/icon_${s}x${s}@2x.png >/dev/null
  done
  iconutil -c icns build/icon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Signed with your Apple Development certificate if there is one, so macOS remembers the screen-recording
# permission from one build to the next; otherwise signed just for this Mac (it asks again after a rebuild).
IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ {print $2; exit}')"
codesign --force --sign "${IDENTITY:--}" "$APP" >/dev/null 2>&1
echo "Built $PWD/$APP (signed: $([ -n "$IDENTITY" ] && echo "your Apple Development certificate" || echo "just for this Mac"))"

case "${1:-}" in
  --test)
    "$APP/Contents/MacOS/Snapper5000" --selftest build/selftest.png
    "$APP/Contents/MacOS/Snapper5000" --uitest build/uitest
    ;;
  --install)
    DEST=/Applications
    [ -w "$DEST" ] || DEST=~/Applications
    mkdir -p "$DEST"
    osascript -e 'tell application id "local.snapper5000" to quit' >/dev/null 2>&1 || true
    pkill -x Snapper5000 2>/dev/null || true
    rm -rf "$DEST/Snapper5000.app"
    cp -R "$APP" "$DEST/"
    echo "Installed $DEST/Snapper5000.app"
    open "$DEST/Snapper5000.app"
    ;;
esac
