#!/usr/bin/env bash
# adapters/coding_agents/codex/adapter.sh — Codex coding-agent adapter

set -euo pipefail

cmd="codex"

case "${1:-}" in
  --check)
    command -v "$cmd" >/dev/null 2>&1
    exit $?
    ;;
  --name)
    printf 'codex\n'
    exit 0
    ;;
esac

mode="$1"
cwd="$2"
prompt_file="$3"
output_file="$4"

args=("$cmd" exec
  --skip-git-repo-check
  --ephemeral
  --color never
  --output-last-message "$output_file"
  --cd "$cwd")

if [[ "$mode" == "execute" ]]; then
  args+=(--dangerously-bypass-approvals-and-sandbox)
else
  args+=(--sandbox read-only)
fi

args+=(-)

(
  cd "$cwd"
  "${args[@]}" < "$prompt_file"
)
