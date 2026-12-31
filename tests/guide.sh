#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d /private/tmp/latex-desk-guide.XXXXXX)"
trap 'rm -rf "$root"' EXIT
mkdir -p build "$root/desk" "$root/resources/images"
native/swiftc.sh -D DESK_BUTTON_PROBE -module-cache-path "$PWD/build/module-cache" \
  -target arm64-apple-macos12.0 -import-objc-header native/Archive.h -larchive \
  native/LaTeXDesk.swift native/VSCodeInstallation.swift native/Project*.swift native/Codex*.swift \
  native/Writing*.swift native/DeskHistory.swift native/Manuscript*.swift tests/GuideProbe.swift -o "$root/GuideProbe"
export HOME="$root" CFFIXED_USER_HOME="$root" LATEX_DESK_HOME="$root/desk"
export DESK_PROBE_RESOURCES="$root/resources"
source_dir=docs
if [[ $# -gt 0 ]]; then source_dir="$1"; fi
cp "$source_dir/USER_GUIDE.html" "$root/resources/"
for image in library project-chat quick-edit custom-edit selection-review history icon chat-models chat-dictation chat-continue writing-split; do cp "$source_dir/images/$image.png" "$root/resources/images/"; done
"$root/GuideProbe" "$root"
