#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/SevenZipProgress.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
cp "${SEVENZIP_ENGINE:-../7-Zip.app/Contents/MacOS/7zz}" "$scratch/7zz"
target="$(uname -m)-apple-macos14.0"
xcrun clang++ -target "$target" -std=c++17 -c Mac/Engine.cpp -o "$scratch/engine.o"
xcrun swiftc -swift-version 5 -parse-as-library -target "$target" \
    -import-objc-header Mac/Engine.h Mac/{OperationProgress,Dialogs,Lang,Benchmark,Preferences,Engine}.swift \
    Tests/Progress.swift "$scratch/engine.o" -lc++ -o "$scratch/tests"
cd "$scratch"
./tests
