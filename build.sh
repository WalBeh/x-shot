#!/bin/bash
# Build x-shot. Every step is its own command and only touches what it says.
#
#   ./build.sh                  build build/x-shot.app for this Mac (nothing else is touched)
#   ./build.sh run              start build/x-shot.app from the build folder (to try it out)
#   ./build.sh install          copy build/x-shot.app to /Applications (asks first)
#   ./build.sh dist             universal build (Apple silicon + Intel) zipped to build/x-shot.zip
#   ./build.sh release vX.Y.Z   universal build + zip, then (asks first) git tag, push, GitHub release
#
# Add -y to skip the questions.
set -euo pipefail
cd "$(dirname "$0")"

MIN_MACOS=14.0   # oldest supported macOS (ScreenCaptureKit screenshots)
APP=build/x-shot.app
BIN="$APP/Contents/MacOS/x-shot"

YES=0
ARGS=()
for a in "$@"; do
    if [[ "$a" == "-y" || "$a" == "--yes" ]]; then YES=1; else ARGS+=("$a"); fi
done
MODE="${ARGS[0]:-build}"
VERSION="${ARGS[1]:-}"
if [[ "$MODE" != "release" && -n "$VERSION" ]]; then
    echo "unexpected argument: $VERSION (only 'release' takes a version)"; exit 1
fi

confirm() { # $1 = question
    [[ $YES == 1 ]] && return 0
    read -r -p "$1 [y/N] " answer
    [[ "$answer" == [yY]* ]] || { echo "Stopped, nothing changed."; exit 1; }
}

build() { # $1 = "native" | "universal"
    rm -rf "$APP"
    mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

    local flags=(-O -swift-version 5 -module-name XShot)
    source tools/clt-fix.sh
    flags+=(${CLT_FLAGS[@]+"${CLT_FLAGS[@]}"})

    # Apple's on-device model (macOS 26+): weak-linked so the app still launches on older macOS.
    local sdk
    sdk="$(xcrun --show-sdk-path)"
    if [[ -d "$sdk/System/Library/Frameworks/FoundationModels.framework" ]]; then
        flags+=(-Xlinker -weak_framework -Xlinker FoundationModels)
        echo "SDK $(xcrun --show-sdk-version): on-device AI naming included"
    else
        echo "SDK $(xcrun --show-sdk-version): no FoundationModels - building without AI naming"
    fi

    if [[ "$1" == "universal" ]]; then
        for arch in arm64 x86_64; do
            swiftc "${flags[@]}" -target "$arch-apple-macosx$MIN_MACOS" Sources/XShot/*.swift -o "build/x-shot-$arch"
        done
        lipo -create build/x-shot-arm64 build/x-shot-x86_64 -output "$BIN"
        rm build/x-shot-arm64 build/x-shot-x86_64
    else
        swiftc "${flags[@]}" -target "$(uname -m)-apple-macosx$MIN_MACOS" Sources/XShot/*.swift -o "$BIN"
    fi

    cp Resources/Info.plist "$APP/Contents/Info.plist"
    cp Resources/AppIcon.icns "$APP/Contents/Resources/"
    cp -R Resources/en.lproj Resources/de.lproj "$APP/Contents/Resources/"
    /usr/libexec/PlistBuddy -c "Set :LSMinimumSystemVersion $MIN_MACOS" "$APP/Contents/Info.plist"
    if [[ -n "$VERSION" ]]; then
        /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString ${VERSION#v}" "$APP/Contents/Info.plist"
        /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $(git rev-list --count HEAD)" "$APP/Contents/Info.plist"
    fi

    # A stable signing identity keeps the screen-recording permission across rebuilds
    # (ad-hoc signatures change with every build, so macOS treats each build as a new app).
    # Uses SIGN_ID, else the local "x-shot Local Signing" identity if present, else ad-hoc.
    # Hardened runtime on; the only entitlement is sending Apple Events (browser tab address).
    local sign_id="${SIGN_ID:-}"
    if [[ -z "$sign_id" ]] && security find-identity -p codesigning | grep -q '"x-shot Local Signing"'; then
        sign_id="x-shot Local Signing"
    fi
    # A release must keep the same certificate, or every user loses the screen-recording permission.
    if [[ "$MODE" == "release" && -z "$sign_id" ]]; then
        echo "release needs a stable signing identity (SIGN_ID or 'x-shot Local Signing'; keychain locked?)"; exit 1
    fi
    codesign --force --options runtime --entitlements Resources/x-shot.entitlements \
        --sign "${sign_id:--}" --identifier dev.xshot.app "$APP"
    echo "Signed with: ${sign_id:-ad-hoc} (hardened runtime)"
    echo "Built $APP ($(lipo -archs "$BIN"))"
}

zip_app() { # $1 = zip path
    rm -f "$1"
    ditto -c -k --norsrc --noextattr --noqtn --keepParent "$APP" "$1"
    echo "Packaged $1"
}

need_build() {
    [[ -d "$APP" ]] || { echo "No $APP yet - run ./build.sh first."; exit 1; }
}

case "$MODE" in
build)
    build native
    echo "Next: ./build.sh run   (try it)   or   ./build.sh install   (copy to /Applications)"
    ;;
run)
    need_build
    if pgrep -x x-shot >/dev/null; then
        echo "x-shot is already running - quit it from the menu bar first (only one can own ⌃6)."
        exit 1
    fi
    open "$APP"
    echo "Started $APP"
    ;;
install)
    need_build
    running=""
    pgrep -x x-shot >/dev/null && running="quit the running x-shot, "
    confirm "This will ${running}replace /Applications/x-shot.app with $APP. Continue?"
    if [[ -n "$running" ]]; then
        pkill -x x-shot || true
        sleep 1
    fi
    rm -rf /Applications/x-shot.app
    ditto "$APP" /Applications/x-shot.app
    echo "Installed /Applications/x-shot.app - start it with: open /Applications/x-shot.app"
    ;;
dist)
    build universal
    zip_app build/x-shot.zip
    ;;
release)
    [[ "$VERSION" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { echo "usage: ./build.sh release v1.2.3"; exit 1; }
    [[ -z "$(git status --porcelain)" ]] || { echo "working tree not clean - commit first"; exit 1; }
    git rev-parse -q --verify "refs/tags/$VERSION" >/dev/null && { echo "tag $VERSION exists"; exit 1; }
    git fetch -q origin
    git merge-base --is-ancestor HEAD origin/main || { echo "HEAD is not on origin/main - push it first"; exit 1; }
    build universal
    ZIP="build/x-shot-$VERSION-macos-universal.zip"
    zip_app "$ZIP"
    confirm "This will create tag $VERSION, push it to origin and publish a GitHub release with $ZIP. Continue?"
    git tag -a "$VERSION" -m "x-shot $VERSION"
    git push origin "$VERSION"
    gh release create "$VERSION" "$ZIP" --title "x-shot $VERSION" --generate-notes
    echo "Released $VERSION"
    ;;
*)
    sed -n '2,10p' "$0" | sed 's/^# \{0,1\}//'
    exit 1
    ;;
esac
