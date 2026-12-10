#!/bin/bash
# Renders tools/make-icon.swift into Resources/AppIcon.icns (only needed when the icon design changes).
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
source tools/clt-fix.sh
swiftc ${CLT_FLAGS[@]+"${CLT_FLAGS[@]}"} tools/make-icon.swift -o build/make-icon
rm -rf build/AppIcon.iconset
build/make-icon build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
echo "Wrote Resources/AppIcon.icns"
