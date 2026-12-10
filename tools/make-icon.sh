#!/bin/bash
# Renders tools/make-icon.swift into Resources/AppIcon.icns (only needed when the icon design changes).
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
flags=()
stale=/Library/Developer/CommandLineTools/usr/include/swift/module.modulemap
if [[ -f "$stale" && -f "${stale%/*}/bridging.modulemap" ]]; then
    sed "s|@EMPTY@|$PWD/tools/empty.modulemap|" tools/clt-fix.yaml.in > build/clt-fix.yaml
    flags+=(-vfsoverlay "$PWD/build/clt-fix.yaml")
fi
swiftc ${flags[@]+"${flags[@]}"} tools/make-icon.swift -o build/make-icon
rm -rf build/AppIcon.iconset
build/make-icon build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
echo "Wrote Resources/AppIcon.icns"
