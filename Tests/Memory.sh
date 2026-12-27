#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
state=$(mktemp -d "${TMPDIR:-/tmp}/SevenMemory.XXXXXXXX")
trap 'rm -rf "$state"' EXIT
xcrun swiftc -target "$(uname -m)-apple-macos14.0" -swift-version 5 -parse-as-library Mac/Lang.swift Mac/MemoryRequest.swift Tests/Memory.swift -o "$state/tests"
"$state/tests"
