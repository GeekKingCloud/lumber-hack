#!/usr/bin/env bash
# uninstall.sh — lumber-hack uninstaller
#
# Usage:
#   lumberhack uninstall
#
# Aliases: leave, purge
#
# Options:
#   --quiet|-q  Suppress human-readable output
#   --help|-h   Show uninstall usage help and exit

# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

INSTALL_DIR="$HOME/lumber-hack"
BIN_DIR="$HOME/.local/bin"
quiet=0

show_help() {
  awk 'NR==1{next} /^# ── /{exit} /^#/{sub(/^# ?/,""); print; next} /^[^#]/{exit}' "$0"
}

safe_arg() {
  printf '%s' "$1" |
    LC_ALL=C sed -E $'s/\x1B\\][^\x07\x1B]*(\x07|\x1B\\\\)//g; s/\x1B[P_^X][^\x1B]*(\x1B\\\\)//g; s/\x1B\\[[0-?]*[ -/]*[@-~]//g; s/\x1B\\].*//g; s/\x1B[P_^X].*//g; s/\x1B[@-Z\\\\-_]//g; s/\x1B//g' |
    LC_ALL=C tr '\n\t' '  ' |
    LC_ALL=C tr -d '\000-\010\013\014\015-\037\177'
}

for _a in "$@"; do
  case "$_a" in
    --quiet|-q)
      quiet=1
      ;;
    --help|-h)
      show_help
      exit 0
      ;;
    --json)
      printf 'Error: unknown option "%s".\n' "$(safe_arg "$_a")" >&2
      exit 1
      ;;
    -*)
      printf 'Error: unknown option "%s".\n' "$(safe_arg "$_a")" >&2
      exit 1
      ;;
    *)
      printf 'Error: unexpected argument "%s".\n' "$(safe_arg "$_a")" >&2
      exit 1
      ;;
  esac
done

# ── Output helpers ────────────────────────────────────────────────────────────
_outf() {
  [[ "$quiet" == "1" ]] || printf "$@"
}

_outf '\n'
_outf '+--------------------------------------------------+\n'
_outf '|          lumber-hack — uninstall                  |\n'
_outf '+--------------------------------------------------+\n'
_outf '\n'

# ── Remove bin entries ────────────────────────────────────────────────────────
for _cmd in lumberhack lumber lh lumber-hack lumberhack.cmd lumber.cmd lh.cmd lumber-hack.cmd; do
  if [[ -e "$BIN_DIR/$_cmd" ]]; then
    rm "$BIN_DIR/$_cmd"
    _outf '  [REMOVED]  %s/%s\n' "$BIN_DIR" "$_cmd"
  else
    _outf '  [SKIPPED]  %s/%s (not found)\n' "$BIN_DIR" "$_cmd"
  fi
done

# ── Remove install directory ──────────────────────────────────────────────────
# Optional
if [[ -d "$INSTALL_DIR" ]]; then
  if [[ "$quiet" == "1" ]]; then
    _outf '  [KEPT]     %s\n' "$INSTALL_DIR"
  else
    _outf '\n  Remove install directory %s? [y/N] ' "$INSTALL_DIR"
    ans="n"
    IFS= read -r ans </dev/tty 2>/dev/null || ans="n"
    if [[ "${ans,,}" == "y" ]]; then
      rm -rf "$INSTALL_DIR"
      _outf '  [REMOVED]  %s\n' "$INSTALL_DIR"
    else
      _outf '  [KEPT]     %s\n' "$INSTALL_DIR"
    fi
  fi
fi

_outf '\n  lumber-hack uninstalled.\n'
_outf '  Your project .lumber-hack/ folders are untouched.\n\n'
