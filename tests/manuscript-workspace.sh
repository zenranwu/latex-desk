#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$(mktemp -d /private/tmp/desk-workspace.XXXXXX)"
trap 'rm -rf "$root"' EXIT
native/swiftc.sh -D DESK_WORKSPACE_PROBE -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 \
  native/Manuscript.swift native/ManuscriptWorkspace.swift native/ManuscriptMCP.swift \
  native/WritingWindow.swift native/WritingSource.swift tests/WorkspaceProbe.swift -o "$root/Probe"
HOME="$root" CFFIXED_USER_HOME="$root" LATEX_DESK_HOME="$root/state" "$root/Probe" "$root"
