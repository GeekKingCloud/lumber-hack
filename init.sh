#!/usr/bin/env bash
# init.sh — Initialise .lumber-hack/ in the current project
#
# Usage:
#   lumberhack init
#
# Aliases: plant, boot

# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/helpers.sh"
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/init_config.sh"
quiet=0
for _a in "$@"; do
  case "$_a" in
    --quiet|-q)
      quiet=1
      ;;
    --help|-h|--json)
      printf 'Error: unknown option for init: %s\n' "$_a" >&2
      exit 1
      ;;
    -*)
      printf 'Error: unknown option for init: %s\n' "$_a" >&2
      exit 1
      ;;
    *)
      printf 'Error: unexpected argument for init: %s\n' "$_a" >&2
      exit 1
      ;;
  esac
done
_configure_output_mode "$quiet" 0

project_root="$(pwd)"

# ── Already initialised ───────────────────────────────────────────────────────
if [[ -d "$project_root/.lumber-hack" ]]; then
  if [[ "$quiet" == "1" ]]; then
    exec bash "$LUMBERHACK_DIR/update.sh" --quiet
  fi
  exec bash "$LUMBERHACK_DIR/update.sh"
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

_outf '\n  Ready. Run "lumberhack scan" to start.\n\n'
