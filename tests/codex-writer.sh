#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d /private/tmp/latex-writer.XXXXXX)"
trap 'rm -rf "$scratch"' EXIT
native/swiftc.sh -D CODEX_WRITER_PROBE -module-cache-path "$PWD/build/module-cache" -target arm64-apple-macos12.0 \
  native/CodexWriter.swift native/WritingModelOptions.swift tests/CodexWriterProbe.swift -o "$scratch/Probe"
export HOME="$scratch" CFFIXED_USER_HOME="$scratch" CODEX_HOME="$scratch"
export OPENAI_API_KEY="wrong-account" CODEX_API_KEY="wrong-account"
cat > "$scratch/cli" <<'STUB'
#!/bin/sh
set -eu
test -z "$(/bin/ls -A)" || exit 4
test -z "${OPENAI_API_KEY:-}${CODEX_API_KEY:-}" || exit 4
mode="$(cat "$CODEX_HOME/mode")"
if [ "$*" = "login status" ]; then
  if [ "$mode" = badlogin ]; then
    echo "Logged in using an API key - sensitive" >&2
  else
    echo "Logged in using ChatGPT" >&2
  fi
  exit 0
fi
case "$*" in *sensitive*|*"--model "*) exit 4 ;; esac
for flag in '--sandbox read-only' '--ephemeral' '--skip-git-repo-check' '--ignore-user-config' '--disable shell_tool' \
    '--disable unified_exec' '--disable hooks' '--disable apps' '--disable plugins' '--web-search disabled' \
    '--no-read-memories' '--no-subagents' 'forced_login_method="chatgpt"' '--no-daemon' '--json'; do
  case "$*" in *"$flag"*) ;; *) exit 5 ;; esac
done
echo "$PWD" > "$CODEX_HOME/started"
case "$mode" in
  hang) exec /bin/sleep 30 ;;
  early) echo sensitive >&2; exit 1 ;;
esac
grep -q sensitive || exit 5
echo '{"type":"turn.started"}'
echo '{"type":"item.completed","item":{"type":"agent_message","text":"intermediate"}}'
echo '{"type":"item.completed","item":{"type":"agent_message","text":"final answer"}}'
case "$mode" in
  incomplete) exit 0 ;;
  failure) echo '{"type":"turn.failed","message":"sensitive"}'; exit 1 ;;
esac
echo '{"type":"turn.completed"}'
STUB
chmod +x "$scratch/cli"
"$scratch/Probe" "$scratch"
