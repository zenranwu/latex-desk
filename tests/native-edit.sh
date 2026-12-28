#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build
native/swiftc.sh -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 \
  native/VSCodeInstallation.swift native/CodexSetup.swift native/CodexWriter.swift native/DeskHistory.swift native/Manuscript*.swift native/Writing*.swift \
  tests/ManuscriptProbe.swift -o build/ManuscriptProbe
build/ManuscriptProbe
