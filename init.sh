#!/usr/bin/env bash
# init.sh — Initialise .lumber-hack/ in the current project
#
# Usage:
#   lumberhack init [options]
#
# Aliases: plant, boot
#
# Options:
#   --quiet|-q  Suppress human-readable output
#   --help|-h   Show init usage help and exit

# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/helpers.sh"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/init_config.sh"

safe_arg() {
  printf '%s' "$1" |
    LC_ALL=C sed -E $'s/\x1B\\][^\x07\x1B]*(\x07|\x1B\\\\)//g; s/\x1B[P_^X][^\x1B]*(\x1B\\\\)//g; s/\x1B\\[[0-?]*[ -/]*[@-~]//g; s/\x1B\\].*//g; s/\x1B[P_^X].*//g; s/\x1B[@-Z\\\\-_]//g; s/\x1B//g' |
    tr '\r\n\t' '   '
}

quiet=0
for _a in "$@"; do
  case "$_a" in
    --quiet|-q)
      quiet=1
      ;;
    --help|-h)
      _show_help "${BASH_SOURCE[0]}"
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
_configure_output_mode "$quiet" 0

project_root="$(pwd)"
PROJECT_ROOT="$project_root"
export PROJECT_ROOT

# ── Already initialised ───────────────────────────────────────────────────────
if [[ -d "$project_root/.lumber-hack" ]]; then
  if [[ "$quiet" == "1" ]]; then
    exec "$BASH" "$LUMBERHACK_DIR/update.sh" --quiet
  fi
  exec "$BASH" "$LUMBERHACK_DIR/update.sh"
fi

# ── Init running ──────────────────────────────────────────────────────────────
print_banner "lumber-hack — init"
_outf '  Project: %s\n\n' "$project_root"

_load_config "$project_root"

[[ -d "$LH_DIR" ]]      && _lh=OK || _lh=CREATED
_ensure_dirs
_acquire_project_command_lock "init"
_outf '  [%s]  .lumber-hack/\n' "$_lh"

[[ -f "$CONFIG_FILE" ]] && _cfg=OK || _cfg=CREATED
_ensure_config "$CONFIG_FILE"
_outf '  [%s]  .lumber-hack/config.env\n' "$_cfg"

# ── Interactive configuration ─────────────────────────────────────────────────
if [[ -t 0 ]]; then
  _outf '\n'
  _outf '\n'
  _init_configure_adapters "$CONFIG_FILE"
fi

# ── .gitignore ────────────────────────────────────────────────────────────────
GITIGNORE="$project_root/.gitignore"
[[ -f "$GITIGNORE" ]] || touch "$GITIGNORE"
grep -qF '.lumber-hack/config.env'      "$GITIGNORE" || printf '.lumber-hack/config.env\n'      >> "$GITIGNORE"
_outf '  [OK]  .gitignore\n'

_outf '\n  Ready. Run "lumberhack run" to start.\n\n'
