#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
umask 077
mkdir -p build
native/swiftc.sh -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 \
  native/CodexSetup.swift tests/CodexSetupProbe.swift -o build/CodexSetupProbe
scratch="$(mktemp -d /private/tmp/latex-desk-codex.XXXXXX)"
trap 'rm -rf "$scratch"' EXIT
HOME="$scratch" CODEX_HOME="$scratch/Codex profile" build/CodexSetupProbe "$scratch"
