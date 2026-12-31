#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d /private/tmp/desk-pdf-navigation.XXXXXX)"
trap 'rm -rf "$root"' EXIT
mkdir -p build "$root/desk" "$root/resources"
native/swiftc.sh -D DESK_BUTTON_PROBE -module-cache-path "$PWD/build/module-cache" \
  -target arm64-apple-macos12.0 -import-objc-header native/Archive.h -larchive \
  native/LaTeXDesk.swift native/VSCodeInstallation.swift native/Project*.swift native/Codex*.swift \
  native/Writing*.swift native/DeskHistory.swift native/Manuscript*.swift tests/PDFNavigationProbe.swift -o "$root/probe"
unset OPENAI_API_KEY CODEX_API_KEY
export HOME="$root" CFFIXED_USER_HOME="$root" LATEX_DESK_HOME="$root/desk" CODEX_HOME="$root/codex"
export DESK_PROBE_RESOURCES="$root/resources"
"$root/probe" "$root"
