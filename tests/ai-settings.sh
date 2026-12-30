#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d /private/tmp/latex-desk-ai-settings.XXXXXX)"
trap 'rm -rf "$root"' EXIT
common=(-module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0)
native/swiftc.sh "${common[@]}" -typecheck native/CodexSetup.swift native/CodexWriter.swift native/WritingModelOptions.swift native/WritingAISettings.swift
# Only the stub below is ever linked into the running probe.
native/swiftc.sh "${common[@]}" native/WritingModelOptions.swift native/WritingAISettings.swift tests/AISettingsProbe.swift -o "$root/AISettingsProbe"
export HOME="$root" CFFIXED_USER_HOME="$root"
"$root/AISettingsProbe"
