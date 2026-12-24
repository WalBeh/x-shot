#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
source tools/clt-fix.sh
sources=()
for file in Sources/XShot/*.swift; do
    [[ "$file" == */main.swift ]] || sources+=("$file")
done
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" "${CLT_FLAGS[@]+"${CLT_FLAGS[@]}"}" "${sources[@]}" Tests/EditorTests.swift -o build/test-editor
build/test-editor "$@"
