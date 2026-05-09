#!/usr/bin/env bash
# install.sh — lumberhack system installer
#
# Usage:
#   curl -fsSL https://raw.githubusercontent.com/GeekKingCloud/lumberhack/main/install.sh | bash
#
# Or run directly after cloning:
#   bash install.sh
#
# -- Setup ---------------------------------------------------------------------
set -euo pipefail

REPO="https://github.com/GeekKingCloud/lumberhack.git"
INSTALL_DIR="$HOME/.lumberhack"
BIN_DIR="$HOME/.local/bin"
quiet=0

require_modern_bash() {
  local major="${BASH_VERSINFO[0]:-0}"
  local minor="${BASH_VERSINFO[1]:-0}"

  if (( major > 4 || (major == 4 && minor >= 3) )); then
    return 0
  fi

  printf 'Error: Lumberhack requires Bash 4.3 or newer; current shell is Bash %s.\n' "${BASH_VERSION:-unknown}" >&2
  printf 'On macOS, install modern Bash with: brew install bash\n' >&2
  printf 'Then run the installer with: "$(brew --prefix)/bin/bash" install.sh\n' >&2
  printf 'For curl installs, use: curl -fsSL https://raw.githubusercontent.com/GeekKingCloud/lumberhack/main/install.sh | "$(brew --prefix)/bin/bash"\n' >&2
  exit 1
}

require_modern_bash

for _a in "$@"; do
  case "$_a" in
    --quiet|-q)
      quiet=1
      ;;
    --help|-h|--json)
      printf 'Error: unknown option for install: %s\n' "$_a" >&2
      exit 1
      ;;
    -*)
      printf 'Error: unknown option for install: %s\n' "$_a" >&2
      exit 1
      ;;
    *)
      printf 'Error: unexpected argument for install: %s\n' "$_a" >&2
      exit 1
      ;;
  esac
done

# -- Output helpers ------------------------------------------------------------
_outf() {
  [[ "$quiet" == "1" ]] || printf "$@"
}

shell_quote() {
  local value="${1//\'/\'\\\'\'}"
  printf "'%s'" "$value"
}

cmd_escape_path() {
  local value="${1//%/%%}"
  printf '%s' "$value"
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
  bash_path="$(cmd_escape_path "$bash_path")"
  target_path="$(cmd_escape_path "$target_path")"
  printf '@echo off\r\nsetlocal\r\n"%s" "%s" %%*\r\n' "$bash_path" "$target_path" > "$BIN_DIR/$command_name.cmd"
}

_outf '\n'
_outf '+--------------------------------------------------+\n'
_outf '|          lumberhack — installer                  |\n'
_outf '+--------------------------------------------------+\n'
_outf '\n'

# -- Dependencies --------------------------------------------------------------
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

# -- Install or update ---------------------------------------------------------
if [[ -d "$INSTALL_DIR/.git" ]]; then
  _outf 'Updating existing install at %s...\n' "$INSTALL_DIR"
  git -C "$INSTALL_DIR" pull --ff-only
  _outf '\n  [OK] lumberhack updated.\n'
else
  _outf 'Installing to %s...\n' "$INSTALL_DIR"
  git clone --filter=blob:none --sparse "$REPO" "$INSTALL_DIR"
  git -C "$INSTALL_DIR" sparse-checkout set --no-cone \
    '/*' '!tests' '!.github' '!CHANGELOG.md'
  _outf '\n  [OK] lumberhack cloned.\n'
fi

# -- Create bin wrappers -------------------------------------------------------
mkdir -p "$BIN_DIR"
chmod +x "$INSTALL_DIR/lumberhack.sh"
for _cmd in lumberhack lh; do
  printf '#!/usr/bin/env bash\nexec %s "$@"\n' "$(shell_quote "$INSTALL_DIR/lumberhack.sh")" > "$BIN_DIR/$_cmd"
  chmod +x "$BIN_DIR/$_cmd"
  write_windows_cmd_wrapper "$_cmd" "$INSTALL_DIR/lumberhack.sh"
done
_outf '  [OK] Installed: %s/{lumberhack,lh}\n' "$BIN_DIR"
if [[ -f "$BIN_DIR/lumberhack.cmd" || -f "$BIN_DIR/lh.cmd" ]]; then
  _outf '  [OK] Installed: %s/{lumberhack.cmd,lh.cmd}\n' "$BIN_DIR"
fi

# -- PATH test -----------------------------------------------------------------
if ! command -v lumberhack > /dev/null 2>&1; then
  _outf '\n  Note: %s is not in your PATH.\n' "$BIN_DIR"
  _outf '  Add it to your shell config:\n\n'
  _outf '    echo '\''export PATH="$HOME/.local/bin:$PATH"'\'' >> ~/.bashrc && source ~/.bashrc\n'
  _outf '  or:\n'
  _outf '    echo '\''export PATH="$HOME/.local/bin:$PATH"'\'' >> ~/.zshrc  && source ~/.zshrc\n'
fi

_outf '\n  Run "lumberhack init" inside a project directory to get started.\n\n'
