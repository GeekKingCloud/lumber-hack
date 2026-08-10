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

_spinner_enabled() {
  [[ "${LUMBERHACK_OUTPUT_QUIET:-0}" != "1" ]] || return 1
  [[ -t 2 ]] || return 1
  [[ "${TERM:-}" != "dumb" ]] || return 1
}

_spinner_start() {
  _spinner_enabled || return 0
  local msg="$1"
  local frame_width=8
  local frames=(
    "    ||  "
    "|>  ||  "
    "|>  //  "
    "    ==  "
    "   [==] "
  )
  printf '\033[?25l' >&2
  printf '  \033[s%*s  %s ' "$frame_width" "" "$msg" >&2
  (
    local i=0
    while true; do
      if declare -f _color_output_enabled >/dev/null 2>&1 && _color_output_enabled; then
        printf '\033[u%s%s%s' "$(_color_code active)" "${frames[$i]}" "$(_color_code reset)" >&2
      else
        printf '\033[u%s' "${frames[$i]}" >&2
      fi
      i=$(( (i + 1) % ${#frames[@]} ))
      sleep 0.2
    done
  ) &
  _SPINNER_PID=$!
}

_spinner_stop() {
  [[ "${_SPINNER_PID:-0}" -eq 0 ]] && return
  kill "$_SPINNER_PID" 2>/dev/null || true
  wait "$_SPINNER_PID" 2>/dev/null || true
  _SPINNER_PID=0
  printf '\r\033[K\033[?25h' >&2
}

_spinner_run() {
  local message="$1"
  shift
  local had_errexit=0
  local status=0
  local spinner_started=0
  local previous_int_trap=""
  local previous_term_trap=""
  local previous_exit_trap=""

  _spinner_start "$message"
  if [[ "${_SPINNER_PID:-0}" -ne 0 ]]; then
    spinner_started=1
    previous_int_trap="$(trap -p INT || true)"
    previous_term_trap="$(trap -p TERM || true)"
    previous_exit_trap="$(trap -p EXIT || true)"
    trap '_spinner_stop; trap - INT; kill -s INT "$$"' INT
    trap '_spinner_stop; trap - TERM; kill -s TERM "$$"' TERM
    trap '_spinner_stop' EXIT
  fi
  if [[ "$-" == *e* ]]; then
    had_errexit=1
    set +e
  fi
  "$@"
  status=$?
  if [[ "$had_errexit" -eq 1 ]]; then
    set -e
  fi
  _spinner_stop
  if [[ "$spinner_started" -eq 1 ]]; then
    if [[ -n "$previous_int_trap" ]]; then eval "$previous_int_trap"; else trap - INT; fi
    if [[ -n "$previous_term_trap" ]]; then eval "$previous_term_trap"; else trap - TERM; fi
    if [[ -n "$previous_exit_trap" ]]; then eval "$previous_exit_trap"; else trap - EXIT; fi
  fi
  return "$status"
}
