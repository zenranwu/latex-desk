#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d /private/tmp/desk-chat-turn.XXXXXX)"
trap 'rm -rf "$root"' EXIT
# Share WorkspaceProbe's runtime-free test host without running its main.
sed '/^@main enum WorkspaceProbe/,$d' tests/WorkspaceProbe.swift > "$root/Host.swift"
native/swiftc.sh -D DESK_WORKSPACE_PROBE -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 \
  native/Manuscript.swift native/ManuscriptWorkspace.swift native/ManuscriptMCP.swift \
  native/WritingWindow.swift native/WritingSource.swift native/ManuscriptChatTurn.swift \
  "$root/Host.swift" tests/ChatTurnProbe.swift -o "$root/Probe"
HOME="$root" CFFIXED_USER_HOME="$root" LATEX_DESK_HOME="$root/state" "$root/Probe" "$root"
