#!/usr/bin/env bash
# adapters/coding_agents/claude/adapter.sh — Claude coding-agent adapter

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/coding_agent_boot.sh"

LUMBERHACK_CODING_AGENT_NAME="claude"
LUMBERHACK_CODING_AGENT_CMD="claude"

lumberhack_coding_agent_launch() {
  local prompt
  local -a args=("$LUMBERHACK_CODING_AGENT_CMD" --print --output-format text --bare)

  prompt="$(cat "$LUMBERHACK_BOOT_PROMPT_FILE")"

  if [[ "$LUMBERHACK_BOOT_MODE" == "execute" ]]; then
    args+=(--dangerously-skip-permissions)
  else
    args+=(--permission-mode plan)
  fi

  (
    cd "$LUMBERHACK_BOOT_CWD"
    "${args[@]}" "$prompt" > "$LUMBERHACK_BOOT_OUTPUT_FILE"
  )
}

lumberhack_coding_agent_boot "$@"
