#!/bin/bash
# Build x-shot.app.  Usage: ./build.sh [install | dist | release vX.Y.Z]
#   install         -> copies the app to /Applications and starts it
#   dist            -> universal (Apple silicon + Intel) build, zipped to build/x-shot.zip for other Macs
#   release vX.Y.Z  -> universal build, git tag, GitHub release with the zip (needs gh, clean tree)
set -euo pipefail
cd "$(dirname "$0")"

MIN_MACOS=14.0   # oldest supported macOS (ScreenCaptureKit screenshots)
MODE="${1:-}"
VERSION=""
if [[ "$MODE" == "release" ]]; then
    VERSION="${2:-}"
    [[ "$VERSION" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "usage: ./build.sh release v1.2.3"; exit 1; }
    [[ -z "$(git status --porcelain)" ]] || { echo "working tree not clean - commit first"; exit 1; }
    git rev-parse -q --verify "refs/tags/$VERSION" >/dev/null && { echo "tag $VERSION exists"; exit 1; }
fi
APP=build/x-shot.app
BIN="$APP/Contents/MacOS/x-shot"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

FLAGS=(-O -swift-version 5 -module-name XShot)

# Some Command Line Tools installs ship a stale duplicate of the SwiftBridging
# modulemap ("redefinition of module 'SwiftBridging'"). Mask it via a VFS overlay.
STALE=/Library/Developer/CommandLineTools/usr/include/swift/module.modulemap
if [[ -f "$STALE" && -f "${STALE%/*}/bridging.modulemap" ]]; then
    sed "s|@EMPTY@|$PWD/tools/empty.modulemap|" tools/clt-fix.yaml.in > build/clt-fix.yaml
    FLAGS+=(-vfsoverlay "$PWD/build/clt-fix.yaml")
fi

# Apple's on-device model (macOS 26+): weak-linked so the app still launches on older macOS.
SDK="$(xcrun --show-sdk-path)"
if [[ -d "$SDK/System/Library/Frameworks/FoundationModels.framework" ]]; then
    FLAGS+=(-Xlinker -weak_framework -Xlinker FoundationModels)
    echo "SDK $(xcrun --show-sdk-version): on-device AI naming included"
else
    echo "SDK $(xcrun --show-sdk-version): no FoundationModels - building without AI naming"
fi

build_arch() { # $1 = arch, $2 = output
    swiftc "${FLAGS[@]}" -target "$1-apple-macosx$MIN_MACOS" Sources/XShot/*.swift -o "$2"
}

if [[ "$MODE" == "dist" || "$MODE" == "release" ]]; then
    build_arch arm64 build/x-shot-arm64
    build_arch x86_64 build/x-shot-x86_64
    lipo -create build/x-shot-arm64 build/x-shot-x86_64 -output "$BIN"
    rm build/x-shot-arm64 build/x-shot-x86_64
else
    build_arch "$(uname -m)" "$BIN"
fi

cp Resources/Info.plist "$APP/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :LSMinimumSystemVersion $MIN_MACOS" "$APP/Contents/Info.plist"
if [[ -n "$VERSION" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION#v}" "$APP/Contents/Info.plist"
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(git rev-list --count HEAD)" "$APP/Contents/Info.plist"
fi
# A stable signing identity keeps the screen-recording permission across rebuilds
# (ad-hoc signatures change with every build, so macOS treats each build as a new app).
# Uses SIGN_ID, else the local "x-shot Local Signing" identity if present, else ad-hoc.
if [[ -z "${SIGN_ID:-}" ]] && security find-identity -p codesigning | grep -q '"x-shot Local Signing"'; then
    SIGN_ID="x-shot Local Signing"
fi
codesign --force --sign "${SIGN_ID:--}" --identifier dev.xshot.app "$APP"
echo "Signed with: ${SIGN_ID:-ad-hoc}"
echo "Built $APP ($(lipo -archs "$BIN"))"

case "$MODE" in
install)
    pkill -x x-shot 2>/dev/null || true
    sleep 1
    rm -rf /Applications/x-shot.app
    ditto "$APP" /Applications/x-shot.app
    open /Applications/x-shot.app
    echo "Installed /Applications/x-shot.app"
    ;;
dist)
    rm -f build/x-shot.zip
    ditto -c -k --norsrc --noextattr --noqtn --keepParent "$APP" build/x-shot.zip
    echo "Packaged build/x-shot.zip"
    ;;
release)
    ZIP="build/x-shot-$VERSION-macos-universal.zip"
    rm -f "$ZIP"
    ditto -c -k --norsrc --noextattr --noqtn --keepParent "$APP" "$ZIP"
    git tag -a "$VERSION" -m "x-shot $VERSION"
    git push origin "$VERSION"
    gh release create "$VERSION" "$ZIP" --title "x-shot $VERSION" --generate-notes
    echo "Released $VERSION"
    ;;
esac
