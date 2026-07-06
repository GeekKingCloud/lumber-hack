#!/usr/bin/env bash
# install.sh — lumber-hack system installer
#
# Usage:
#   lumberhack install [options]
#   bash install.sh [options]  # with Bash 4.3+
#
# Install from the canonical repository:
#   Linux/Git Bash:
#     curl -fsSL https://raw.githubusercontent.com/GeekKingCloud/lumber-hack/main/install.sh | bash
#   macOS:
#     brew install bash jq git
#     curl -fsSL https://raw.githubusercontent.com/GeekKingCloud/lumber-hack/main/install.sh | "$(brew --prefix)/bin/bash"
#
# Or run directly after cloning:
#   bash install.sh                         # Linux/Git Bash
#   "$(brew --prefix)/bin/bash" install.sh  # macOS
#
# Options:
#   --quiet|-q  Suppress human-readable output
#   --help|-h   Show install usage help and exit
#
# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

REPO="https://github.com/GeekKingCloud/lumber-hack.git"
INSTALL_DIR="$HOME/lumber-hack"
BIN_DIR="$HOME/.local/bin"
SCRIPT_SOURCE="${BASH_SOURCE[0]}"
SCRIPT_DIR="${SCRIPT_SOURCE%/*}"
[[ "$SCRIPT_DIR" == "$SCRIPT_SOURCE" ]] && SCRIPT_DIR="."
SCRIPT_DIR="$(cd "$SCRIPT_DIR" && pwd)"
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

require_modern_bash() {
  local major="${BASH_VERSINFO[0]:-0}"
  local minor="${BASH_VERSINFO[1]:-0}"

  if (( major > 4 || (major == 4 && minor >= 3) )); then
    return 0
  fi

  printf 'Error: lumber-hack requires Bash 4.3 or newer; current shell is Bash %s.\n' "${BASH_VERSION:-unknown}" >&2
  printf 'On macOS, install modern Bash with: brew install bash\n' >&2
  printf 'Then run the installer with: "$(brew --prefix)/bin/bash" install.sh\n' >&2
  printf 'For curl installs, use: curl -fsSL https://raw.githubusercontent.com/GeekKingCloud/lumber-hack/main/install.sh | "$(brew --prefix)/bin/bash"\n' >&2
  exit 1
}

require_modern_bash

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

is_package_install() {
  [[ -f "$SCRIPT_DIR/package.json" && ! -d "$SCRIPT_DIR/.git" ]]
}

write_windows_cmd_wrapper() {
  local command_name="$1"
  local target_script="$2"
  local bash_path=''
  local target_path=''
  local git_root=''
  local git_bash_path=''
  local git_bash_unix=''

  if ! command -v cygpath > /dev/null 2>&1; then
    return 0
  fi

  git_root="$(cygpath -w /)"
  git_bash_path="${git_root}\\bin\\bash.exe"
  git_bash_unix="$(cygpath -u "$git_bash_path" 2>/dev/null || true)"
  if [[ -n "$git_bash_unix" && -x "$git_bash_unix" ]]; then
    bash_path="$git_bash_path"
  else
    bash_path="$(cygpath -w "$(command -v bash)")"
  fi
  target_path="$(cygpath -w "$target_script")"
  printf '@echo off\r\nsetlocal\r\n"%s" "%s" %%*\r\n' "$bash_path" "$target_path" > "$BIN_DIR/$command_name.cmd"
}

_outf '\n'
_outf '+--------------------------------------------------+\n'
_outf '|          lumber-hack — installer                  |\n'
_outf '+--------------------------------------------------+\n'
_outf '\n'

if is_package_install; then
  _outf '  This looks like a package-manager install.\n'
  _outf '  lumber-hack is already installed through the package manager.\n'
  _outf '  Update or reinstall with one of:\n\n'
  _outf '    bun update -g lumber-hack\n'
  _outf '    npm update -g lumber-hack\n'
  _outf '    bun install -g lumber-hack\n'
  _outf '    npm install -g lumber-hack\n\n'
  _outf '  Run "lumberhack init" inside a project directory to get started.\n\n'
  exit 0
fi

# ── Dependencies ──────────────────────────────────────────────────────────────
for _dep in bash git jq; do
  if ! command -v "$_dep" > /dev/null 2>&1; then
    printf 'Error: %s is required but not installed.\n' "$_dep" >&2
    case "$_dep" in
      bash) printf '       Install a Bash terminal environment and re-run the installer.\n' >&2 ;;
      git)  printf '       https://git-scm.com/downloads\n'           >&2 ;;
      jq)   printf '       https://jqlang.github.io/jq/download/\n'   >&2 ;;
    esac
    exit 1
  fi
done

# ── Install or update ─────────────────────────────────────────────────────────
if [[ -d "$INSTALL_DIR/.git" ]]; then
  _outf 'Updating existing install at %s...\n' "$INSTALL_DIR"
  git -C "$INSTALL_DIR" pull --ff-only
  _outf '\n  [OK] lumber-hack updated.\n'
else
  _outf 'Installing to %s...\n' "$INSTALL_DIR"
  git clone --filter=blob:none --sparse "$REPO" "$INSTALL_DIR"
  git -C "$INSTALL_DIR" sparse-checkout set --no-cone \
    '/*' '!tests' '!.github' '!CHANGELOG.md'
  _outf '\n  [OK] lumber-hack cloned.\n'
fi

# ── Create bin wrappers ───────────────────────────────────────────────────────
mkdir -p "$BIN_DIR"
chmod +x "$INSTALL_DIR/lumber-hack.sh"
for _cmd in lumberhack lumber lh lumber-hack; do
  printf '#!/usr/bin/env bash\nexec "%s/lumber-hack.sh" "$@"\n' "$INSTALL_DIR" > "$BIN_DIR/$_cmd"
  chmod +x "$BIN_DIR/$_cmd"
  write_windows_cmd_wrapper "$_cmd" "$INSTALL_DIR/lumber-hack.sh"
done
_outf '  [OK] Installed: %s/{lumberhack,lumber,lh,lumber-hack}\n' "$BIN_DIR"
if [[ -f "$BIN_DIR/lumberhack.cmd" || -f "$BIN_DIR/lumber.cmd" || -f "$BIN_DIR/lh.cmd" || -f "$BIN_DIR/lumber-hack.cmd" ]]; then
  _outf '  [OK] Installed: %s/{lumberhack.cmd,lumber.cmd,lh.cmd,lumber-hack.cmd}\n' "$BIN_DIR"
fi

# ── PATH test ─────────────────────────────────────────────────────────────────
if ! command -v lumberhack > /dev/null 2>&1; then
  _outf '\n  Note: %s is not in your PATH.\n' "$BIN_DIR"
  _outf '  Add it to your shell config:\n\n'
  _outf '    echo '\''export PATH="$HOME/.local/bin:$PATH"'\'' >> ~/.bashrc && source ~/.bashrc\n'
  _outf '  or:\n'
  _outf '    echo '\''export PATH="$HOME/.local/bin:$PATH"'\'' >> ~/.zshrc  && source ~/.zshrc\n'
fi

_outf '\n  Run "lumberhack init" inside a project directory to get started.\n\n'
