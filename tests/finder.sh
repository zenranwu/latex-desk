#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DESK_PROBE_RESOURCES="$PWD/LaTeX Desk.app/Contents/Resources"
[[ -f "$DESK_PROBE_RESOURCES/runtime/window.cjs" ]] || { echo 'Build LaTeX Desk.app first.' >&2; exit 1; }
root="$(mktemp -d /private/tmp/latex-desk-finder.XXXXXX)"
trap 'rm -rf "$root"' EXIT
native/swiftc.sh -D DESK_BUTTON_PROBE -module-cache-path "$PWD/build/module-cache" \
  -target arm64-apple-macos12.0 native/LaTeXDesk.swift native/VSCodeInstallation.swift \
  -import-objc-header native/Archive.h -larchive native/Project*.swift native/Codex*.swift native/Writing*.swift native/DeskHistory.swift \
  native/Manuscript*.swift tests/FinderProbe.swift -o "$root/FinderProbe"

export HOME="$root" CFFIXED_USER_HOME="$root" LATEX_DESK_HOME="$root/desk" CODEX_HOME="$root/codex"
mkdir "$LATEX_DESK_HOME" "$CODEX_HOME"
"$root/FinderProbe"
