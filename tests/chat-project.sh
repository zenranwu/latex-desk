#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d /private/tmp/latex-desk-chat.XXXXXX)"
trap 'rm -rf "$root"' EXIT
mkdir -p build
native/swiftc.sh -D DESK_BUTTON_PROBE -D CODEX_WRITER_PROBE -module-cache-path "$PWD/build/module-cache" \
  -target arm64-apple-macos12.0 -import-objc-header native/Archive.h -larchive \
  native/LaTeXDesk.swift native/VSCodeInstallation.swift native/Project*.swift native/Codex*.swift \
  native/Writing*.swift native/DeskHistory.swift native/Manuscript*.swift tests/ChatProjectProbe.swift -o "$root/ChatProjectProbe"
unset OPENAI_API_KEY CODEX_API_KEY
export HOME="$root" CFFIXED_USER_HOME="$root" LATEX_DESK_HOME="$root/desk" CODEX_HOME="$root/codex"
export DESK_PROBE_RESOURCES="$root/resources"
mkdir "$LATEX_DESK_HOME" "$CODEX_HOME" "$root/Cavity optics" "$DESK_PROBE_RESOURCES" "$root/Library Projects"
ln -s "$PWD/runtime" "$DESK_PROBE_RESOURCES/runtime"
"$root/ChatProjectProbe" "$root" "$@"
