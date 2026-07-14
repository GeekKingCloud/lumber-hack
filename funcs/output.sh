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

_lumberhack_truthy() {
  case "$(printf '%s' "${1:-}" | tr '[:upper:]' '[:lower:]')" in
    1|true|yes|on)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

_verbose_output_enabled() {
  _lumberhack_truthy "${VERBOSE_OUTPUT:-false}"
}

_color_output_enabled() {
  [[ "${LUMBERHACK_OUTPUT_QUIET:-0}" != "1" ]] || return 1
  [[ -z "${NO_COLOR:-}" ]] || return 1
  [[ -t 2 ]] || return 1
  [[ "${TERM:-}" != "dumb" ]] || return 1
}

_color_code() {
  local style="$1"
  _color_output_enabled || return 0
  case "$style" in
    error)   printf '\033[31m' ;;
    success) printf '\033[32m' ;;
    active)  printf '\033[36m' ;;
    reset)   printf '\033[0m'  ;;
  esac
}

_terminal_safe_text() {
  local value="${1:-}"

  printf '%s' "$value" | jq -Rrsr '
    gsub("\u001b\\][^\u0007]*(\u0007|\u001b\\\\)"; "")
    | gsub("\u001b\\[[0-?]*[ -/]*[@-~]"; "")
    | gsub("\u001b[P_X^][^\u001b]*(\u001b\\\\)"; "")
    | gsub("[\u0000-\u001f\u007f-\u009f]"; " ")
  ' | tr -d '\r'
}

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

_logf() {
  local message=""
  (($# > 0)) || return 0
  [[ "$LUMBERHACK_OUTPUT_QUIET" == "1" ]] && return
  printf -v message "$@"
  if _color_output_enabled; then
    printf '%s[lumber-hack]%s %s\n' "$(_color_code active)" "$(_color_code reset)" "$message" >&2
  else
    printf '[lumber-hack] %s\n' "$message" >&2
  fi
}

_verbose_logf() {
  _verbose_output_enabled || return 0
  _logf "$@"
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
