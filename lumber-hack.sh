#!/usr/bin/env bash
# lumber-hack — staged planning and ticket-generation CLI
#
# Usage:
#   lumberhack <command> [options]  Run a command
#   lumberhack                      Show interactive menu
#
# Commands:
#   install    |          |                        — Install lumber-hack on this machine
#   uninstall  | leave    | purge                  — Remove lumber-hack
#   init       | plant    | boot                   — Initialise .lumber-hack/ in current directory
#   update     | whet     | patch                  — Update lumber-hack to the latest version
#   scan       | survey   | probe                  — Step 0: scan codebase and gather requirements
#   assess     | size     | eval                   — Step 1: analyze scope, questions, and requirements
#   delegate   | man      | bounce                 — Step 2: break project into disciplines
#   slice      | chop     | seg                    — Step 3: create dependency-ordered ticket slices
#   ticket     | tag      | map                    — Step 4: generate a draft queue from slices
#   realign    | stack    | sync                   — Step 5: approve or minimally repair the draft queue
#   apply      | haul     | load                   — Step 6: import tickets through the selected adapter
#   run        | hew      | execute                — Full pipeline: steps 0 -> 1 -> 2 -> 3 -> 4 -> 5, then apply
#   check      | inspect  | ping                   — Report run status, issues, and next steps
#   cancel     | stump    | terminate              — Stop live lumber-hack work recorded for this project
#   help       | --help   | -h                     — Print the command menu
#   version    | --version | -v                    — Print the lumber-hack version
#
# Global flags:
#   --quiet    | -q                               — Suppress decorative output
#
# Install:
#   curl -fsSL https://raw.githubusercontent.com/GeekKingCloud/lumber-hack/main/install.sh | bash

# -- Setup ---------------------------------------------------------------------
set -euo pipefail

LUMBERHACK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# -- Helpers -------------------------------------------------------------------
_print_version() {
  local version=''
  IFS= read -r version < "$LUMBERHACK_DIR/VERSION"
  printf 'lumber-hack %s\n' "$version"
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
  printf '|  lumber-hack — Menu                               |\n'
  printf '+--------------------------------------------------+\n'
  printf '\n'
  printf '  0) init       | plant    | boot       — Initialise .lumber-hack/ in current directory\n'
  printf '  1) scan       | survey   | probe      — Step 0: scan codebase and gather requirements\n'
  printf '  2) assess     | size     | eval       — Step 1: analyze scope, questions, and requirements\n'
  printf '  3) delegate   | man      | bounce     — Step 2: break project into disciplines\n'
  printf '  4) slice      | chop     | seg        — Step 3: create dependency-ordered ticket slices\n'
  printf '  5) ticket     | tag      | map        — Step 4: generate a draft queue from slices\n'
  printf '  6) realign    | stack    | sync       — Step 5: approve or minimally repair the draft queue\n'
  printf '  7) apply      | haul     | load       — Step 6: import tickets through the selected adapter\n'
  printf '  8) run        | hew      | execute    — Full pipeline (through apply)\n'
  printf '  9) check      | inspect  | ping       — Report run status, issues, and next steps\n'
  printf ' 10) cancel     | stump    | terminate  — Stop live lumber-hack work for this project\n'
  printf ' 11) update     | whet     | patch      — Update lumber-hack to the latest version\n'
  printf ' 12) install    |          |            — Install lumber-hack on this machine\n'
  printf ' 13) uninstall  | leave    | purge      — Remove lumber-hack\n'
  printf ' 14) version    |          |            — Print the lumber-hack version\n'
  printf '\n'
  local choice
  _tty_read choice 'Choose a command [0-14]: '
  printf '\n'
  case "$choice" in
    0|init|plant|boot)             CMD="init"       ;;
    1|scan|survey|probe)           CMD="scan"       ;;
    2|assess|size|eval)            CMD="assess"     ;;
    3|delegate|man|bounce)         CMD="delegate"   ;;
    4|slice|chop|seg)              CMD="slice"      ;;
    5|ticket|tag|map)              CMD="ticket"     ;;
    6|realign|stack|sync)          CMD="realign"    ;;
    7|apply|haul|load)             CMD="apply"      ;;
    8|run|hew|execute)             CMD="run"        ;;
    9|check|inspect|ping)          CMD="check"      ;;
    10|cancel|stump|terminate)     CMD="cancel"     ;;
    11|update|whet|patch)          CMD="update"     ;;
    12|install)                    CMD="install"    ;;
    13|uninstall|leave|purge)      CMD="uninstall"  ;;
    14|version)                    CMD="version"    ;;
    *)
      printf 'Error: unknown choice: %s\n' "$choice" >&2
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
  install)                    CMD="install"    ;;
  uninstall|leave|purge)      CMD="uninstall"  ;;
  init|plant|boot)            CMD="init"       ;;
  update|whet|patch)          CMD="update"     ;;
  scan|survey|probe)          CMD="scan"       ;;
  assess|size|eval)           CMD="assess"     ;;
  delegate|man|bounce)        CMD="delegate"   ;;
  slice|chop|seg)             CMD="slice"      ;;
  ticket|tag|map)             CMD="ticket"     ;;
  realign|stack|sync)         CMD="realign"    ;;
  apply|haul|load)            CMD="apply"      ;;
  run|hew|execute)            CMD="run"        ;;
  check|inspect|ping)         CMD="check"      ;;
  cancel|stump|terminate)     CMD="cancel"     ;;
  version|--version|-v)
    if [[ $# -gt 0 ]]; then
      case "$1" in
        -*)
          printf 'Error: unknown option for version: %s\n' "$1" >&2
          ;;
        *)
          printf 'Error: unexpected argument for version: %s\n' "$1" >&2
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
    printf 'Error: unknown command: %s\n' "$CMD" >&2
    printf 'Run "lumberhack help" for available commands.\n' >&2
    exit 1
    ;;
esac

# -- Dispatch ------------------------------------------------------------------
if [[ "$quiet" == "1" ]]; then
  exec bash "$LUMBERHACK_DIR/${CMD}.sh" --quiet "$@"
fi
exec bash "$LUMBERHACK_DIR/${CMD}.sh" "$@"
