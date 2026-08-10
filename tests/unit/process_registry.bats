#!/usr/bin/env bats
# tests/unit/process_registry.bats — process registry platform helpers

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  _load_config "$TEST_PROJECT_DIR"
}

teardown() {
  teardown_project
}

@test "process signal helpers define explicit platform handlers" {
  declare -F _signal_pid_tree_windows >/dev/null
  declare -F _signal_pid_tree_macos >/dev/null
  declare -F _signal_pid_tree_linux >/dev/null
  declare -F _signal_pid_tree_unix >/dev/null
}

@test "process signal dispatch routes through each platform handler" {
  calls_file="$TEST_PROJECT_DIR/calls.txt"

  _signal_pid_tree_windows() { printf 'windows %s %s\n' "$1" "$2" >> "$calls_file"; }
  _signal_pid_tree_macos() { printf 'macos %s %s\n' "$1" "$2" >> "$calls_file"; }
  _signal_pid_tree_linux() { printf 'linux %s %s\n' "$1" "$2" >> "$calls_file"; }
  _signal_pid_tree_unix() { printf 'unix %s %s\n' "$1" "$2" >> "$calls_file"; }

  _process_platform() { printf 'windows'; }
  _signal_pid_tree 101 TERM identity

  _process_platform() { printf 'macos'; }
  _signal_pid_tree 102 TERM identity

  _process_platform() { printf 'linux'; }
  _signal_pid_tree 103 KILL identity

  _process_platform() { printf 'other'; }
  _signal_pid_tree 104 KILL identity

  run cat "$calls_file"

  [ "$status" -eq 0 ]
  [[ "$output" == *"windows 101 TERM"* ]]
  [[ "$output" == *"macos 102 TERM"* ]]
  [[ "$output" == *"linux 103 KILL"* ]]
  [[ "$output" == *"unix 104 KILL"* ]]
}
