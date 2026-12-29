#!/bin/bash
# Build a local arm64 macOS app without network access or a developer account.
set -euo pipefail
cd "$(dirname "$0")"
mode="${1:-build}"
case "$mode" in build|test|release) ;; *) echo 'Usage: ./build.sh [build|test|release]' >&2; exit 2;; esac
mkdir -p .build
work="$(mktemp -d "$PWD/.build/job.XXXXXXXX")"
flags=(-swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path "$PWD/.build/modules" -file-prefix-map "$PWD=.")
# Some Command Line Tools installations contain two SwiftBridging maps.
# Resolve the duplicate for this invocation without changing the SDK.
maps="$(xcode-select -p)/usr/include/swift"
if [[ -f "$maps/bridging.modulemap" && -f "$maps/module.modulemap" ]] &&
   grep -q 'module SwiftBridging' "$maps/module.modulemap" && grep -q 'module SwiftBridging' "$maps/bridging.modulemap"; then
    touch "$work/empty"
    printf '{"version":0,"roots":[{"type":"file","name":"%s/module.modulemap","external-contents":"%s/empty"}]}\n' "$maps" "$work" > "$work/map.json"
    flags+=(-vfsoverlay "$work/map.json" -Xcc -ivfsoverlay -Xcc "$work/map.json")
fi
if [[ "$mode" == test || "$mode" == release ]]; then
    xcrun swiftc "${flags[@]}" Sources/Segments.swift Tests/SegmentsTests.swift -o "$work/tests"
    "$work/tests"
    xcrun swiftc "${flags[@]}" Sources/{Page,Segments,Ruler,RulerText}.swift Tests/LayoutTests.swift -o "$work/layout-tests"
    "$work/layout-tests"
    for testName in KnowledgeTree CanvasStore CanvasGraph CanvasSession; do
        xcrun swiftc "${flags[@]}" Sources/{Page,Segments,Ruler,RulerText,KnowledgeTree,CanvasStore,CanvasWindow,CanvasGraph,CanvasComposer,CanvasSession}.swift "Tests/${testName}Tests.swift" -o "$work/$testName"
        "$work/$testName"
    done
    if [[ "$mode" == test ]]; then
        xcrun swiftc "${flags[@]}" -typecheck Sources/*.swift
        exit 0
    fi
fi
app="$work/句光.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" dist
xcrun swiftc "${flags[@]}" -O -whole-module-optimization Sources/*.swift -o "$app/Contents/MacOS/JuGuang"
cp Resources/Info.plist "$app/Contents/"
cp Resources/JuGuang.icns "$app/Contents/Resources/"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none "$app"
codesign --verify --strict "$app"
if [[ "$mode" == release ]]; then
    version="$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)"
    name="JuGuang-${version}-macOS-arm64.zip"
    ditto -c -k --keepParent --norsrc --noextattr --noqtn "$app" "$work/$name"
    ditto -x -k "$work/$name" "$work/verify"
    codesign --verify --strict "$work/verify/句光.app"
    mv "$work/$name" "dist/$name"
    (cd dist && LC_ALL=C shasum -a 256 "$name" > "$name.sha256")
    echo "dist/$name"
fi
if [[ -L dist/句光.app ]]; then echo 'Unexpected app symlink in dist' >&2; exit 1; fi
if [[ -d dist/句光.app ]]; then mv dist/句光.app "$work/previous.app.backup"; fi
mv "$app" dist/句光.app
echo "dist/句光.app"
