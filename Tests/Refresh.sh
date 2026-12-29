#!/bin/bash
# Requires a visible macOS window for about four seconds.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/SevenZipRefresh.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library -O -target "$(uname -m)-apple-macos14.0" \
  Mac/Sidecar.swift Mac/Listing.swift Mac/Refresh.swift Mac/Lang.swift Tests/RefreshBenchmark.swift -o "$scratch/benchmark"
for style in NO YES; do
  echo "macOS 27 style: $style"
  "$scratch/benchmark" -showParent YES -macOS27Style "$style"
done
