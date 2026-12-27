#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d "$TMPDIR/Sidecar.XXXXXXXX")"
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos14.0" Mac/Sidecar.swift Tests/SidecarTests.swift -o "$tmp/sidecar"
"$tmp/sidecar"
