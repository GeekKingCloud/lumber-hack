#!/usr/bin/env bats
# tests/unit/uninstall.bats — tests for uninstall.sh

setup() {
  TEST_ROOT="$(mktemp -d)"
  HOME_DIR="$TEST_ROOT/home"
  mkdir -p "$HOME_DIR/.local/bin" "$HOME_DIR/lumber-hack"
  touch "$HOME_DIR/.local/bin/lumberhack" "$HOME_DIR/.local/bin/lumber" "$HOME_DIR/.local/bin/lh" "$HOME_DIR/.local/bin/lumber-hack"
  touch "$HOME_DIR/.local/bin/lumberhack.cmd" "$HOME_DIR/.local/bin/lumber.cmd" "$HOME_DIR/.local/bin/lh.cmd" "$HOME_DIR/.local/bin/lumber-hack.cmd"
}

teardown() {
  [[ -n "${TEST_ROOT:-}" ]] && rm -rf "$TEST_ROOT"
}

@test "uninstall removes launcher but keeps install directory without tty confirmation" {
  run env \
    HOME="$HOME_DIR" \
    bash "$BATS_TEST_DIRNAME/../../uninstall.sh" --quiet

  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ ! -e "$HOME_DIR/.local/bin/lumberhack" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lumber" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lh" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lumber-hack" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lumberhack.cmd" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lumber.cmd" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lh.cmd" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lumber-hack.cmd" ]]
  [[ -d "$HOME_DIR/lumber-hack" ]]
}

@test "uninstall succeeds when the launcher is already absent" {
  rm -f "$HOME_DIR/.local/bin/lumberhack" "$HOME_DIR/.local/bin/lumber" "$HOME_DIR/.local/bin/lh" "$HOME_DIR/.local/bin/lumber-hack"
  rm -f "$HOME_DIR/.local/bin/lumberhack.cmd" "$HOME_DIR/.local/bin/lumber.cmd" "$HOME_DIR/.local/bin/lh.cmd" "$HOME_DIR/.local/bin/lumber-hack.cmd"

  run env \
    HOME="$HOME_DIR" \
    bash "$BATS_TEST_DIRNAME/../../uninstall.sh" --quiet

  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ ! -e "$HOME_DIR/.local/bin/lumberhack" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lumber" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lh" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lumber-hack" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lumberhack.cmd" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lumber.cmd" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lh.cmd" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lumber-hack.cmd" ]]
  [[ -d "$HOME_DIR/lumber-hack" ]]
}

@test "uninstall succeeds when the install directory is already absent" {
  rm -rf "$HOME_DIR/lumber-hack"

  run env \
    HOME="$HOME_DIR" \
    bash "$BATS_TEST_DIRNAME/../../uninstall.sh" --quiet

  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ ! -e "$HOME_DIR/.local/bin/lumberhack" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lumber" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lh" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lumber-hack" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lumberhack.cmd" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lumber.cmd" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lh.cmd" ]]
  [[ ! -e "$HOME_DIR/.local/bin/lumber-hack.cmd" ]]
  [[ ! -d "$HOME_DIR/lumber-hack" ]]
}

@test "uninstall --help prints usage without removing launchers" {
  run bash "$BATS_TEST_DIRNAME/../../uninstall.sh" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
  [[ "$output" == *"lumberhack uninstall"* ]]
  [[ "$output" == *"Aliases: leave, purge"* ]]
  [[ -e "$HOME_DIR/.local/bin/lumberhack" ]]
  [[ -e "$HOME_DIR/.local/bin/lumberhack.cmd" ]]
  [[ -d "$HOME_DIR/lumber-hack" ]]
}

@test "uninstall rejects json flags" {
  run bash "$BATS_TEST_DIRNAME/../../uninstall.sh" --json
  [ "$status" -eq 1 ]
  [[ "$output" == *'Error: unknown option "--json".'* ]]

  run bash "$BATS_TEST_DIRNAME/../../uninstall.sh" -j
  [ "$status" -eq 1 ]
  [[ "$output" == *'Error: unknown option "-j".'* ]]
}

@test "uninstall unknown option strips terminal controls from human error" {
  run bash "$BATS_TEST_DIRNAME/../../uninstall.sh" $'--bad\e]52;c;SGVsbG8=\aopt'
  [ "$status" -ne 0 ]
  [[ "$output" == *"--badopt"* ]]
  [[ "$output" != *$'\e'* ]]
  [[ "$output" != *$'\a'* ]]
}
