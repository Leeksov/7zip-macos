#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
state=$(mktemp -d "$TMPDIR/SevenZipAppearance.XXXXXXXX")
trap 'rm -rf "$state"' EXIT
pkg="$state/Style.bundle/Contents"
mkdir -p "$pkg/MacOS" "$pkg/Resources"
cat > "$pkg/Info.plist" <<PLIST
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>StyleTests</string>
<key>CFBundleIdentifier</key><string>local.sevenzip.style-tests.$(uuidgen)</string>
</dict></plist>
PLIST
cp -R Mac/Assets/* Mac/Languages/index.json Mac/Languages/en.lproj "$pkg/Resources/"
target="$(uname -m)-apple-macos14.0"
sed '/^@main/,$d' Mac/Main.swift > "$state/Root.swift"
sources=()
for f in Mac/*.swift; do
  if [[ "$f" != Mac/Main.swift ]]; then sources+=("$f"); fi
done
xcrun clang++ -target "$target" -std=c++17 -c Mac/Engine.cpp -o "$state/engine.o"
xcrun swiftc -j 6 -target "$target" -swift-version 5 -parse-as-library \
  -import-objc-header Mac/Engine.h "${sources[@]}" "$state/Root.swift" Tests/AppearanceTests.swift \
  "$state/engine.o" -lc++ -o "$pkg/MacOS/StyleTests"
"$pkg/MacOS/StyleTests"
