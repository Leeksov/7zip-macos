#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/SevenZipConflict.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
cp "${SEVENZIP_ENGINE:-../7-Zip.app/Contents/MacOS/7zz}" "$scratch/7zz"
target="$(uname -m)-apple-macos14.0"
xcrun clang++ -target "$target" -std=c++17 -c Mac/Engine.cpp -o "$scratch/engine.o"
xcrun swiftc -target "$target" -swift-version 5 -parse-as-library \
    -import-objc-header Mac/Engine.h Mac/Engine.swift Mac/Lang.swift Mac/Preferences.swift \
    Tests/Overwrite.swift "$scratch/engine.o" -lc++ -o "$scratch/tests"
cd "$scratch"
./tests
