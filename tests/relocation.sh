#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d /private/tmp/latex-desk-move.XXXXXX)"
trap 'rm -rf "$root"' EXIT
mkdir -p build
native/swiftc.sh -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 \
  native/ProjectRelocation.swift native/ProjectCopy.swift tests/RelocationProbe.swift -o "$root/probe"
mkdir -p "$root/Home" "$root/State/Desk"
HOME="$root/Home" CFFIXED_USER_HOME="$root/Home" LATEX_DESK_HOME="$root/State/Desk" "$root/probe" "$root"
