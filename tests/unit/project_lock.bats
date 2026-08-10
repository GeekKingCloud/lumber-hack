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
  if [[ -n "${PROJECT_LOCK_RELEASE_FILE:-}" ]]; then
    : > "$PROJECT_LOCK_RELEASE_FILE"
  fi
  if [[ -n "${PROJECT_LOCK_TEST_PID:-}" ]]; then
    kill "$PROJECT_LOCK_TEST_PID" >/dev/null 2>&1 || true
    wait "$PROJECT_LOCK_TEST_PID" 2>/dev/null || true
  fi
  teardown_project
}

require_project_lock_symlinks() {
  mkdir -p "$TEST_PROJECT_DIR/symlink-probe-target" "$TEST_PROJECT_DIR/symlink-probe"
  ln -s "$TEST_PROJECT_DIR/symlink-probe-target" "$TEST_PROJECT_DIR/symlink-probe/link" 2>/dev/null ||
    skip "symbolic links are unavailable"
  [[ -L "$TEST_PROJECT_DIR/symlink-probe/link" ]] || skip "symbolic links are not represented as links by this shell"
  rm "$TEST_PROJECT_DIR/symlink-probe/link"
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

@test "_try_acquire_project_command_lock reports unrelated contention without exiting" {
  _acquire_project_command_lock "scan"

  run bash -lc '
    source "$1/funcs/helpers.sh"
    cd "$2"
    _setup
    if _try_acquire_project_command_lock check; then exit 9; fi
    printf "%s\n" "$LH_PROJECT_LOCK_CONTENTION_FILE"
  ' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"

  [ "$status" -eq 0 ]
  [ "$output" = "$TEST_PROJECT_DIR/.lumber-hack/.lock/command/owner" ]
  _release_project_command_lock
}

@test "_acquire_project_command_lock clears stale lock directories before reacquiring" {
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/.lock/command"
  printf 'pid=999999 command=scan started=2026-04-20T00:00:00Z cwd=%s\n' "$TEST_PROJECT_DIR" > "$TEST_PROJECT_DIR/.lumber-hack/.lock/command/owner"

  run bash -lc 'source "$1/funcs/helpers.sh"; cd "$2"; _setup; _acquire_project_command_lock run; cat "$2/.lumber-hack/.lock/command/owner"' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"
  [ "$status" -eq 0 ]
  [[ "$output" == *"command=run"* ]]
}

@test "project lock identity lookup failure keeps a live lock active" {
  sleep 300 &
  PROJECT_LOCK_TEST_PID="$!"
  process_identity="$(_process_identity_snapshot "$PROJECT_LOCK_TEST_PID")"
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/.lock/command"
  printf 'pid=%s command=run started=now cwd=%s process_identity=%s\n' \
    "$PROJECT_LOCK_TEST_PID" "$TEST_PROJECT_DIR" "$process_identity" > "$TEST_PROJECT_DIR/.lumber-hack/.lock/command/owner"
  _process_identity_snapshot() { return 1; }

  run _project_lock_is_stale "$TEST_PROJECT_DIR/.lumber-hack/.lock/command/owner"

  [ "$status" -ne 0 ]
  [ -f "$TEST_PROJECT_DIR/.lumber-hack/.lock/command/owner" ]
}

@test "_acquire_project_command_lock permits child stage reentry for the same pipeline" {
  run bash -lc '
    set -euo pipefail
    source "$1/funcs/helpers.sh"
    cd "$2"
    _setup
    _acquire_project_command_lock run
    LH_PROJECT_LOCK_HANDOFF_TOKEN="$LH_PROJECT_LOCK_TOKEN" \
      bash -lc '"'"'source "$1/funcs/helpers.sh"; cd "$2"; _setup; _acquire_project_command_lock scan; printf reentered'"'"' _ "$1" "$2"
  ' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"
  [ "$status" -eq 0 ]
  [[ "$output" == "reentered" ]]
}

@test "project lock denies a same-PGID sibling that is not an owner descendant" {
  ready_file="$TEST_PROJECT_DIR/lock-owner.ready"
  release_file="$TEST_PROJECT_DIR/lock-owner.release"
  bash -lc '
    set -euo pipefail
    source "$1/funcs/helpers.sh"
    cd "$2"
    _setup
    _acquire_project_command_lock run
    : > "$3"
    while [[ ! -e "$4" ]]; do sleep 0.05; done
  ' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR" "$ready_file" "$release_file" &
  owner_pid=$!
  PROJECT_LOCK_TEST_PID="$owner_pid"
  PROJECT_LOCK_RELEASE_FILE="$release_file"
  for _ in {1..100}; do
    [[ -e "$ready_file" ]] && break
    sleep 0.05
  done
  [ -e "$ready_file" ]
  owner_pgid="$(ps -p "$owner_pid" -o pgid= 2>/dev/null | tr -d '[:space:]' || true)"
  if [[ -z "$owner_pgid" ]]; then
    owner_pgid="$(ps -p "$owner_pid" | awk 'NR == 1 {for (i=1;i<=NF;i++) if ($i == "PGID") col=i; next} NR == 2 && col {print $col}')"
  fi

  run env -u LH_PROJECT_LOCK_DIR \
          -u LH_PROJECT_LOCK_FILE \
          -u LH_PROJECT_LOCK_OWNER_PID \
          -u LH_PROJECT_LOCK_COMMAND \
          EXPECTED_PGID="$owner_pgid" \
          bash -lc '
            current_pgid="$(ps -p "$$" -o pgid= 2>/dev/null | tr -d '"'"'[:space:]'"'"' || true)"
            if [[ -z "$current_pgid" ]]; then
              current_pgid="$(ps -p "$$" | awk '"'"'NR == 1 {for (i=1;i<=NF;i++) if ($i == "PGID") col=i; next} NR == 2 && col {print $col}'"'"')"
            fi
            [[ -n "$current_pgid" && "$current_pgid" == "$EXPECTED_PGID" ]] || exit 8
            source "$1/funcs/helpers.sh"
            cd "$2"
            _setup
            _acquire_project_command_lock scan
          ' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"
  sibling_status="$status"
  sibling_output="$output"
  : > "$release_file"
  wait "$owner_pid"
  PROJECT_LOCK_TEST_PID=""
  PROJECT_LOCK_RELEASE_FILE=""

  [ "$sibling_status" -eq 1 ]
  [[ "$sibling_output" == *"Another lumber-hack command is already active for this project"* ]]
}

@test "_acquire_project_command_lock permits resume child reentry without claiming run ownership" {
  run bash -lc '
    set -euo pipefail
    source "$1/funcs/helpers.sh"
    cd "$2"
    _setup
    _acquire_project_command_lock resume
    grep -q "command=resume" "$2/.lumber-hack/.lock/command/owner"
    LH_PROJECT_LOCK_HANDOFF_TOKEN="$LH_PROJECT_LOCK_TOKEN" \
      bash -lc '"'"'source "$1/funcs/helpers.sh"; cd "$2"; _setup; _acquire_project_command_lock check; printf reentered'"'"' _ "$1" "$2"
  ' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"
  [ "$status" -eq 0 ]
  [[ "$output" == "reentered" ]]
}

@test "project lock denies descendants without the trusted handoff token" {
  run bash -lc '
    set -euo pipefail
    source "$1/funcs/helpers.sh"
    cd "$2"
    _setup
    _acquire_project_command_lock run
    bash -lc '"'"'source "$1/funcs/helpers.sh"; cd "$2"; _setup; _acquire_project_command_lock scan'"'"' _ "$1" "$2"
  ' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"

  [ "$status" -eq 1 ]
  [[ "$output" == *"Another lumber-hack command is already active for this project"* ]]
}

@test "an adopted child may reenter only the same lock generation" {
  run bash -lc '
    set -euo pipefail
    source "$1/funcs/helpers.sh"
    cd "$2"
    _setup
    _acquire_project_command_lock resume
    LH_PROJECT_LOCK_HANDOFF_TOKEN="$LH_PROJECT_LOCK_TOKEN" \
      bash -lc '"'"'
        set -euo pipefail
        source "$1/funcs/helpers.sh"
        cd "$2"
        _setup
        _acquire_project_command_lock check
        _try_acquire_project_command_lock check
        printf reentered
      '"'"' _ "$1" "$2"
  ' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"

  [ "$status" -eq 0 ]
  [ "$output" = reentered ]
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

@test "project lock rejects linked lock ancestors and owner files without touching targets" {
  require_project_lock_symlinks
  state_dir="$TEST_PROJECT_DIR/.lumber-hack"

  mkdir "$TEST_PROJECT_DIR/outside-lock-root"
  ln -s "$TEST_PROJECT_DIR/outside-lock-root" "$state_dir/.lock"
  run _acquire_project_command_lock scan
  [ "$status" -ne 0 ]
  [[ "$output" == *"link-free directory"* ]]
  [ ! -e "$TEST_PROJECT_DIR/outside-lock-root/command" ]
  rm "$state_dir/.lock"

  mkdir -p "$state_dir/.lock" "$TEST_PROJECT_DIR/outside-command"
  printf 'do-not-read-or-remove\n' > "$TEST_PROJECT_DIR/outside-command/owner"
  ln -s "$TEST_PROJECT_DIR/outside-command" "$state_dir/.lock/command"
  run _acquire_project_command_lock scan
  [ "$status" -ne 0 ]
  [[ "$output" == *"link-free directory"* ]]
  [ "$(cat "$TEST_PROJECT_DIR/outside-command/owner")" = "do-not-read-or-remove" ]
  [[ "$output" != *"do-not-read-or-remove"* ]]
  rm "$state_dir/.lock/command"

  mkdir "$state_dir/.lock/command"
  printf 'pid=999999 command=secret-command\n' > "$TEST_PROJECT_DIR/outside-owner"
  ln -s "$TEST_PROJECT_DIR/outside-owner" "$state_dir/.lock/command/owner"
  run _acquire_project_command_lock scan
  [ "$status" -ne 0 ]
  [[ "$output" == *"link-free file"* ]]
  [[ "$output" != *"secret-command"* ]]
  grep -q 'secret-command' "$TEST_PROJECT_DIR/outside-owner"
}

@test "project lock rejects state that canonically resolves outside the project" {
  mkdir "$TEST_PROJECT_DIR/outside-state"
  LH_DIR="$TEST_PROJECT_DIR/outside-state"
  PROJECT_ROOT="$TEST_PROJECT_DIR"

  run _acquire_project_command_lock scan

  [ "$status" -ne 0 ]
  [[ "$output" == *"resolves outside the project root"* ]]
  [ ! -e "$TEST_PROJECT_DIR/outside-state/.lock" ]
}

@test "project lock release revalidates ancestors before removal" {
  require_project_lock_symlinks
  state_dir="$TEST_PROJECT_DIR/.lumber-hack"
  _acquire_project_command_lock scan
  mv "$state_dir/.lock" "$state_dir/.lock-real"
  mkdir -p "$TEST_PROJECT_DIR/outside-release/command"
  printf 'outside-owner\n' > "$TEST_PROJECT_DIR/outside-release/command/owner"
  ln -s "$TEST_PROJECT_DIR/outside-release" "$state_dir/.lock"

  run _release_project_command_lock

  [ "$status" -ne 0 ]
  [ "$(cat "$TEST_PROJECT_DIR/outside-release/command/owner")" = "outside-owner" ]

  rm "$state_dir/.lock"
  mv "$state_dir/.lock-real" "$state_dir/.lock"
  _release_project_command_lock
}

@test "project lock release preserves a successor owner generation" {
  _acquire_project_command_lock scan
  owner_file="$TEST_PROJECT_DIR/.lumber-hack/.lock/command/owner"
  printf 'pid=%s command=run started=now cwd=%s lock_id=successor handoff_hash=x process_identity=x\n' \
    "$$" "$TEST_PROJECT_DIR" > "$owner_file"

  run _release_project_command_lock

  [ "$status" -ne 0 ]
  [ -f "$owner_file" ]
  grep -q 'lock_id=successor' "$owner_file"
  LH_PROJECT_LOCK_DIR=""
  LH_PROJECT_LOCK_FILE=""
  LH_PROJECT_LOCK_OWNER_PID=""
}

@test "project lock strips terminal controls from untrusted owner metadata" {
  sleep 300 &
  holder_pid=$!
  PROJECT_LOCK_TEST_PID="$holder_pid"
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/.lock/command"
  malicious_command=$'evil\033[31mred\033[0m\033]0;owned-title\aend'
  process_identity="$(_process_identity_snapshot "$holder_pid")"
  printf 'pid=%s command=%s started=now cwd=%s process_identity=%s\n' \
    "$holder_pid" "$malicious_command" "$TEST_PROJECT_DIR" "$process_identity" \
    > "$TEST_PROJECT_DIR/.lumber-hack/.lock/command/owner"

  run env -u LH_PROJECT_LOCK_DIR \
          -u LH_PROJECT_LOCK_FILE \
          -u LH_PROJECT_LOCK_OWNER_PID \
          -u LH_PROJECT_LOCK_COMMAND \
          bash -lc 'source "$1/funcs/helpers.sh"; cd "$2"; _setup; _acquire_project_command_lock scan' \
          _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"
  kill "$holder_pid" >/dev/null 2>&1 || true
  wait "$holder_pid" 2>/dev/null || true
  PROJECT_LOCK_TEST_PID=""

  [ "$status" -eq 1 ]
  [[ "$output" != *$'\033'* ]]
  [[ "$output" != *$'\a'* ]]
  [[ "$output" != *"owned-title"* ]]
  [[ "$output" == *"evilredend"* ]]
}
