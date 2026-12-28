#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d /private/tmp/latex-desk-writing-chat.XXXXXX)"
trap 'rm -rf "$root"' EXIT
mkdir -p build
native/swiftc.sh -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 \
  native/WritingChatView.swift tests/WritingChatProbe.swift -o "$root/probe"
export HOME="$root" CFFIXED_USER_HOME="$root" LATEX_DESK_HOME="$root" CODEX_HOME="$root"
"$root/probe" "$PWD/build"
