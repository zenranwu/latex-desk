#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d /private/tmp/latex-desk-recent.XXXXXX)"
trap 'rm -rf "$scratch"' EXIT
native/swiftc.sh -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 \
  native/ProjectRecents.swift tests/ProjectRecentsProbe.swift -o "$scratch/RecentProbe"
HOME="$scratch" CFFIXED_USER_HOME="$scratch" "$scratch/RecentProbe" "$scratch"
