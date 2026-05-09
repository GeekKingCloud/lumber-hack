#!/usr/bin/env bash
# coding_agent_boot.sh — shared Lumberhack coding-agent adapter contract

if [[ -n "${_LUMBERHACK_CODING_AGENT_BOOT_SH_LOADED:-}" ]]; then
  return 0
fi
_LUMBERHACK_CODING_AGENT_BOOT_SH_LOADED=1

lumberhack_coding_agent_boot() {
  local cmd="${LUMBERHACK_CODING_AGENT_CMD:?missing LUMBERHACK_CODING_AGENT_CMD}"
  local name="${LUMBERHACK_CODING_AGENT_NAME:?missing LUMBERHACK_CODING_AGENT_NAME}"

  case "${1:-}" in
    --check)
      command -v "$cmd" >/dev/null 2>&1
      exit $?
      ;;
    --name)
      printf '%s\n' "$name"
      exit 0
      ;;
  esac

  if [[ "$#" -lt 4 ]]; then
    printf 'Error: usage: adapter.sh <mode> <cwd> <prompt_file> <output_file> [timeout_seconds] [wrapup_seconds] [stage_label]\n' >&2
    exit 2
  fi

  LUMBERHACK_BOOT_MODE="$1"
  LUMBERHACK_BOOT_CWD="$2"
  LUMBERHACK_BOOT_PROMPT_FILE="$3"
  LUMBERHACK_BOOT_OUTPUT_FILE="$4"
  LUMBERHACK_BOOT_TIMEOUT_SECONDS="${5:-}"
  LUMBERHACK_BOOT_WRAPUP_SECONDS="${6:-}"
  LUMBERHACK_BOOT_STAGE_LABEL="${7:-general}"
  export LUMBERHACK_BOOT_MODE
  export LUMBERHACK_BOOT_CWD
  export LUMBERHACK_BOOT_PROMPT_FILE
  export LUMBERHACK_BOOT_OUTPUT_FILE
  export LUMBERHACK_BOOT_TIMEOUT_SECONDS
  export LUMBERHACK_BOOT_WRAPUP_SECONDS
  export LUMBERHACK_BOOT_STAGE_LABEL

  if ! declare -f lumberhack_coding_agent_launch >/dev/null; then
    printf 'Error: adapter must define lumberhack_coding_agent_launch\n' >&2
    exit 2
  fi

  lumberhack_coding_agent_launch "$@"
}
