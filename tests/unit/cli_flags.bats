#!/usr/bin/env bats
# tests/unit/cli_flags.bats — public CLI and internal-stage flag boundaries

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

assert_internal_stage_rejects() {
  local expected="$1"
  local command_name="$2"
  shift 2

  run bash "$LUMBERHACK_DIR/${command_name}.sh" "$@"
  [ "$status" -eq 1 ]
  [[ "$output" == *"$expected"* ]]
  [[ "$output" != *"Usage:"* ]]
}

@test "command-local flag parser contract" {
  for command_name in update version; do
    assert_rejects "Error: unknown option for ${command_name}: -j" "$command_name" -j
  done
  for command_name in init install uninstall; do
    assert_rejects 'Error: unknown option "-j".' "$command_name" -j
  done

  for command_name in run resume retry check cancel clean; do
    run bash "$LUMBERHACK_DIR/lumber-hack.sh" "$command_name" -j --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"Usage:"* ]]
  done

  for command_name in scan assess delegate slice ticket realign apply; do
    run bash "$LUMBERHACK_DIR/${command_name}.sh" -j --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"--json|-j"* ]]
  done

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet help
  [ "$status" -eq 0 ]

  for command_name in cancel clean; do
    run bash "$LUMBERHACK_DIR/lumber-hack.sh" "$command_name" --quiet --json --help
    [ "$status" -eq 0 ]
    [[ "$output" == *"Usage:"* ]]
  done

  non_project_dir="$TEST_PROJECT_DIR/non-project"
  mkdir -p "$non_project_dir"
  for command_name in run resume retry clean check cancel; do
    run bash -c 'cd "$1" && bash "$2/lumber-hack.sh" "$3" --help' _ "$non_project_dir" "$LUMBERHACK_DIR" "$command_name"
    [ "$status" -eq 0 ]
    [[ "$output" == *"Usage:"* ]]
  done

  assert_rejects "Error: unknown option for run: --noapply" run --noapply

  for command_name in cancel clean; do
    assert_rejects "Error: unexpected argument for ${command_name}: stray" "$command_name" stray
  done

  assert_internal_stage_rejects "Error: unknown option for scan: --deep" scan --deep
  assert_internal_stage_rejects "Error: unknown option for assess: --force" assess --force
  assert_internal_stage_rejects "Error: unknown option for delegate: --force" delegate --force
  assert_internal_stage_rejects "Error: unknown option for apply: --adapter" apply --adapter test_ticket_manager

  for command_name in apply delegate slice ticket realign; do
    assert_internal_stage_rejects "Error: unexpected argument for ${command_name}: stray" "$command_name" stray --help
  done

  assert_internal_stage_rejects "Error: scan does not accept a concept." scan stray --help

  for command_name in update; do
    assert_rejects "Error: unexpected argument for ${command_name}: stray" "$command_name" stray
  done
  for command_name in install uninstall; do
    assert_rejects 'Error: unexpected argument "stray".' "$command_name" stray
  done

  assert_rejects 'Error: unexpected argument "stray".' init stray
}

@test "help: each command prints its packaged text verbatim for both flags" {
  local name flag
  for name in lumber-hack apply assess cancel check clean delegate init install realign resume retry run scan slice ticket uninstall update; do
    cp "$LUMBERHACK_DIR/funcs/help/$name.txt" "$BATS_TEST_TMPDIR/expected"
    case "$name" in assess|delegate|install) printf '\n' >> "$BATS_TEST_TMPDIR/expected" ;; esac
    for flag in --help -h; do
      bash "$LUMBERHACK_DIR/$name.sh" "$flag" > "$BATS_TEST_TMPDIR/actual"
      cmp "$BATS_TEST_TMPDIR/expected" "$BATS_TEST_TMPDIR/actual"
    done
  done
}
