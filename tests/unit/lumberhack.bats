#!/usr/bin/env bats
# tests/unit/lumberhack.bats — dispatcher tests

load '../helpers/setup.bash'

setup() {
  TEST_ROOT="$(mktemp -d)"
  DISPATCHER_DIR="$TEST_ROOT/dispatcher"
  mkdir -p "$DISPATCHER_DIR"

  cp "$LUMBERHACK_DIR/lumberhack.sh" "$DISPATCHER_DIR/lumberhack.sh"
  cp "$LUMBERHACK_DIR/VERSION" "$DISPATCHER_DIR/VERSION"
  chmod +x "$DISPATCHER_DIR/lumberhack.sh"

  for command_name in install uninstall init update scan assess delegate slice ticketer realign apply run check cancel; do
    cat > "$DISPATCHER_DIR/${command_name}.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
printf 'command=%s\n' '${command_name}'
for arg in "\$@"; do
  printf 'arg=%s\n' "\$arg"
done
EOF
    chmod +x "$DISPATCHER_DIR/${command_name}.sh"
  done
}

teardown() {
  [[ -n "${TEST_ROOT:-}" ]] && rm -rf "$TEST_ROOT"
}

@test "help flag prints usage" {
  run bash "$DISPATCHER_DIR/lumberhack.sh" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
}

@test "--help flag prints usage" {
  run bash "$DISPATCHER_DIR/lumberhack.sh" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
}

@test "version command prints repo version" {
  run bash "$DISPATCHER_DIR/lumberhack.sh" version
  [ "$status" -eq 0 ]
  [ "$output" = "lumberhack 1.0.0" ]
}

@test "--version flag prints repo version" {
  run bash "$DISPATCHER_DIR/lumberhack.sh" --version
  [ "$status" -eq 0 ]
  [ "$output" = "lumberhack 1.0.0" ]
}

@test "-v flag prints repo version" {
  run bash "$DISPATCHER_DIR/lumberhack.sh" -v
  [ "$status" -eq 0 ]
  [ "$output" = "lumberhack 1.0.0" ]
}

@test "repo bin/lumberhack wrapper routes to dispatcher" {
  run bash "$LUMBERHACK_DIR/bin/lumberhack" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
}

@test "repo bin/lh wrapper routes to dispatcher" {
  run bash "$LUMBERHACK_DIR/bin/lh" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
}

@test "unknown command exits 1" {
  run bash "$DISPATCHER_DIR/lumberhack.sh" notacommand
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown command"* ]]
}

@test "dispatcher routes every public command to its matching script" {
  for command_name in install uninstall init update scan assess delegate slice ticketer realign apply run check cancel; do
    run bash "$DISPATCHER_DIR/lumberhack.sh" "$command_name" alpha beta
    [ "$status" -eq 0 ]
    [[ "$output" == *"command=$command_name"* ]]
    [[ "$output" == *"arg=alpha"* ]]
    [[ "$output" == *"arg=beta"* ]]
  done
}

@test "dispatcher forwards --quiet explicitly for every public command" {
  for command_name in install uninstall init update scan assess delegate slice ticketer realign apply run check cancel; do
    run bash "$DISPATCHER_DIR/lumberhack.sh" --quiet "$command_name" alpha -q beta
    [ "$status" -eq 0 ]
    [[ "$output" == *"command=$command_name"* ]]
    [[ "$output" == *"arg=--quiet"* ]]
    [[ "$output" == *"arg=alpha"* ]]
    [[ "$output" == *"arg=beta"* ]]
    [[ "$output" != *"arg=-q"* ]]
  done
}

@test "dispatcher leaves json as a command-local argument" {
  for command_name in install uninstall init update scan assess delegate slice ticketer realign apply run check cancel; do
    run bash "$DISPATCHER_DIR/lumberhack.sh" "$command_name" alpha --json beta
    [ "$status" -eq 0 ]
    [[ "$output" == *"command=$command_name"* ]]
    [[ "$output" == *"arg=alpha"* ]]
    [[ "$output" == *"arg=--json"* ]]
    [[ "$output" == *"arg=beta"* ]]
  done
}

@test "dispatcher leaves -j as a command-local argument" {
  for command_name in install uninstall init update scan assess delegate slice ticketer realign apply run check cancel; do
    run bash "$DISPATCHER_DIR/lumberhack.sh" "$command_name" alpha -j beta
    [ "$status" -eq 0 ]
    [[ "$output" == *"command=$command_name"* ]]
    [[ "$output" == *"arg=alpha"* ]]
    [[ "$output" == *"arg=-j"* ]]
    [[ "$output" == *"arg=beta"* ]]
  done
}

@test "dispatcher rejects leading json as an unknown command" {
  run bash "$DISPATCHER_DIR/lumberhack.sh" --json scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: unknown command: --json"* ]]
  [[ "$output" == *"Run \"lumberhack help\" for available commands."* ]]
}

@test "dispatcher rejects leading -j as an unknown command" {
  run bash "$DISPATCHER_DIR/lumberhack.sh" -j scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: unknown command: -j"* ]]
  [[ "$output" == *"Run \"lumberhack help\" for available commands."* ]]
}
