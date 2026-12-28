#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
temp="$(mktemp -d /private/tmp/latex-desk-word-count.XXXXXX)"
trap 'rm -rf "$temp"' EXIT
native/swiftc.sh -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 \
  native/VSCodeInstallation.swift native/CodexSetup.swift native/CodexWriter.swift native/DeskHistory.swift native/Manuscript*.swift native/Writing*.swift \
  tests/WordCountProbe.swift -o "$temp/WordCountProbe"
"$temp/WordCountProbe" "$temp"
