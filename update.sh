#!/usr/bin/env bash
# update.sh — Pull the latest lumber-hack CLI and sync project files
#
# Usage:
#   lumberhack update [options]
#
# Aliases: whet, patch
#
# Options:
#   --walk       Search parent directories for a project to sync (default: current dir only)
#   --quiet|-q   Suppress human-readable output
#   --help|-h    Show update usage help and exit

# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/helpers.sh"

# ── Help and output mode ──────────────────────────────────────────────────────
quiet=0
walk=false

INSTALL_DIR="$HOME/lumber-hack"
INSTALLER_URL="https://raw.githubusercontent.com/GeekKingCloud/lumber-hack/main/install.sh"

_is_package_install() {
  [[ -f "$LUMBERHACK_DIR/package.json" && ! -d "$LUMBERHACK_DIR/.git" ]]
}

# ── Parse flags ───────────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --walk)
      walk=true
      shift ;;
    --quiet|-q)
      quiet=1
      shift ;;
    --help|-h)
      _show_help "${BASH_SOURCE[0]}"
      exit 0 ;;
    --json)
      _error "unknown option for update: $1" ;;
    -*)
      _error "unknown option for update: $1" ;;
    *)
      _error "unexpected argument for update: $1" ;;
  esac
done
_configure_output_mode "$quiet" 0

print_banner "lumber-hack — update"

# ── Phase 1: CLI self-update ──────────────────────────────────────────────────
_outf '  Phase 1: CLI update\n\n'

if _is_package_install; then
  printf '  [WARN] Automatic CLI update is not available for this install.\n' >&2
  printf '         This looks like a package-manager install.\n' >&2
  printf '         Update with one of:\n' >&2
  printf '           bun update -g lumber-hack\n' >&2
  printf '           npm update -g lumber-hack\n' >&2
  printf '         Project files will still be synced below.\n\n' >&2
elif [[ -d "$INSTALL_DIR/.git" ]]; then
  before=''
  after=''
  before=$(git -C "$INSTALL_DIR" rev-parse HEAD)
  _outf '  Pulling latest from remote...\n'
  git -C "$INSTALL_DIR" pull --ff-only
  after=$(git -C "$INSTALL_DIR" rev-parse HEAD)
  if [[ "$before" == "$after" ]]; then
    _status_ok 'CLI already up to date.'
    _outf '\n'
  else
    _status_ok 'CLI updated. Changes:'
    _outf '\n'
    git -C "$INSTALL_DIR" log --oneline "${before}..${after}" | sed 's/^/    /'
    _outf '\n'
  fi
else
  printf '  [WARN] No git repo at %s.\n' "$INSTALL_DIR" >&2
  printf '         Automatic update is available only for git checkout installs.\n' >&2
  printf '         Re-run manually: curl -fsSL %s | bash\n\n' "$INSTALLER_URL" >&2
fi

# ── Phase 2: Project sync ─────────────────────────────────────────────────────
_outf '  Phase 2: Project sync\n\n'

# Find project root — current dir only by default; walk upward if --walk was passed
project_root=$(_resolve_project "$walk" 2>/dev/null) || true

if [[ -z "$project_root" ]]; then
  _outf '  [SKIP] Not inside a lumber-hack project (no .lumber-hack/ found).\n'
  _outf '         Run "lumberhack init" in a project directory to set one up.\n\n'
  exit 0
fi

_outf '  Project: %s\n\n' "$project_root"

_load_config "$project_root"

# Ensure all data folders exist (creates any missing ones)
_ensure_dirs
_migrate_all_run_artifacts
_outf '  [OK]  .lumber-hack/\n'

# Ensure config file exists (creates from template if missing)
_ensure_config "$CONFIG_FILE"
_outf '  [OK]  .lumber-hack/config.env\n'

_outf '\n  Done.\n\n'
