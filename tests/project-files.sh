#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d /private/tmp/latex-desk-files.XXXXXX)"
trap 'rm -rf "$root"' EXIT
native/swiftc.sh -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 \
  native/ProjectFiles.swift tests/ProjectFilesProbe.swift -o "$root/ProjectFilesProbe"
HOME="$root" CFFIXED_USER_HOME="$root" "$root/ProjectFilesProbe" "$root"
