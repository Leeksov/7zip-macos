#!/bin/bash
# Exercise the packaged SFX stub as data. The only archive process launched is macOS 7zz.
set -euo pipefail
cd "$(dirname "$0")/.."
app="$PWD/../7-Zip.app"
engine="${SEVENZIP_ENGINE:-$app/Contents/MacOS/7zz}"
module="$(dirname "$engine")/../Resources/7z.sfx"
if [[ ! -f "$module" ]]; then
    if [[ "${SEVENZIP_REQUIRE_BUNDLED:-0}" == 1 ]]; then
        echo "Missing packaged Contents/Resources/7z.sfx" >&2
        exit 1
    fi
    module=Mac/SFX/7z.sfx
    echo "Using source module for a pre-build check"
fi
expected=73af2700392aa92bc9342ae63844dfeed157d8d68bd356326a9bddb5e9e312d7
[[ "$(shasum -a 256 "$module" | cut -d' ' -f1)" == "$expected" ]] || {
    echo 'Unexpected 7-Zip 26.06 Windows SFX module checksum' >&2
    exit 1
}
cmp Mac/SFX/7z.sfx "$module"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/SevenZipSFX.XXXXXXXX")"
trap 'python3 -c "import shutil,sys; shutil.rmtree(sys.argv[1])" "$scratch"' EXIT
contents="$scratch/Archive Tests 日本.app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources" "$scratch/fixture"
cat > "$contents/Info.plist" <<'PLIST'
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>SFXTests</string>
<key>CFBundleIdentifier</key><string>local.sevenzip.sfx-tests</string>
<key>CFBundlePackageType</key><string>APPL</string>
</dict></plist>
PLIST
cp -X "$engine" "$contents/MacOS/7zz"
cp -X "$module" "$contents/Resources/7z.sfx"
target="$(uname -m)-apple-macos14.0"
xcrun clang++ -target "$target" -std=c++17 -c Mac/Engine.cpp -o "$scratch/engine.o"
xcrun swiftc -target "$target" -swift-version 5 -parse-as-library \
    -import-objc-header Mac/Engine.h Mac/{Dialogs,Engine,Lang,Preferences}.swift \
    Tests/SFX.swift "$scratch/engine.o" -lc++ -o "$contents/MacOS/SFXTests"
cd "$scratch/fixture"
"$contents/MacOS/SFXTests"
