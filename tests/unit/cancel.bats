#!/usr/bin/env bats
# tests/unit/cancel.bats — cancellation command and process registry tests

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  _load_config "$TEST_PROJECT_DIR"
  create_run_fixture 001
}

teardown() {
  if [[ -n "${CANCEL_TEST_PID:-}" ]]; then
    kill "$CANCEL_TEST_PID" >/dev/null 2>&1 || true
  fi
  teardown_project
}

write_registry_record() {
  local pid="$1"
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes"
  jq -n \
    --arg pid "$pid" \
    --arg project_root "$TEST_PROJECT_DIR" \
    '{
      pid: ($pid | tonumber),
      owner_pid: ($pid | tonumber),
      project_root: $project_root,
      run_id: "001",
      run_dir: "",
      stage: "scan",
      log_file: "scan.log",
      command: "sleep 30",
      started_at: "2026-04-28T00:00:00Z"
    }' > "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes/${pid}.json"
}

@test "cancel --json reports idle when no work is recorded" {
  rm -rf "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.ok' <<< "$output")" = "true" ]
  [ "$(jq -r '.status' <<< "$output")" = "idle" ]
  [ "$(jq -r '.cancelled_count' <<< "$output")" = "0" ]
}

@test "cancel rejects -j" {
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel -j

  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: unknown option for cancel: -j"* ]]
}

@test "watchdog helpers register and remove process records on normal completion" {
  _use_run 001
  log_file="$TEST_PROJECT_DIR/.lumber-hack/runs/001/logs/watchdog-ok.log"
  mkdir -p "$(dirname "$log_file")"

  run _watchdog_run_to_log 5 0 "$log_file" bash -lc 'printf ok'

  [ "$status" -eq 0 ]
  [ -z "$(find "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes" -type f -name '*.json' -print)" ]
}

@test "cancel removes stale registry records" {
  write_registry_record 999999

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.stale_count' <<< "$output")" = "1" ]
  [ "$(jq -r '.items[0].action' <<< "$output")" = "stale_record_removed" ]
  [ ! -f "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes/999999.json" ]
}

@test "cancel stops live registered process trees" {
  sleep 30 &
  CANCEL_TEST_PID="$!"
  write_registry_record "$CANCEL_TEST_PID"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.cancelled_count' <<< "$output")" = "1" ]
  [[ "$(jq -r '.items[0].action' <<< "$output")" =~ ^(terminated|killed)$ ]]
  ! kill -0 "$CANCEL_TEST_PID" >/dev/null 2>&1
  CANCEL_TEST_PID=""
}

@test "cancel clears stale project and run locks" {
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/.lock/command"
  printf 'pid=999999 command=run started=2026-04-28T00:00:00Z cwd=%s\n' "$TEST_PROJECT_DIR" > "$TEST_PROJECT_DIR/.lumber-hack/.lock/command/owner"
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/runs/001/.lock"
  printf 'pid=999998 started=2026-04-28T00:00:00Z cwd=%s\n' "$TEST_PROJECT_DIR" > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/.lock/owner"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.stale_count' <<< "$output")" = "2" ]
  [ ! -f "$TEST_PROJECT_DIR/.lumber-hack/.lock/command/owner" ]
  [ ! -f "$TEST_PROJECT_DIR/.lumber-hack/runs/001/.lock/owner" ]
}

@test "cancel recovers an abandoned ownerless project lock reservation" {
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/.lock/command"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.stale_count' <<< "$output")" = "1" ]
  [ "$(jq -r '.items[0].kind' <<< "$output")" = "project_lock" ]
  [ "$(jq -r '.items[0].action' <<< "$output")" = "stale_record_removed" ]
  [ ! -d "$TEST_PROJECT_DIR/.lumber-hack/.lock/command" ]
}
