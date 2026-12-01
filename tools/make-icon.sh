#!/bin/bash
# Rebuilds AppIcon.icns from tools/make-icon.swift. Needed only when the icon drawing changes.
set -euo pipefail
cd "$(dirname "$0")/.."
WORK="$(mktemp -d "${TMPDIR:-/tmp}/desktop-icons-icon.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT
swiftc -O ${SWIFT_MODULE_CACHE:+-module-cache-path "$SWIFT_MODULE_CACHE"} tools/make-icon.swift -o "$WORK/make-icon"
"$WORK/make-icon" AppIcon.icns
echo "wrote: $(pwd)/AppIcon.icns"
