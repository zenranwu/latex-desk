#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d /private/tmp/latex-desk-settings.XXXXXX)"
trap 'rm -rf "$root"' EXIT
mkdir -p build "$root/Home" "$root/State/Desk"
native/swiftc.sh -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 \
  native/ProjectFolders.swift native/ProjectRootMove.swift native/ProjectSettings.swift tests/ProjectSettingsProbe.swift -o "$root/probe"
HOME="$root/Home" CFFIXED_USER_HOME="$root/Home" LATEX_DESK_HOME="$root/State/Desk" "$root/probe" "$root" "$@"
