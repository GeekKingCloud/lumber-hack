#!/usr/bin/env bash
# output.sh — output mode and shared stdout helpers for lumber-hack
#
# Sourced automatically by helpers.sh — do not source directly.

if [[ -n "${_OUTPUT_SH_LOADED:-}" ]]; then
  return 0
fi
_OUTPUT_SH_LOADED=1

LUMBERHACK_OUTPUT_QUIET=0
LUMBERHACK_OUTPUT_JSON=0

lumberhack_output_init() {
  LUMBERHACK_OUTPUT_QUIET="${1:-0}"
  LUMBERHACK_OUTPUT_JSON="${2:-0}"
}

_outf() {
  local fd=1
  [[ "$LUMBERHACK_OUTPUT_QUIET" == "1" ]] && return
  [[ "$LUMBERHACK_OUTPUT_JSON" == "1" ]] && fd=2
  printf "$@" >&$fd
}

_status_ok() {
  local message=""
  (($# > 0)) || return 0
  printf -v message "$@"
  _outf '  [OK] %s\n' "$message"
}

_configure_output_mode() {
  lumberhack_output_init "${1:-0}" "${2:-0}"
}
