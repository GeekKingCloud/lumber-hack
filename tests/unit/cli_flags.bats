#!/usr/bin/env bats
# tests/unit/cli_flags.bats — command-local CLI flag contract tests

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
}

teardown() {
  teardown_project
}

assert_rejects() {
  local expected="$1"
  shift

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" "$@"
  [ "$status" -eq 1 ]
  [[ "$output" == *"$expected"* ]]
}

assert_script_rejects() {
  local expected="$1"
  local command_name="$2"
  shift 2

  run bash "$LUMBERHACK_DIR/${command_name}.sh" "$@"
  [ "$status" -eq 1 ]
  [[ "$output" == *"$expected"* ]]
  [[ "$output" != *"Usage:"* ]]
}

@test "command-local flag parser contract" {
  # Keep this file as focused parser-family coverage for contracts that span
  # command files.
  for command_name in scan assess delegate slice ticket realign apply run check cancel clean update version; do
    assert_rejects "Error: unknown option for ${command_name}: -j" "$command_name" -j
  done
  for command_name in init install uninstall; do
    assert_rejects 'Error: unknown option "-j".' "$command_name" -j
  done

  for command_name in scan assess delegate slice ticket realign apply run cancel clean; do
    assert_script_rejects "Error: unknown option for ${command_name}: -j" "$command_name" -j --help
  done

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet help
  [ "$status" -eq 0 ]

  for command_name in scan cancel clean; do
    run bash "$LUMBERHACK_DIR/${command_name}.sh" --quiet --json --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"Usage:"* ]]
  done

  non_project_dir="$TEST_PROJECT_DIR/non-project"
  mkdir -p "$non_project_dir"
  for command_name in delegate run cancel clean; do
    run bash -c 'cd "$1" && bash "$2/lumber-hack.sh" "$3" --help' _ "$non_project_dir" "$LUMBERHACK_DIR" "$command_name"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Usage:"* ]]
  done

  assert_rejects "Error: unknown option for scan: --deep" scan --deep
  assert_rejects "Error: unknown option for assess: --force" assess --force
  assert_rejects "Error: unknown option for delegate: --force" delegate --force
  assert_rejects "Error: unknown option for run: --noapply" run --noapply
  assert_rejects "Error: unknown option for apply: --adapter" apply --adapter test_ticket_manager

  for command_name in apply delegate slice ticket realign cancel clean; do
    assert_rejects "Error: unexpected argument for ${command_name}: stray" "$command_name" stray
    assert_script_rejects "Error: unexpected argument for ${command_name}: stray" "$command_name" stray --help
  done

  assert_script_rejects "Error: scan does not accept a concept." scan stray --help

  for command_name in update; do
    assert_rejects "Error: unexpected argument for ${command_name}: stray" "$command_name" stray
  done
  for command_name in install uninstall; do
    assert_rejects 'Error: unexpected argument "stray".' "$command_name" stray
  done

  assert_rejects 'Error: unexpected argument "stray".' init stray
}
