#!/usr/bin/env bats
# tests/unit/install.bats — tests for install.sh

setup() {
  TEST_ROOT="$(mktemp -d)"
  MOCKBIN="$TEST_ROOT/mockbin"
  mkdir -p "$MOCKBIN"

  cat > "$MOCKBIN/git" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ -n "${INSTALL_TEST_GIT_LOG:-}" ]]; then
  printf '%s\n' "$*" >> "$INSTALL_TEST_GIT_LOG"
fi
case "${1:-}" in
  clone)
    dest="${@: -1}"
    mkdir -p "$dest/.git"
    cat > "$dest/lumber-hack.sh" <<'INNER'
#!/usr/bin/env bash
exit 0
INNER
    chmod +x "$dest/lumber-hack.sh"
    ;;
  -C)
    shift 2
    case "${1:-}" in
      pull|sparse-checkout)
        exit 0
        ;;
      *)
        exit 0
        ;;
    esac
    ;;
  *)
    exit 0
    ;;
esac
EOF
  chmod +x "$MOCKBIN/git"

  cat > "$MOCKBIN/jq" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$MOCKBIN/jq"

  cat > "$MOCKBIN/cygpath" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-w" ]]; then
  printf '%s\n' "${2:-}"
else
  printf '%s\n' "${1:-}"
fi
EOF
  chmod +x "$MOCKBIN/cygpath"

  cat > "$MOCKBIN/mkdir" <<'EOF'
#!/usr/bin/env bash
exec /bin/mkdir "$@"
EOF
  chmod +x "$MOCKBIN/mkdir"

  cat > "$MOCKBIN/chmod" <<'EOF'
#!/usr/bin/env bash
exec /bin/chmod "$@"
EOF
  chmod +x "$MOCKBIN/chmod"
}

teardown() {
  [[ -n "${TEST_ROOT:-}" ]] && rm -rf "$TEST_ROOT"
}

@test "install creates dispatch binaries under HOME-local bin dir" {
  home="$TEST_ROOT/home"

  run env \
    HOME="$home" \
    PATH="$MOCKBIN:/usr/bin:/bin" \
    bash "$BATS_TEST_DIRNAME/../../install.sh" --quiet

  [ "$status" -eq 0 ]
  [[ -f "$home/.local/bin/lumberhack" ]]
  [[ -f "$home/.local/bin/lumber" ]]
  [[ -f "$home/.local/bin/lh" ]]
  [[ -f "$home/.local/bin/lumber-hack" ]]
  [[ -f "$home/.local/bin/lumberhack.cmd" ]]
  [[ -f "$home/.local/bin/lumber.cmd" ]]
  [[ -f "$home/.local/bin/lh.cmd" ]]
  [[ -f "$home/.local/bin/lumber-hack.cmd" ]]
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lumberhack"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lumber"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lh"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lumber-hack"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lumberhack.cmd"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lumber.cmd"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lh.cmd"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lumber-hack.cmd"
}

@test "install succeeds from a local clone path without curl on PATH" {
  home="$TEST_ROOT/home-no-curl"

  run env \
    HOME="$home" \
    PATH="$MOCKBIN:/bin" \
    bash "$BATS_TEST_DIRNAME/../../install.sh" --quiet

  [ "$status" -eq 0 ]
  [[ -f "$home/.local/bin/lumberhack" ]]
  [[ -f "$home/.local/bin/lumber" ]]
  [[ -f "$home/.local/bin/lh" ]]
  [[ -f "$home/.local/bin/lumber-hack" ]]
  [[ -f "$home/.local/bin/lumberhack.cmd" ]]
  [[ -f "$home/.local/bin/lumber.cmd" ]]
  [[ -f "$home/.local/bin/lh.cmd" ]]
  [[ -f "$home/.local/bin/lumber-hack.cmd" ]]
}

@test "install updates an existing checkout instead of cloning again" {
  home="$TEST_ROOT/home-existing"
  git_log="$TEST_ROOT/git.log"
  mkdir -p "$home/lumber-hack/.git"
  cat > "$home/lumber-hack/lumber-hack.sh" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod +x "$home/lumber-hack/lumber-hack.sh"

  run env \
    HOME="$home" \
    PATH="$MOCKBIN:/usr/bin:/bin" \
    INSTALL_TEST_GIT_LOG="$git_log" \
    bash "$BATS_TEST_DIRNAME/../../install.sh" --quiet

  [ "$status" -eq 0 ]
  grep -q 'pull --ff-only$' "$git_log"
  ! grep -q '^clone ' "$git_log"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lumberhack"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lumber"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lh"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lumber-hack"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lumberhack.cmd"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lumber.cmd"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lh.cmd"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lumber-hack.cmd"
}

@test "install detects package-manager installs before dependency checks" {
  package_dir="$TEST_ROOT/package-install"
  mkdir -p "$package_dir"
  cp "$BATS_TEST_DIRNAME/../../install.sh" "$package_dir/install.sh"
  printf '{"name":"lumber-hack"}\n' > "$package_dir/package.json"

  cat > "$TEST_ROOT/missing-git-jq.bashenv" <<'EOF'
command() {
  if [[ "${1:-}" == "-v" && ( "${2:-}" == "git" || "${2:-}" == "jq" ) ]]; then
    return 1
  fi
  builtin command "$@"
}
EOF

  run env \
    BASH_ENV="$TEST_ROOT/missing-git-jq.bashenv" \
    PATH="/usr/bin:/bin" \
    bash "$package_dir/install.sh"

  [ "$status" -eq 0 ]
  [[ "$output" == *"package-manager install"* ]]
  [[ "$output" == *"npm install -g lumber-hack"* ]]
}

@test "install overwrites existing launcher collisions with the current dispatcher" {
  home="$TEST_ROOT/home-collision"
  mkdir -p "$home/.local/bin"
  printf 'old launcher\n' > "$home/.local/bin/lumberhack"
  printf 'old launcher\n' > "$home/.local/bin/lumber"
  printf 'old launcher\n' > "$home/.local/bin/lh"
  printf 'old launcher\n' > "$home/.local/bin/lumber-hack"
  printf 'old launcher\n' > "$home/.local/bin/lumberhack.cmd"
  printf 'old launcher\n' > "$home/.local/bin/lumber.cmd"
  printf 'old launcher\n' > "$home/.local/bin/lh.cmd"
  printf 'old launcher\n' > "$home/.local/bin/lumber-hack.cmd"

  run env \
    HOME="$home" \
    PATH="$MOCKBIN:/usr/bin:/bin" \
    bash "$BATS_TEST_DIRNAME/../../install.sh" --quiet

  [ "$status" -eq 0 ]
  ! grep -q 'old launcher' "$home/.local/bin/lumberhack"
  ! grep -q 'old launcher' "$home/.local/bin/lumber"
  ! grep -q 'old launcher' "$home/.local/bin/lh"
  ! grep -q 'old launcher' "$home/.local/bin/lumber-hack"
  ! grep -q 'old launcher' "$home/.local/bin/lumberhack.cmd"
  ! grep -q 'old launcher' "$home/.local/bin/lumber.cmd"
  ! grep -q 'old launcher' "$home/.local/bin/lh.cmd"
  ! grep -q 'old launcher' "$home/.local/bin/lumber-hack.cmd"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lumberhack"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lumber"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lh"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lumber-hack"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lumberhack.cmd"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lumber.cmd"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lh.cmd"
  grep -q "$home/lumber-hack/lumber-hack.sh" "$home/.local/bin/lumber-hack.cmd"
}

@test "install errors when jq is unavailable" {
  cat > "$TEST_ROOT/missing-jq.bashenv" <<'EOF'
command() {
  if [[ "${1:-}" == "-v" && "${2:-}" == "jq" ]]; then
    return 1
  fi
  builtin command "$@"
}
EOF

  run env \
    BASH_ENV="$TEST_ROOT/missing-jq.bashenv" \
    PATH="$MOCKBIN:/usr/bin:/bin" \
    bash "$BATS_TEST_DIRNAME/../../install.sh"

  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: jq is required but not installed."* ]]
  [[ "$output" == *"https://jqlang.github.io/jq/download/"* ]]
}

@test "install --help prints usage without installing" {
  run bash "$BATS_TEST_DIRNAME/../../install.sh" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
  [[ "$output" == *"bash install.sh"* ]]
  [[ "$output" == *"--quiet|-q"* ]]
  [[ "$output" == *"--help|-h"* ]]
}

@test "install rejects json flags" {
  run bash "$BATS_TEST_DIRNAME/../../install.sh" --json
  [ "$status" -eq 1 ]
  [[ "$output" == *'Error: unknown option "--json".'* ]]

  run bash "$BATS_TEST_DIRNAME/../../install.sh" -j
  [ "$status" -eq 1 ]
  [[ "$output" == *'Error: unknown option "-j".'* ]]
}

@test "install unknown option strips terminal controls from human error" {
  run bash "$BATS_TEST_DIRNAME/../../install.sh" $'--bad\e]52;c;SGVsbG8=\aopt'
  [ "$status" -ne 0 ]
  [[ "$output" == *"--badopt"* ]]
  [[ "$output" != *$'\e'* ]]
  [[ "$output" != *$'\a'* ]]
}
