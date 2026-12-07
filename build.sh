#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-only
# Builds "NF Desktop.app" into ./build from the Swift sources. No Xcode project needed.
#   ./build.sh            build only
#   ./build.sh install    build, then copy the app to ~/Applications (the copy to open and to start at login)
set -euo pipefail
cd "$(dirname "$0")"
APP="build/NF Desktop.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp Info.plist "$APP/Contents/Info.plist"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
# Built for the kind of Mac it is built on (Apple silicon or Intel). ARCH=x86_64 or ARCH=arm64 overrides that.
swiftc -swift-version 5 -O -target "${ARCH:-$(uname -m)}-apple-macos14.0" ${SWIFT_MODULE_CACHE:+-module-cache-path "$SWIFT_MODULE_CACHE"} \
    -framework AppKit -framework Quartz -framework QuickLookThumbnailing -framework ServiceManagement \
    Sources/*.swift -o "$APP/Contents/MacOS/NF Desktop"
# Signed for this Mac only ("ad hoc"): enough to run what you built yourself, not a developer signature.
codesign --force -s - "$APP"
echo "built: $(pwd)/$APP"
if [ "${1:-}" = "install" ]; then
    DEST="$HOME/Applications/NF Desktop.app"
    mkdir -p "$HOME/Applications"
    rm -rf "$DEST"
    ditto "$APP" "$DEST"
    echo "installed: $DEST"
fi
