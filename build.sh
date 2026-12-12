#!/bin/zsh
# Builds Drag and installs it to /Applications.
#   ./build.sh            build, self-test, install, restart
#   ./build.sh --no-install   build only
# Builds in $TMPDIR because the external drive (ExFAT) breaks code signing.
set -e
cd "$(dirname "$0")"
export SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk
STAGE="${TMPDIR:-/tmp}/drag-build"
APP="$STAGE/Drag.app"
rm -rf "$STAGE"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$STAGE/icon"

swiftc -O -swift-version 5 -target arm64-apple-macos14.0 $(find Sources -name '*.swift' ! -name '._*' | sort) -o "$APP/Contents/MacOS/Drag"

swiftc -swift-version 5 Tools/MakeIcon.swift -o "$STAGE/makeicon"
"$STAGE/makeicon" "$STAGE/icon/icon1024.png"
ICONSET="$STAGE/icon/AppIcon.iconset"; mkdir -p "$ICONSET"
for s in 16 32 128 256 512; do
  sips -z $s $s "$STAGE/icon/icon1024.png" --out "$ICONSET/icon_${s}x${s}.png" >/dev/null
  sips -z $((s*2)) $((s*2)) "$STAGE/icon/icon1024.png" --out "$ICONSET/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"
cp Info.plist "$APP/Contents/"
xattr -cr "$APP"
codesign --force --sign - -r='designated => identifier "com.momen.drag"' "$APP"

if [ "$1" = "--no-install" ]; then echo "Built $APP"; exit 0; fi

echo "Self-test…"
"$APP/Contents/MacOS/Drag" --selftest "$STAGE/selftest" | tail -3

pkill -x Drag 2>/dev/null || true
sleep 0.5
DEST=/Applications/Drag.app
rm -rf "$DEST"
ditto --norsrc "$APP" "$DEST"
codesign --verify "$DEST"
open "$DEST"
echo "Installed to $DEST"
