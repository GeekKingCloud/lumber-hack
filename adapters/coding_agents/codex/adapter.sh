#!/usr/bin/env bash
# adapters/coding_agents/codex/adapter.sh — Codex coding-agent adapter

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/coding_agent_boot.sh"

LUMBERHACK_CODING_AGENT_NAME="codex"
LUMBERHACK_CODING_AGENT_CMD="codex"

lumberhack_coding_agent_launch() {
  local -a args=("$LUMBERHACK_CODING_AGENT_CMD" exec
    --skip-git-repo-check
    --ephemeral
    --color never
    --output-last-message "$LUMBERHACK_BOOT_OUTPUT_FILE"
    --cd "$LUMBERHACK_BOOT_CWD")

  if [[ "$LUMBERHACK_BOOT_MODE" == "execute" ]]; then
    args+=(--dangerously-bypass-approvals-and-sandbox)
  else
    args+=(--sandbox read-only)
  fi

  args+=(-)

  (
    cd "$LUMBERHACK_BOOT_CWD"
    "${args[@]}" < "$LUMBERHACK_BOOT_PROMPT_FILE"
  )
}

lumberhack_coding_agent_boot "$@"
