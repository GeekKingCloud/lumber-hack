#!/usr/bin/env bash
# adapters/coding_agents/claude/adapter.sh — Claude coding-agent adapter

set -euo pipefail

cmd="claude"

case "${1:-}" in
  --check)
    command -v "$cmd" >/dev/null 2>&1
    exit $?
    ;;
  --name)
    printf 'claude\n'
    exit 0
    ;;
esac

mode="$1"
cwd="$2"
prompt_file="$3"
output_file="$4"
prompt="$(cat "$prompt_file")"
args=("$cmd" --print --output-format text --bare)

if [[ "$mode" == "execute" ]]; then
  args+=(--dangerously-skip-permissions)
else
  args+=(--permission-mode plan)
fi

(
  cd "$cwd"
  "${args[@]}" "$prompt" > "$output_file"
)
