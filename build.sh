#!/bin/bash
# Build the universal macOS 14 app with Xcode or the Command Line Tools.
set -euo pipefail
cd "$(dirname "$0")"

export SDKROOT="$(xcrun --sdk macosx --show-sdk-path)"
export MACOSX_DEPLOYMENT_TARGET=14.0
app="${APP_PATH:-../7-Zip.app}"
bundle="CPP/7zip/Bundles/Alone2"
if [[ -e "$app" || -L "$app" ]]; then
    existing=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$app/Contents/Info.plist" 2>/dev/null || true)
    if [[ -L "$app" || "$existing" != "local.sevenzip.filemanager" ]]; then
        echo "Refusing to overwrite an unrelated app at $app" >&2
        exit 1
    fi
fi

(cd Mac/SFX && shasum -a 256 -c SHA256SUMS)
make -C "$bundle" -j6 -f ../../cmpl_mac_arm64.mak
make -C "$bundle" -j6 -f ../../cmpl_mac_x64.mak MY_ARCH='-arch x86_64 -mmacosx-version-min=14.0'

tmp=$(mktemp -d "${TMPDIR:-/tmp}/SevenZip.XXXXXXXX")
trap 'rm -rf "$tmp"' EXIT
for arch in arm64 x86_64; do
    echo "Building SevenZip for $arch"
    target="$arch-apple-macos14.0"
    xcrun clang++ -target "$target" -std=c++17 -O2 -c Mac/Engine.cpp -o "$tmp/$arch.o"
    xcrun swiftc -target "$target" -swift-version 5 -parse-as-library -whole-module-optimization -O \
        -module-name SevenZip -import-objc-header Mac/Engine.h Mac/*.swift \
        "$tmp/$arch.o" -lc++ -o "$tmp/SevenZip-$arch"
done

contents="$tmp/7-Zip.app/Contents"
bin="$contents/MacOS"
mkdir -p "$bin" "$contents/Resources"
cp -X Mac/Info.plist "$contents/Info.plist"
plutil -lint "$contents/Info.plist"
cp -X Mac/SFX/7z.sfx Mac/SFX/Windows-License.txt Mac/SFX/SFX-NOTICE.txt Mac/Assets/* DOC/License.txt DOC/copying.txt DOC/unRarLicense.txt "$contents/Resources/"
cp -R Mac/Languages/Source/Lang "$contents/Resources/"
cp -R Mac/Languages/*.lproj Mac/Languages/index.json Mac/Languages/CREDITS.txt "$contents/Resources/"
xcrun lipo -create "$bundle/b/m_arm64/7zz" "$bundle/b/m_x64/7zz" -output "$bin/7zz"
xcrun lipo -create "$tmp/SevenZip-arm64" "$tmp/SevenZip-x86_64" -output "$bin/SevenZip"
for exe in "$bin/7zz" "$bin/SevenZip"; do
    slices="$(xcrun lipo -archs "$exe")"
    [[ "$slices" == *arm64* && "$slices" == *x86_64* ]]
done
bash FinderExtension/build.sh "$tmp/7-Zip.app"
codesign --force --sign - "$bin/7zz"
codesign --force --sign - "$tmp/7-Zip.app"
codesign --verify --deep --strict "$tmp/7-Zip.app"
# Publish only the validated bundle. Keep the prior app for rollback on a failed copy.
staging=$(mktemp -d "$(dirname "$app")/.7zip-build.XXXXXXXX")
ditto --norsrc --noextattr "$tmp/7-Zip.app" "$staging/7-Zip.app"
codesign --verify --deep --strict "$staging/7-Zip.app"
if [[ -d "$app" ]]; then mv "$app" "$staging/previous.app"; fi
if ! mv "$staging/7-Zip.app" "$app"; then
    if [[ -d "$staging/previous.app" ]]; then mv "$staging/previous.app" "$app"; fi
    exit 1
fi
rm -rf "$staging"
codesign --verify --deep --strict "$app"
echo "Built $app"
