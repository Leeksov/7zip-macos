#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/SevenZipVolumes.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macos14.0" \
  Mac/Volumes.swift Mac/Lang.swift Tests/VolumesTests.swift -o "$scratch/tests"
"$scratch/tests" "$scratch"
