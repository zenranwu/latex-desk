#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d /private/tmp/latex-desk-folders.XXXXXX)"
trap 'rm -rf "$scratch"' EXIT
native/swiftc.sh -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 \
  native/ProjectFolders.swift tests/ProjectFoldersProbe.swift -o "$scratch/FolderProbe"
HOME="$scratch" CFFIXED_USER_HOME="$scratch" "$scratch/FolderProbe" "$scratch"
