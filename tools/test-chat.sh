#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
source tools/clt-fix.sh
swiftc -swift-version 5 "${CLT_FLAGS[@]+"${CLT_FLAGS[@]}"}" Sources/XShot/ChatFormatter.swift Tests/ChatFormatterTests.swift -o build/test-chat
build/test-chat
