#!/usr/bin/env bats
# tests/unit/prints.bats — tests for funcs/output.sh and funcs/prints.sh

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  lumberhack_output_init 0 0
}

teardown() {
  _spinner_stop >/dev/null 2>&1 || true
  lumberhack_output_init 0 0
  teardown_project
}

@test "_outf formats output when not quiet" {
  lumberhack_output_init 0 0

  result=$(_outf "Hello %s, number %d" "World" 42)
  [ "$result" = "Hello World, number 42" ]
}

@test "_outf is silent when quiet" {
  lumberhack_output_init 1 0

  result=$(_outf "Hello %s" "World")
  [ -z "$result" ]
}

@test "print_banner and print_section render decorated headings" {
  lumberhack_output_init 0 0

  output="$(
    {
      print_banner "Phase 2 Banner: Tests & Validation"
      print_section "Execution Memory"
    }
  )"

  [[ "$output" == *"Phase 2 Banner: Tests & Validation"* ]]
  [[ "$output" == *"+--------------------------------------------------+"* ]]
  [[ "$output" == *"Execution Memory"* ]]
}

@test "print helpers are silent in quiet mode" {
  lumberhack_output_init 1 0

  output="$(
    {
      print_banner "Should Not Print"
      print_section "No Output"
    }
  )"

  [ -z "$output" ]
}

@test "_spinner_start and _spinner_stop manage lifecycle and cleanup" {
  spinner_output="${BATS_TEST_TMPDIR}/spinner.out"

  exec 9>&2
  exec 2>"$spinner_output"
  _spinner_start "Syncing queue"
  spinner_pid="$_SPINNER_PID"
  sleep 0.25
  kill -0 "$spinner_pid"
  _spinner_stop
  spinner_pid_after_stop="$_SPINNER_PID"
  exec 2>&9 9>&-

  [[ "$spinner_pid_after_stop" -eq 0 ]]
  if kill -0 "$spinner_pid" >/dev/null 2>&1; then
    false
  fi

  run cat "$spinner_output"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Syncing queue"* ]]
  [[ "$output" == *$'\033[K'* ]]
}
