#!/bin/bash
# Run after build.sh. The input application is never modified.
set -euo pipefail
cd "$(dirname "$0")/.."
app="${APP_PATH:-$PWD/../7-Zip.app}"
dest="${DIST_DIR:-$PWD/..}"
mkdir -p "$dest"
work="$(mktemp -d "${TMPDIR:-/tmp}/SevenZipPackage.XXXXXXXX")"
mounted=0
cleanup() {
  if [[ "$mounted" == 1 ]]; then
    hdiutil detach "$work/volume" -quiet || return
  fi
  rm -rf "$work"
}
trap cleanup EXIT
[[ "$(basename "$app")" == 7-Zip.app ]] || { echo "Expected 7-Zip.app" >&2; exit 1; }
codesign --verify --deep --strict "$app"
command -v dmgbuild >/dev/null || { echo "Install dmgbuild in a virtual environment first." >&2; exit 1; }
dmgbuild -s packaging/dmg.py -D "app=$app" -D "art=$PWD/packaging" "7-Zip" "$work/7-Zip-macOS.dmg"
hdiutil verify -quiet "$work/7-Zip-macOS.dmg"
hdiutil attach -nobrowse -readonly -quiet -mountpoint "$work/volume" "$work/7-Zip-macOS.dmg"
mounted=1
codesign --verify --deep --strict "$work/volume/7-Zip.app"
[[ "$(readlink "$work/volume/Applications")" == /Applications ]]
for binary in MacOS/{SevenZip,7zz} PlugIns/SevenZipFinder.appex/Contents/MacOS/SevenZipFinder Resources/7z.sfx; do
  cmp "$app/Contents/$binary" "$work/volume/7-Zip.app/Contents/$binary"
done
hdiutil detach -quiet "$work/volume"
mounted=0
(cd "$work"; shasum -a 256 7-Zip-macOS.dmg > 7-Zip-macOS.dmg.sha256)
mv "$work/7-Zip-macOS.dmg" "$work/7-Zip-macOS.dmg.sha256" "$dest/"
echo "Verified $dest/7-Zip-macOS.dmg"
