#!/usr/bin/env bash
# prints.sh — display and rendering helpers for lumber-hack
#
# Sourced automatically by helpers.sh — do not source directly.

if [[ -n "${_PRINTS_SH_LOADED:-}" ]]; then
  return 0
fi
_PRINTS_SH_LOADED=1

print_banner() {
  [[ "${LUMBERHACK_OUTPUT_QUIET:-0}" == "1" ]] && return
  local fd=1
  [[ "${LUMBERHACK_OUTPUT_JSON:-0}" == "1" ]] && fd=2
  local title="$1"
  printf '\n' >&$fd
  printf '+--------------------------------------------------+\n' >&$fd
  printf '|  %-48s|\n' "$title" >&$fd
  printf '+--------------------------------------------------+\n' >&$fd
  printf '\n' >&$fd
}

print_section() {
  [[ "${LUMBERHACK_OUTPUT_QUIET:-0}" == "1" ]] && return
  local fd=1
  [[ "${LUMBERHACK_OUTPUT_JSON:-0}" == "1" ]] && fd=2
  printf '\n' >&$fd
  printf '  %s\n' "$1" >&$fd
  printf '  %s\n' "$(printf '%*s' "${#1}" '' | tr ' ' '-')" >&$fd
  printf '\n' >&$fd
}

_SPINNER_PID=0

_spinner_start() {
  [[ "${LUMBERHACK_OUTPUT_QUIET:-0}" == "1" ]] && return
  local msg="$1"
  local frames=('-' '\\' '|' '/')
  (
    local i=0
    while true; do
      printf '\r  %s  %s ' "${frames[$i]}" "$msg" >&2
      i=$(( (i + 1) % ${#frames[@]} ))
      sleep 0.1
    done
  ) &
  _SPINNER_PID=$!
}

_spinner_stop() {
  [[ "${_SPINNER_PID:-0}" -eq 0 ]] && return
  kill "$_SPINNER_PID" 2>/dev/null || true
  wait "$_SPINNER_PID" 2>/dev/null || true
  _SPINNER_PID=0
  printf '\r\033[K' >&2
}
