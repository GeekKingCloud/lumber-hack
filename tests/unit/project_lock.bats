#!/usr/bin/env bats
# tests/unit/project_lock.bats — test project-scoped command locking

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

@test "_acquire_project_command_lock writes owner metadata" {
  _acquire_project_command_lock "scan"

  owner_file="$TEST_PROJECT_DIR/.lumber-hack/.lock/command/owner"
  [[ -f "$owner_file" ]]
  grep -q 'pid=' "$owner_file"
  grep -q 'command=scan' "$owner_file"
  grep -q 'started=' "$owner_file"
  grep -q 'cwd=' "$owner_file"
}

@test "_acquire_project_command_lock fails fast when another command owns the project" {
  _acquire_project_command_lock "scan"

  run env -u LH_PROJECT_LOCK_DIR \
          -u LH_PROJECT_LOCK_FILE \
          -u LH_PROJECT_LOCK_OWNER_PID \
          -u LH_PROJECT_LOCK_COMMAND \
          bash -lc 'source "$1/funcs/helpers.sh"; cd "$2"; _setup; _acquire_project_command_lock apply' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Another lumber-hack command is already active for this project"* ]]
  [[ "$output" == *"command scan"* ]]
}

@test "_acquire_project_command_lock clears stale lock directories before reacquiring" {
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/.lock/command"
  printf 'pid=999999 command=scan started=2026-04-20T00:00:00Z cwd=%s\n' "$TEST_PROJECT_DIR" > "$TEST_PROJECT_DIR/.lumber-hack/.lock/command/owner"

  run bash -lc 'source "$1/funcs/helpers.sh"; cd "$2"; _setup; _acquire_project_command_lock run; cat "$2/.lumber-hack/.lock/command/owner"' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"
  [ "$status" -eq 0 ]
  [[ "$output" == *"command=run"* ]]
}

@test "_acquire_project_command_lock permits child stage reentry for the same pipeline" {
  run bash -lc '
    set -euo pipefail
    source "$1/funcs/helpers.sh"
    cd "$2"
    _setup
    _acquire_project_command_lock run
    bash -lc '"'"'source "$1/funcs/helpers.sh"; cd "$2"; _setup; _acquire_project_command_lock scan; printf reentered'"'"' _ "$1" "$2"
  ' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"
  [ "$status" -eq 0 ]
  [[ "$output" == "reentered" ]]
}

@test "_acquire_project_command_lock permits resume child reentry without claiming run ownership" {
  run bash -lc '
    set -euo pipefail
    source "$1/funcs/helpers.sh"
    cd "$2"
    _setup
    _acquire_project_command_lock resume
    grep -q "command=resume" "$2/.lumber-hack/.lock/command/owner"
    bash -lc '"'"'source "$1/funcs/helpers.sh"; cd "$2"; _setup; _acquire_project_command_lock check; printf reentered'"'"' _ "$1" "$2"
  ' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"
  [ "$status" -eq 0 ]
  [[ "$output" == "reentered" ]]
}

@test "_acquire_project_command_lock hands resume ownership to run in the same process" {
  run bash -lc '
    set -euo pipefail
    source "$1/funcs/helpers.sh"
    cd "$2"
    _setup
    _acquire_project_command_lock resume
    _acquire_project_command_lock run
    grep -q "command=run" "$2/.lumber-hack/.lock/command/owner"
    _release_project_command_lock
    [[ ! -e "$2/.lumber-hack/.lock/command/owner" ]]
    printf handed-off
  ' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"
  [ "$status" -eq 0 ]
  [[ "$output" == "handed-off" ]]
}

@test "project lock blocks a different run command in the same project" {
  create_run_fixture 001
  create_run_fixture 002
  _acquire_project_command_lock "apply"

  run env -u LH_PROJECT_LOCK_DIR \
          -u LH_PROJECT_LOCK_FILE \
          -u LH_PROJECT_LOCK_OWNER_PID \
          -u LH_PROJECT_LOCK_COMMAND \
          bash -lc 'source "$1/funcs/helpers.sh"; cd "$2"; _setup; _acquire_project_command_lock realign; _use_run 002' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Another lumber-hack command is already active for this project"* ]]
}
