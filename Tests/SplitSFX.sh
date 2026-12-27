#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
state=$(mktemp -d "${TMPDIR:-/tmp}/SplitSFX.XXXXXXXX")
trap 'rm -rf "$state"' EXIT
helper="${SEVENZIP_ENGINE:-../7-Zip.app/Contents/MacOS/7zz}"
module="$(dirname "$helper")/../Resources/7z.sfx"
if [[ ! -f "$module" && "${SEVENZIP_REQUIRE_BUNDLED:-0}" != 1 ]]; then module=Mac/SFX/7z.sfx; fi
cmp "$module" Mac/SFX/7z.sfx
cp "$helper" "$state/7zz"
cp "$module" "$state/7z.sfx"
target="$(uname -m)-apple-macos14.0"
xcrun clang++ -target "$target" -std=c++17 -c Mac/Engine.cpp -o "$state/engine.o"
cp Tests/SplitSFX.swift "$state/SplitSFXTests.swift"
xcrun swiftc -target "$target" -swift-version 5 -parse-as-library \
    -import-objc-header Mac/Engine.h Mac/{Engine,Preferences,Lang,SplitSFX}.swift \
    "$state/SplitSFXTests.swift" "$state/engine.o" -lc++ -o "$state/test"
cd "$state"
./test
