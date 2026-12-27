#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
state=$(mktemp -d "${TMPDIR:-/tmp}/SevenDialog.XXXXXXXX")
trap 'rm -rf "$state"' EXIT
cp "${SEVENZIP_ENGINE:-../7-Zip.app/Contents/MacOS/7zz}" "$state/7zz"
xcrun swiftc -target "$(uname -m)-apple-macos14.0" -swift-version 5 -parse-as-library Mac/{Lang,Dialogs}.swift Tests/Dialog.swift -o "$state/input"
cd "$state"
read -r first other <<<"$(./input)"
dd if=/dev/zero of=sample bs=1024 count=100 2>/dev/null
./7zz a -t7z -mx0 "$first" "$other" -- sample.7z sample >/dev/null
[[ $(stat -f%z sample.7z.001) == 20480 && $(stat -f%z sample.7z.002) == 24576 && $(stat -f%z sample.7z.003) == 24576 ]]
./7zz x -oextracted -- sample.7z.001 >/dev/null
cmp sample extracted/sample
for method in Copy Deflate Deflate64; do
  ./7zz a -t7z -mx=4 "-m0=$method" -ms=2m -- "$method.7z" sample >/dev/null
  ./7zz t -- "$method.7z" >/dev/null
done
for block in -ms -ms=2m -ms=64g; do
  ./7zz a -txz -mx=2 -md=64k "$block" -- "archive$block.xz" sample >/dev/null
  ./7zz t -- "archive$block.xz" >/dev/null
done
for precision in 0 1 2; do
  ./7zz a -tzip "-mtp=$precision" -- "test$precision.zip" sample >/dev/null
  ./7zz t -- "test$precision.zip" >/dev/null
done
for precision in 0 1 3 19 22; do
  ./7zz a -ttar -mm=POSIX -mta=on "-mtp=$precision" -- "test$precision.tar" sample >/dev/null
  ./7zz t -- "test$precision.tar" >/dev/null
done
for algorithm in sha1 sha256; do
  ./7zz a -thash "-mm=$algorithm" -up1q1r2x2y2z2w2 -- "sample.$algorithm" sample >/dev/null
  ./7zz t -thash -- "sample.$algorithm" >/dev/null
done
echo 'PASS: volume parsing and round-trip, 7z methods, XZ blocks, ZIP and TAR precision, checksum files'
