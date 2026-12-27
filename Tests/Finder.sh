#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
state=$(mktemp -d "${TMPDIR:-/tmp}/SevenFinder.XXXXXX")
trap 'rm -rf "$state"' EXIT
engine="${SEVENZIP_ENGINE:-../7-Zip.app/Contents/MacOS/7zz}"
if [[ ! -x "$engine" ]]; then
    arch=$(uname -m)
    [[ "$arch" != x86_64 ]] || arch=x64
    engine="CPP/7zip/Bundles/Alone2/b/m_$arch/7zz"
fi
cp "$engine" "$state/7zz"
target="$(uname -m)-apple-macos14.0"
xcrun clang++ -target "$target" -std=c++17 -c Mac/Engine.cpp -o "$state/engine.o"
xcrun swiftc -target "$target" -swift-version 5 -parse-as-library -D FINDER_MENU_TESTS \
  -import-objc-header Mac/Engine.h Mac/{ArchiveNaming,Preferences,Finder,ArchiveEdit,Lang,TreeTransfer,SplitSFX,Panel,Prompts,MemoryRequest,Engine,Formats}.swift \
  FinderExtension/FinderSync.swift Tests/FinderMenu.swift "$state/engine.o" -lc++ -o "$state/tests"
"$state/tests" "$state" "$PWD/Mac/Languages"
