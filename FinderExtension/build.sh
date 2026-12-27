#!/bin/bash
set -euo pipefail
app="${1:?pass the path to the host app}"
extension="$app/Contents/PlugIns/SevenZipFinder.appex"
source="$(cd "$(dirname "$0")" && pwd)"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/SevenZipFinder.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$extension/Contents/MacOS"
plutil -lint "$source/Info.plist" "$source/Finder.entitlements"
cp -X "$source/Info.plist" "$extension/Contents/"
for arch in arm64 x86_64; do
    xcrun swiftc -target "$arch-apple-macos14.0" -swift-version 5 -parse-as-library \
        -application-extension -O -module-name SevenZipFinder "$source/FinderSync.swift" "$source/../Mac/ArchiveNaming.swift" \
        -Xlinker -e -Xlinker _NSExtensionMain -lextension -o "$tmp/$arch"
done
xcrun lipo -create "$tmp/arm64" "$tmp/x86_64" -output "$extension/Contents/MacOS/SevenZipFinder"
codesign --force --sign "${SIGNING_IDENTITY:--}" --entitlements "$source/Finder.entitlements" "$extension"
codesign --verify --strict "$extension"
