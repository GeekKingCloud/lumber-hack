#!/usr/bin/env bats
# tests/unit/runs.bats — test run management functions

load '../helpers/setup.bash'

setup() {
  setup_project
  # Source the files we need to test
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  source "$LUMBERHACK_DIR/funcs/runs.sh"
  
  # Set up project configuration for tests
  cd "$TEST_PROJECT_DIR"
  LH_DIR="$TEST_PROJECT_DIR/.lumber-hack"
}

require_run_symlinks() {
  mkdir -p "$TEST_PROJECT_DIR/symlink-probe-target" "$TEST_PROJECT_DIR/symlink-probe"
  ln -s "$TEST_PROJECT_DIR/symlink-probe-target" "$TEST_PROJECT_DIR/symlink-probe/link" 2>/dev/null ||
    skip "symbolic links are unavailable"
  [[ -L "$TEST_PROJECT_DIR/symlink-probe/link" ]] || skip "symbolic links are not represented as links by this shell"
  rm "$TEST_PROJECT_DIR/symlink-probe/link"
}

teardown() {
  if [[ -n "${RUNS_TEST_PID:-}" ]]; then
    kill "$RUNS_TEST_PID" >/dev/null 2>&1 || true
    wait "$RUNS_TEST_PID" 2>/dev/null || true
  fi
  teardown_project
}

@test "_generate_run_id starts at 001 for new project" {
  # Set up the test environment
  cd "$TEST_PROJECT_DIR"
  
  run _generate_run_id
  [ "$status" -eq 0 ]
  [[ "$output" == "001" ]]
}

@test "_generate_run_id increments sequentially" {
  # Create first run
  _setup_run > /dev/null 2>&1
  first_id="$RUN_ID"
  
  # Create second run
  _setup_run > /dev/null 2>&1
  second_id="$RUN_ID"
  
  # Now generate ID for third run
  run _generate_run_id
  [ "$status" -eq 0 ]
  [[ "$output" == "003" ]]
  
  # Verify the IDs are sequential
  [[ "$first_id" == "001" ]]
  [[ "$second_id" == "002" ]]
}

@test "_generate_run_id skips aborted run archives" {
  mkdir -p "$LH_DIR/aborted-runs/001-20260428-120000/run"
  mkdir -p "$LH_DIR/aborted-runs/002-20260428-121000/run"

  run _generate_run_id
  [ "$status" -eq 0 ]
  [[ "$output" == "003" ]]
}

@test "_generate_run_id uses the highest active or aborted run id" {
  create_run_fixture 001
  mkdir -p "$LH_DIR/aborted-runs/005-20260428-120000/run"

  run _generate_run_id
  [ "$status" -eq 0 ]
  [[ "$output" == "006" ]]
}

@test "_generate_run_id fails explicitly before allocating run 1000" {
  create_run_fixture 999

  run _generate_run_id
  [ "$status" -ne 0 ]
  [[ "$output" == *"Run ID space exhausted at 999"* ]]
  [ ! -d "$LH_DIR/runs/1000" ]
}

@test "_setup_run creates directory structure" {
  _setup_run
  
  [[ -d "$RUN_DIR" ]]
  [[ -f "$RUN_DIR/meta.json" ]]
}

@test "_setup_run creates valid meta.json" {
  _setup_run
  
  run jq -e '.run_id' "$RUN_DIR/meta.json"
  [ "$status" -eq 0 ]
  
  run jq -e '.timestamp' "$RUN_DIR/meta.json"
  [ "$status" -eq 0 ]
  
  [[ "$LUMBERHACK_ASSESS_MAX_ROUNDS" == "8" ]]
  [ "$status" -eq 0 ]
}

@test "_setup_greenfield_run creates scan-equivalent context artifacts" {
  _setup_greenfield_run "Build a small game"

  [[ "$RUN_ID" == "001" ]]
  [[ -f "$RUN_DIR/project_context.md" ]]
  [[ -f "$RUN_DIR/scan_metadata.json" ]]
  [[ -f "$RUN_DIR/project-context/analysis.md" ]]
  [[ -f "$RUN_DIR/project-context/metadata.json" ]]
  [[ -f "$RUN_DIR/project-context/references.json" ]]
  [[ -f "$RUN_DIR/execution_memory.md" ]]
  [[ ! -f "$RUN_DIR/.lock/owner" ]]

  grep -q "Classification\\*\\*: greenfield" "$RUN_DIR/project_context.md"
  grep -q "without an existing project/source path" "$RUN_DIR/project_context.md"
  jq -e '.status == "scan_complete"
    and .concept == "Build a small game"
    and .scan.status == "greenfield"
    and .scan.skipped_existing_project_scan == true' "$RUN_DIR/meta.json" > /dev/null
  jq -e '.classification == "greenfield"
    and (.evidence | length > 0)
    and (.missing_foundations | length > 0)' "$RUN_DIR/scan_metadata.json" > /dev/null
}

@test "_get_run_dir returns run path by ID" {
  # Setup a run first
  _setup_run > /dev/null 2>&1
  
  run _get_run_dir "$RUN_ID"
  [ "$status" -eq 0 ]
  [[ "$output" == */"runs/$RUN_ID" ]]
}

@test "_get_run_dir returns specific run path" {
  # Setup two runs
  _setup_run > /dev/null 2>&1
  first_id="$RUN_ID"
  
  _setup_run > /dev/null 2>&1
  
  # Get first run explicitly
  run _get_run_dir "$first_id"
  [ "$status" -eq 0 ]
  [[ "$output" == */"runs/$first_id" ]]
}

@test "_get_run_file returns run-based path when runs/ exists" {
  # Create runs directory and a run
  mkdir -p "${LH_DIR}/runs"
  _setup_run > /dev/null 2>&1

  run _get_run_file "project_context.md"
  [ "$status" -eq 0 ]
  [[ "$output" == *"/runs/"*"/project_context.md" ]]
}

@test "_use_run latest selects the newest run" {
  _setup_run > /dev/null 2>&1
  _setup_run > /dev/null 2>&1

  _use_run latest
  [ "$RUN_ID" = "002" ]
  [[ "$RUN_DIR" == */runs/002 ]]
}

@test "_use_run selects an explicit run id" {
  _setup_run > /dev/null 2>&1
  _setup_run > /dev/null 2>&1

  _use_run 001
  [ "$RUN_ID" = "001" ]
  [[ "$RUN_DIR" == */runs/001 ]]
}

@test "_use_run fails fast when another process already holds the run lock" {
  _setup_run > /dev/null 2>&1

  run env -u LUMBERHACK_RUN_LOCK_DIR \
          -u LUMBERHACK_RUN_LOCK_FILE \
          -u LUMBERHACK_RUN_LOCK_OWNER_PID \
          -u LUMBERHACK_RUN_LOCKED_RUN_ID \
          bash -lc 'source "$1/funcs/helpers.sh"; cd "$2"; _use_run 001' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Run 001 is already active in another lumber-hack process"* ]]
}

@test "run lock contention sanitizes untrusted owner metadata" {
  create_run_fixture 001
  sleep 30 &
  RUNS_TEST_PID="$!"
  process_identity="$(_process_identity_snapshot "$RUNS_TEST_PID")"
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/runs/001/.lock"
  malicious_cwd=$'visible\033[31mred\033[0m\033]0;owned-title\aend'
  printf 'pid=%s started=now cwd=%s lock_id=test-lock process_identity=%s\n' \
    "$RUNS_TEST_PID" "$malicious_cwd" "$process_identity" > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/.lock/owner"

  run bash -lc 'source "$1/funcs/helpers.sh"; cd "$2"; _load_config "$2"; _use_run 001' \
    _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"

  [ "$status" -eq 1 ]
  [[ "$output" != *$'\033'* ]]
  [[ "$output" != *$'\a'* ]]
  [[ "$output" != *"owned-title"* ]]
  [[ "$output" == *"visibleredend"* ]]
}

@test "_use_run clears stale lock directories before reacquiring a run" {
  create_run_fixture 001
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/runs/001/.lock"
  printf 'pid=999999 started=2026-04-20T00:00:00Z cwd=%s\n' "$TEST_PROJECT_DIR" > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/.lock/owner"

  run bash -lc 'source "$1/funcs/helpers.sh"; cd "$2"; _load_config "$2"; _use_run 001; printf "%s\n" "$RUN_ID"' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"
  [ "$status" -eq 0 ]
  [[ "$output" == "001" ]]
  [[ -f "$TEST_PROJECT_DIR/.lumber-hack/runs/001/.lock/owner" ]]
}

@test "run lock identity lookup failure keeps a live lock active" {
  create_run_fixture 001
  sleep 30 &
  RUNS_TEST_PID="$!"
  process_identity="$(_process_identity_snapshot "$RUNS_TEST_PID")"
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/runs/001/.lock"
  printf 'pid=%s started=now cwd=%s process_identity=%s\n' \
    "$RUNS_TEST_PID" "$TEST_PROJECT_DIR" "$process_identity" > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/.lock/owner"
  _process_identity_snapshot() { return 1; }

  run _run_lock_is_stale "$TEST_PROJECT_DIR/.lumber-hack/runs/001/.lock/owner"

  [ "$status" -ne 0 ]
  [ -f "$TEST_PROJECT_DIR/.lumber-hack/runs/001/.lock/owner" ]
}

@test "run lock cleanup rejects a linked lock directory without touching its owner" {
  require_run_symlinks
  create_run_fixture 001
  mkdir "$TEST_PROJECT_DIR/outside-run-lock"
  printf 'do-not-remove\n' > "$TEST_PROJECT_DIR/outside-run-lock/owner"
  ln -s "$TEST_PROJECT_DIR/outside-run-lock" "$TEST_PROJECT_DIR/.lumber-hack/runs/001/.lock"

  run _use_run 001

  [ "$status" -ne 0 ]
  [ "$(cat "$TEST_PROJECT_DIR/outside-run-lock/owner")" = "do-not-remove" ]
}

@test "_require_run_file returns an existing run artifact path" {
  _setup_run > /dev/null 2>&1
  printf 'hello\n' > "${RUN_DIR}/development_plan.md"

  run _require_run_file "development_plan.md" "lumberhack resume 001"
  [ "$status" -eq 0 ]
  [[ "$output" == */runs/001/development_plan.md ]]
}

@test "config defaults remain available through helpers" {
  [[ "$ADAPTER" == "" ]]
  [[ "$CODING_AGENT" == "" ]]
  [[ "$LUMBERHACK_ASSESS_MAX_ROUNDS" == "8" ]]
}
