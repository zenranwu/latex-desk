#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d /private/tmp/latex-desk-dates.XXXXXX)"
trap 'rm -rf "$scratch"' EXIT
native/swiftc.sh -D DESK_BUTTON_PROBE -module-cache-path "$PWD/build/module-cache" \
  -target arm64-apple-macos12.0 -import-objc-header native/Archive.h -larchive \
  native/LaTeXDesk.swift native/VSCodeInstallation.swift native/Project*.swift native/Codex*.swift \
  native/Writing*.swift native/DeskHistory.swift native/Manuscript*.swift tests/ProjectDatesProbe.swift -o "$scratch/DateProbe"
export HOME="$scratch" CFFIXED_USER_HOME="$scratch" LATEX_DESK_HOME="$scratch/desk" CODEX_HOME="$scratch/codex"
export DESK_PROBE_RESOURCES="$scratch/resources" TMPDIR="$scratch" TZ=UTC
"$scratch/DateProbe" "$scratch"
