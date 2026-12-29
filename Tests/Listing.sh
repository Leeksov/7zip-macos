#!/bin/bash
# Standalone AppKit regression tests. No 7zz build or visible window required.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d "${TMPDIR:-/tmp}/SevenZipListing.XXXXXXXX")"
trap 'rm -rf "$scratch"' EXIT
xcrun swiftc -swift-version 5 -parse-as-library -O -target "$(uname -m)-apple-macos14.0" \
  Mac/Sidecar.swift Mac/Listing.swift Mac/IconListing.swift Mac/Refresh.swift Mac/Lang.swift \
  Tests/ListingTests.swift -o "$scratch/listing"
for style in NO YES; do
  echo "macOS 27 style: $style"
  "$scratch/listing" -showParent YES -sortKey name -timeFormat nano -timeUTC NO -alternativeSelection NO -macOS27Style "$style"
done
