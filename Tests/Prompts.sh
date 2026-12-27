#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
state=$(mktemp -d "${TMPDIR:-/tmp}/SevenPrompts.XXXXXXXX")
trap 'python3 -c "import shutil,sys; shutil.rmtree(sys.argv[1])" "$state"' EXIT
cp "${SEVENZIP_ENGINE:-../7-Zip.app/Contents/MacOS/7zz}" "$state/7zz"
xcrun swiftc -target "$(uname -m)-apple-macos14.0" -swift-version 5 -parse-as-library \
    Mac/{Lang,Prompts}.swift Tests/PromptTests.swift -o "$state/input"
cd "$state"
name="Лист + 100% ☁.txt"
export LC_ALL=en_US.UTF-8
printf 'new bytes' > "$name"
./7zz a -tzip -spd -- incoming.zip "$name" >/dev/null
printf 'old' > "$name"
printf 'n\n' | ./7zz x -sccUTF-8 -spd "-o$PWD" -- incoming.zip "$name" > transcript.txt
./input
