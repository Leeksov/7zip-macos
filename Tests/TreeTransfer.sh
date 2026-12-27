#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
state=$(mktemp -d "${TMPDIR:-/tmp}/SevenTree.XXXXXXXX")
trap 'rm -rf "$state"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
  Mac/TreeTransfer.swift Tests/TreeTransferTests.swift -o "$state/input"
"$state/input" "$state"
