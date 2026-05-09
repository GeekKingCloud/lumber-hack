#!/usr/bin/env bash
# lumberhack — staged planning and ticket-generation CLI
#
# Usage:
#   lumberhack <command> [options]  Run a command
#   lumberhack                      Show interactive menu
#
# Commands:
#   install                                         — Install lumberhack on this machine
#   uninstall                                       — Remove lumberhack
#   init                                            — Initialise .lumberhack/ in current directory
#   update                                          — Update lumberhack to the latest version
#   scan                                            — Step 0: scan or distill current project context
#   assess                                          — Step 1: analyze scope, questions, and requirements
#   delegate                                        — Step 2: break project into disciplines
#   slice                                           — Step 3: create dependency-ordered ticket slices
#   ticketer                                        — Step 4: generate a draft queue from slices
#   realign                                         — Step 5: approve or minimally repair the draft queue
#   apply                                           — Step 6: import tickets through the selected adapter
#   run                                             — Full pipeline: steps 0 -> 1 -> 2 -> 3 -> 4 -> 5, then apply
#   check                                           — Report run status, issues, and next steps
#   cancel                                          — Stop live Lumberhack work recorded for this project
#   help       | --help    | -h                     — Print the command menu
#   version    | --version | -v                     — Print the lumberhack version
#
# Global flags:
#   --quiet    | -q                               — Suppress decorative output
#
# Install:
#   curl -fsSL https://raw.githubusercontent.com/GeekKingCloud/lumberhack/main/install.sh | bash

# -- Setup ---------------------------------------------------------------------
set -euo pipefail

LUMBERHACK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# -- Helpers -------------------------------------------------------------------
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

_print_version() {
  local version=''
  IFS= read -r version < "$LUMBERHACK_DIR/VERSION"
  printf 'lumberhack %s\n' "$version"
}

_show_help() {
  awk 'NR==1{next} /^# -- /{exit} /^#/{sub(/^# ?/,""); print; next} /^[^#]/{exit}' "${BASH_SOURCE[0]}"
}

_stdin_is_tty() {
  [[ -t 0 ]]
}

_tty_read() {
  local __var_name="$1"
  local prompt="${2:-}"
  local read_value=""

  IFS= read -e -r -p "$prompt" read_value </dev/tty
  printf -v "$__var_name" '%s' "$read_value"
}

# -- Interactive menu ----------------------------------------------------------
_show_menu() {
  if ! _stdin_is_tty; then
    printf 'Error: a command is required in non-interactive mode.\n' >&2
    printf 'Run "lumberhack help" for available commands.\n' >&2
    exit 1
  fi
  printf '\n'
  printf '+--------------------------------------------------+\n'
  printf '|  lumberhack — Menu                               |\n'
  printf '+--------------------------------------------------+\n'
  printf '\n'
  printf '  0) init       — Initialise .lumberhack/ in current directory\n'
  printf '  1) scan       — Step 0: scan or distill current project context\n'
  printf '  2) assess     — Step 1: analyze scope, questions, and requirements\n'
  printf '  3) delegate   — Step 2: break project into disciplines\n'
  printf '  4) slice      — Step 3: create dependency-ordered ticket slices\n'
  printf '  5) ticketer   — Step 4: generate a draft queue from slices\n'
  printf '  6) realign    — Step 5: approve or minimally repair the draft queue\n'
  printf '  7) apply      — Step 6: import tickets through the selected adapter\n'
  printf '  8) run        — Full pipeline (through apply)\n'
  printf '  9) check      — Report run status, issues, and next steps\n'
  printf ' 10) cancel     — Stop live Lumberhack work for this project\n'
  printf ' 11) update     — Update lumberhack to the latest version\n'
  printf ' 12) install    — Install lumberhack on this machine\n'
  printf ' 13) uninstall  — Remove lumberhack\n'
  printf ' 14) version    — Print the lumberhack version\n'
  printf '\n'
  local choice
  _tty_read choice 'Choose a command [0-14]: '
  printf '\n'
  case "$choice" in
    0|init)           CMD="init"         ;;
    1|scan)           CMD="scan"         ;;
    2|assess)         CMD="assess"       ;;
    3|delegate)       CMD="delegate"     ;;
    4|slice)          CMD="slice"        ;;
    5|ticketer)       CMD="ticketer"     ;;
    6|realign)        CMD="realign"      ;;
    7|apply)          CMD="apply"        ;;
    8|run)            CMD="run"          ;;
    9|check)          CMD="check"        ;;
    10|cancel)        CMD="cancel"       ;;
    11|update)        CMD="update"       ;;
    12|install)       CMD="install"      ;;
    13|uninstall)     CMD="uninstall"    ;;
    14|version)       CMD="version"      ;;
    *)
      printf 'Error: unknown choice: %s\n' "$(_terminal_safe_line "$choice")" >&2
      exit 1
      ;;
  esac
}

# -- Global flags --------------------------------------------------------------
quiet=0

_remaining=()
for _arg in "$@"; do
  case "$_arg" in
    --quiet|-q) quiet=1 ;;
    *)          _remaining+=("$_arg") ;;
  esac
done
set -- "${_remaining[@]+"${_remaining[@]}"}"

# -- Normalise command ---------------------------------------------------------
CMD="${1:-}"
shift || true

case "$CMD" in
  install)           CMD="install"      ;;
  uninstall)         CMD="uninstall"    ;;
  init)              CMD="init"         ;;
  update)            CMD="update"       ;;
  scan)              CMD="scan"         ;;
  assess)            CMD="assess"       ;;
  delegate)          CMD="delegate"     ;;
  slice)             CMD="slice"        ;;
  ticketer)          CMD="ticketer"     ;;
  realign)           CMD="realign"      ;;
  apply)             CMD="apply"        ;;
  run)               CMD="run"          ;;
  check)             CMD="check"        ;;
  cancel)            CMD="cancel"       ;;
  version|--version|-v)
    if [[ $# -gt 0 ]]; then
      case "$1" in
        -*)
          printf 'Error: unknown option for version: %s\n' "$(_terminal_safe_line "$1")" >&2
          ;;
        *)
          printf 'Error: unexpected argument for version: %s\n' "$(_terminal_safe_line "$1")" >&2
          ;;
      esac
      exit 1
    fi
    _print_version
    exit 0
    ;;
  help|--help|-h)
    _show_help
    exit 0
    ;;
  "")
    _show_menu
    ;;
  *)
    printf 'Error: unknown command: %s\n' "$(_terminal_safe_line "$CMD")" >&2
    printf 'Run "lumberhack help" for available commands.\n' >&2
    exit 1
    ;;
esac

# -- Dispatch ------------------------------------------------------------------
if [[ "$quiet" == "1" ]]; then
  exec "${BASH:-bash}" "$LUMBERHACK_DIR/${CMD}.sh" --quiet "$@"
fi
exec "${BASH:-bash}" "$LUMBERHACK_DIR/${CMD}.sh" "$@"
