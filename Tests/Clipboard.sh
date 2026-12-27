#!/bin/bash
# Run the real Swift / C++ bridge against a private copy of the bundled engine.
set -euo pipefail
cd "$(dirname "$0")/.."
engine="${SEVENZIP_ENGINE:-../7-Zip.app/Contents/MacOS/7zz}"
if [[ ! -x "$engine" ]]; then
    arch=$(uname -m)
    [[ "$arch" != x86_64 ]] || arch=x64
    engine="CPP/7zip/Bundles/Alone2/b/m_$arch/7zz"
fi
[[ -x "$engine" ]] || { echo "Run ./build.sh first." >&2; exit 1; }
scratch=$(mktemp -d "${TMPDIR:-/tmp}/SevenZipClipboard.XXXXXXXX")
trap 'rm -rf "$scratch"' EXIT
cp "$engine" "$scratch/7zz"
target="$(uname -m)-apple-macos14.0"
xcrun clang++ -target "$target" -std=c++17 -c Mac/Engine.cpp -o "$scratch/engine.o"
sources=(Mac/ArchiveNaming.swift Mac/Clipboard.swift Mac/ArchivePromise.swift Mac/Preferences.swift Mac/Engine.swift Mac/Lang.swift Mac/TreeTransfer.swift Mac/SplitSFX.swift Mac/Panel.swift Mac/Prompts.swift Mac/MemoryRequest.swift Mac/ArchiveEdit.swift Mac/Formats.swift Mac/Finder.swift)
xcrun swiftc -target "$target" -swift-version 5 -parse-as-library \
    -import-objc-header Mac/Engine.h "${sources[@]}" Tests/ClipboardTests.swift \
    "$scratch/engine.o" -lc++ -o "$scratch/clipboard"
cd "$scratch"
./clipboard
