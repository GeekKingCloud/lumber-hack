#!/usr/bin/env bash
# lumber-hack — guided planning and ticket-generation CLI

set -euo pipefail

LUMBERHACK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

require_modern_bash() {
  local major="${BASH_VERSINFO[0]:-0}"
  local minor="${BASH_VERSINFO[1]:-0}"

  if (( major > 4 || (major == 4 && minor >= 3) )); then
    return 0
  fi

  printf 'Error: lumber-hack requires Bash 4.3 or newer; current shell is Bash %s.\n' "${BASH_VERSION:-unknown}" >&2
  printf 'On macOS, install modern Bash with: brew install bash\n' >&2
  printf 'Then run lumber-hack with: "$(brew --prefix)/bin/bash" lumber-hack.sh\n' >&2
  exit 1
}

require_modern_bash

_print_version() {
  local version=''
  IFS= read -r version < "$LUMBERHACK_DIR/VERSION"
  printf 'lumber-hack %s\n' "$version"
}

_show_help() {
  cat "$LUMBERHACK_DIR/funcs/help/lumber-hack.txt"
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

_show_menu() {
  if ! _stdin_is_tty; then
    printf 'Error: a command is required in non-interactive mode.\n' >&2
    printf 'Run "lumberhack help" for available commands.\n' >&2
    exit 1
  fi
  printf '\n'
  printf '+--------------------------------------------------+\n'
  printf '|            lumber-hack — Menu                    |\n'
  printf '+--------------------------------------------------+\n'
  printf '\n'
  printf '  0) init       | plant     | boot       — Initialise .lumber-hack/ in current directory\n'
  printf '  1) run        | hew       | execute    — Guided full pipeline through apply\n'
  printf '  2) resume     | redouble  | unpause    — Reconstruct bounded metadata, then resume a run\n'
  printf '  3) retry      | salvage   | stim       — Create a new run from validated planning lineage\n'
  printf '  4) clean      | mulch     | sweep      — Archive inactive runs without changing tickets\n'
  printf '  5) check      | inspect   | ping       — Report run status, issues, and next steps\n'
  printf '  6) cancel     | stump     | terminate  — Stop live lumber-hack work recorded for this project\n'
  printf '  7) update     | whet      | patch      — Update lumber-hack to the latest version\n'
  printf '  8) install                             — Install lumber-hack on this machine\n'
  printf '  9) uninstall  | leave     | purge      — Remove lumber-hack\n'
  printf '  10) version                            — Print the lumber-hack version\n'
  printf '\n'
  local choice
  _tty_read choice 'Choose a command [0-10]: '
  printf '\n'
  case "$choice" in
    0|init|plant|boot)         CMD="init"       ;;
    1|run|hew|execute)         CMD="run"        ;;
    2|resume|redouble|unpause) CMD="resume"     ;;
    3|retry|salvage|stim)      CMD="retry"      ;;
    4|clean|mulch|sweep)       CMD="clean"      ;;
    5|check|inspect|ping)      CMD="check"      ;;
    6|cancel|stump|terminate)  CMD="cancel"     ;;
    7|update|whet|patch)       CMD="update"     ;;
    8|install)                 CMD="install"    ;;
    9|uninstall|leave|purge)   CMD="uninstall"  ;;
    10|version)                CMD="version"    ;;
    *)
      printf 'Error: unknown choice: %s\n' "$choice" >&2
      exit 1
      ;;
  esac
}

quiet=0

_remaining=()
for _arg in "$@"; do
  case "$_arg" in
    --quiet|-q) quiet=1 ;;
    *)          _remaining+=("$_arg") ;;
  esac
done
set -- "${_remaining[@]+"${_remaining[@]}"}"

CMD="${1:-}"
shift || true

case "$CMD" in
  install)                 CMD="install"    ;;
  uninstall|leave|purge)   CMD="uninstall"  ;;
  init|plant|boot)         CMD="init"       ;;
  update|whet|patch)       CMD="update"     ;;
  run|hew|execute)         CMD="run"        ;;
  resume|redouble|unpause) CMD="resume"     ;;
  retry|salvage|stim)      CMD="retry"      ;;
  clean|mulch|sweep)       CMD="clean"      ;;
  check|inspect|ping)      CMD="check"      ;;
  cancel|stump|terminate)  CMD="cancel"     ;;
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

if [[ "$quiet" == "1" ]]; then
  exec "$BASH" "$LUMBERHACK_DIR/${CMD}.sh" --quiet "$@"
fi
exec "$BASH" "$LUMBERHACK_DIR/${CMD}.sh" "$@"
