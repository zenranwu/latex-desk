#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
export DESK_PROBE_RESOURCES="$PWD/LaTeX Desk.app/Contents/Resources"
[[ -x "$DESK_PROBE_RESOURCES/runtime/latex-desk-mcp" ]] || {
  echo 'Build LaTeX Desk.app first.' >&2
  exit 1
}
root="$(mktemp -d /private/tmp/latex-desk-connect.XXXXXX)"
trap 'rm -rf "$root"' EXIT
native/swiftc.sh -D DESK_BUTTON_PROBE -module-cache-path "$PWD/build/module-cache" \
  -target arm64-apple-macos12.0 native/LaTeXDesk.swift native/VSCodeInstallation.swift \
  -import-objc-header native/Archive.h -larchive native/Project*.swift native/Codex*.swift native/Writing*.swift native/DeskHistory.swift \
  native/Manuscript*.swift tests/ConnectButtonProbe.swift -o "$root/ConnectButtonProbe"

export HOME="$root" CFFIXED_USER_HOME="$root" CODEX_HOME="$root/codex" LATEX_DESK_HOME="$root/desk"
mkdir "$CODEX_HOME" "$LATEX_DESK_HOME"
cat > "$CODEX_HOME/config.toml" <<'TOML'
model_reasoning_effort = "medium"

[mcp_servers.unrelated]
command = "/usr/bin/false"
args = ["keep-me"]
TOML
"$root/ConnectButtonProbe"
