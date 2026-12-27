#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/SevenZipEditor.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
  Mac/Editor.swift Mac/Lang.swift Tests/EditorTests.swift -o "$scratch/tests"
"$scratch/tests"
