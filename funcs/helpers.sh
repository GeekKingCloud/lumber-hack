#!/usr/bin/env bash
# helpers.sh — shared bootstrap helpers for lumberhack command scripts
#
# Source this file from any command script:
#   source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/helpers.sh"

# -- Re-source guard -----------------------------------------------------------
if [[ -n "${_HELPERS_SH_LOADED:-}" ]]; then
  return 0
fi
_HELPERS_SH_LOADED=1

_helpers_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LUMBERHACK_DIR="$(cd "$_helpers_dir/.." && pwd)"

_require_modern_bash() {
  local major="${BASH_VERSINFO[0]:-0}"
  local minor="${BASH_VERSINFO[1]:-0}"

  if (( major > 4 || (major == 4 && minor >= 3) )); then
    return 0
  fi

  printf 'Error: Lumberhack requires Bash 4.3 or newer; current shell is Bash %s.\n' "${BASH_VERSION:-unknown}" >&2
  printf 'On macOS, the system /bin/bash is usually 3.2. Install a modern Bash with: brew install bash\n' >&2
  printf 'Then put /opt/homebrew/bin or /usr/local/bin before /bin in PATH and rerun Lumberhack.\n' >&2
  exit 1
}

_require_modern_bash

declare -gA LH_STARTUP_CHECKPOINTS=()
declare -g LH_STARTUP_TIMER_START_MS=""
declare -g LH_STARTUP_TIMER_LAST_MS=""

_startup_ms() {
  local value

  value="$(date +%s%3N 2>/dev/null || true)"
  if [[ "$value" =~ ^[0-9]+$ ]]; then
    printf '%s\n' "$value"
  else
    printf '%s000' "$(date +%s)"
  fi
}

_startup_checkpoint() {
  local name="$1"
  local now_ms
  local delta_ms

  now_ms="$(_startup_ms)"
  if [[ -z "$LH_STARTUP_TIMER_START_MS" ]]; then
    LH_STARTUP_TIMER_START_MS="$now_ms"
    LH_STARTUP_TIMER_LAST_MS="$now_ms"
  fi

  delta_ms=$((now_ms - LH_STARTUP_TIMER_LAST_MS))
  LH_STARTUP_CHECKPOINTS["$name"]="$delta_ms"
  LH_STARTUP_TIMER_LAST_MS="$now_ms"

}

_startup_checkpoint_dump_json() {
  local out='['
  local first=1
  local name
  local delta
  for name in "${!LH_STARTUP_CHECKPOINTS[@]}"; do
    [[ -z "$name" ]] && continue
    delta="${LH_STARTUP_CHECKPOINTS[$name]}"
    if [[ $first -eq 0 ]]; then
      out+=','
    fi
    first=0
    out+="{\"name\":\"${name//\"/\\\\\\\"}\",\"delta_ms\":$delta}"
  done
  out+=']'
  printf '%s' "$out"
}

_terminal_safe_text() {
  {
    if (($# > 0)); then
      printf '%s' "$1"
    else
      cat
    fi
  } |
    LC_ALL=C sed -E $'s/\x1B\\][^\x07\x1B]*(\x07|\x1B\\\\)//g; s/\x1B[P_^X][^\x1B]*(\x1B\\\\)//g; s/\x1B\\[[0-?]*[ -/]*[@-~]//g; s/\x1B\\].*//g; s/\x1B[P_^X].*//g; s/\x1B[@-Z\\\\-_]//g; s/\x1B//g' |
    LC_ALL=C tr -d '\000-\010\013\014\015-\037\177'
}

_terminal_safe_line() {
  local s
  s="$(_terminal_safe_text "${1:-}")"
  s="${s//$'\n'/ }"
  s="${s//$'\t'/ }"
  printf '%s' "$s"
}

# -- Interactive helpers -------------------------------------------------------
_stdin_is_tty() {
  [[ -t 0 ]]
}

_require_tty() {
  if ! _stdin_is_tty; then
    printf 'Error: interactive input required but stdin is not a TTY.\n' >&2
    printf 'Pass all required values as flags for non-interactive use.\n' >&2
    exit 1
  fi
}

_tty_read() {
  local __var_name="$1"
  local prompt="${2:-}"
  local default="${3-}"
  local read_value=""

  _require_tty
  IFS= read -e -r -p "$prompt" read_value </dev/tty
  read_value="${read_value//\\ / }"
  [[ -z "$read_value" && -n "$default" ]] && read_value="$default"
  printf -v "$__var_name" '%s' "$read_value"
}

# ask <prompt> [default]
ask() {
  local prompt="$1"
  local default="${2:-}"
  local value=""

  if [[ -n "$default" ]]; then
    _tty_read value "$prompt [$default]: " "$default"
  else
    _tty_read value "$prompt: "
  fi

  printf '%s' "$value"
}

# ask_yn <prompt> [default: y|n]
ask_yn() {
  local prompt="$1" default="${2:-y}"
  _require_tty
  while true; do
    [[ "${default,,}" == "y" ]] \
      && printf '%s [Y/n]: ' "$prompt" >&2 \
      || printf '%s [y/N]: ' "$prompt" >&2
    local ans; IFS= read -r ans </dev/tty
    ans="${ans:-$default}"
    case "${ans,,}" in
      y|yes) return 0 ;;
      n|no)  return 1 ;;
      *) printf 'Please answer y or n.\n' >&2 ;;
    esac
  done
}

# ask_pick <label> <default_index> <opt1> <opt2> ...
ask_pick() {
  local label="$1" default="$2"
  shift 2
  local options=("$@")
  _require_tty
  printf '%s:\n' "$label" >&2
  local i
  for i in "${!options[@]}"; do
    printf '  %d. %s\n' "$i" "${options[$i]}" >&2
  done
  local choice
  while true; do
    read -e -r -p "  Choice [$default]: " choice </dev/tty
    choice="${choice:-$default}"
    if [[ "$choice" =~ ^[0-9]+$ ]] && (( choice >= 0 && choice < ${#options[@]} )); then
      printf '%s' "${options[$choice]}"
      return 0
    fi
    printf '  Enter a number between 0 and %d.\n' "$(( ${#options[@]} - 1 ))" >&2
  done
}

# Print the header comment block of a script as help text.
_show_help() {
  awk 'NR==1{next} /^# -- /{exit} /^#/{sub(/^# ?/,""); print; next} /^[^#]/{exit}' "$1"
}

_jq_text() {
  jq -r "$@" | tr -d '\r'
}

# -- Project resolution --------------------------------------------------------
_resolve_project() {
  local walk="${1:-false}"

  if [[ -d "$PWD/.lumberhack" ]]; then
    printf '%s' "$PWD"
    return 0
  fi
  if [[ "$walk" == true ]]; then
    local d="$PWD"
    while [[ "$d" != "/" ]]; do
      [[ -d "$d/.lumberhack" ]] && { printf '%s' "$d"; return 0; }
      d="$(dirname "$d")"
    done
  fi
  # Don't exit in tests - just return error
  if [[ "${LH_TEST_MODE:-0}" == "1" ]]; then
    return 1
  fi
  printf 'Error: no .lumberhack/ found in current directory.\n' >&2
  printf 'Run "lumberhack init" to initialise a project here.\n' >&2
  exit 1
}

# -- Standard script setup -----------------------------------------------------
_setup() {
  local _pr
  _pr="$(_resolve_project)"
  PROJECT_ROOT="$_pr"
  export PROJECT_ROOT
  _load_config "$_pr"
  buildDeps "$CONFIG_FILE" "lumberhack"
  _startup_checkpoint "helpers.setup"
}

# -- Ensure project directories exist ------------------------------------------
_ensure_dirs() {
  mkdir -p "${LH_DIR:?}"
  mkdir -p "${LH_DIR}/runs"
}

# -- Error handling helpers ----------------------------------------------------
_error() {
  printf 'Error: %s\n' "$(_terminal_safe_line "$1")" >&2
  exit 1
}

# -- Source shared helper modules ----------------------------------------------
source "$_helpers_dir/output.sh"
source "$_helpers_dir/prints.sh"
source "$_helpers_dir/dependency_registry.sh"
source "$_helpers_dir/json.sh"
source "$_helpers_dir/coding_agent.sh"
source "$_helpers_dir/config.sh"
source "$_helpers_dir/adapter_registry.sh"
source "$_helpers_dir/project_lock.sh"
source "$_helpers_dir/runs.sh"
source "$_helpers_dir/process_registry.sh"
source "$_helpers_dir/scan_context.sh"
source "$_helpers_dir/assessment.sh"
source "$_helpers_dir/execution_context.sh"
source "$_helpers_dir/prompt_context.sh"
source "$_helpers_dir/tickets.sh"
source "$_helpers_dir/realign_heuristics.sh"
source "$_helpers_dir/pipeline.sh"
source "$_helpers_dir/check.sh"
