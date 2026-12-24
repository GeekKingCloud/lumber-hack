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
    wait "$CANCEL_TEST_PID" 2>/dev/null || true
  fi
  teardown_project
}

require_cancel_symlinks() {
  mkdir -p "$TEST_PROJECT_DIR/symlink-probe-target" "$TEST_PROJECT_DIR/symlink-probe"
  ln -s "$TEST_PROJECT_DIR/symlink-probe-target" "$TEST_PROJECT_DIR/symlink-probe/link" 2>/dev/null ||
    skip "symbolic links are unavailable"
  [[ -L "$TEST_PROJECT_DIR/symlink-probe/link" ]] || skip "symbolic links are not represented as links by this shell"
  rm "$TEST_PROJECT_DIR/symlink-probe/link"
}

write_registry_record() {
  local pid="$1"
  local command="${2:-sleep 300}"
  local identity_override="${3:-}"
  local process_identity="" record_id="" auth_file=""
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes"
  process_identity="$identity_override"
  [[ -n "$process_identity" ]] || process_identity="$(_process_identity_stable_snapshot "$pid" 2>/dev/null || true)"
  [[ -n "$process_identity" ]] || process_identity="stale-process-identity"
  record_id="$(_runtime_random_token)"
  auth_file="$(_runtime_auth_record_create watchdog "$pid" "$process_identity" "$record_id" "" "" "$command" scan 001 scan.log)"
  jq -n \
    --arg pid "$pid" \
    --arg project_root "$TEST_PROJECT_DIR" \
    --arg process_identity "$process_identity" \
    --arg record_id "$record_id" \
    --arg command "$command" \
    '{
      pid: ($pid | tonumber),
      owner_pid: ($pid | tonumber),
      project_root: $project_root,
      run_id: "001",
      run_dir: "",
      stage: "scan",
      log_file: "scan.log",
      command: $command,
      process_identity: $process_identity,
      record_id: $record_id,
      credential_id: $record_id,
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

@test "cancel -j emits the same machine-readable idle result" {
  rm -rf "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel -j

  [ "$status" -eq 0 ]
  [ "$(jq -r '.ok' <<< "$output")" = "true" ]
  [ "$(jq -r '.status' <<< "$output")" = "idle" ]
  [ "$(jq -r '.cancelled_count' <<< "$output")" = "0" ]
}

@test "watchdog helpers register and remove process records on normal completion" {
  _use_run 001
  log_file="$TEST_PROJECT_DIR/.lumber-hack/runs/001/logs/watchdog-ok.log"
  mkdir -p "$(dirname "$log_file")"

  run _watchdog_run_to_log 5 0 "$log_file" bash -lc 'printf ok'

  [ "$status" -eq 0 ]
  [ -z "$(find "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes" -type f -name '*.json' -print)" ]
  [ -z "$(find "$(_authenticated_process_registry_root)" -type f -name 'watchdog-*.json' -print)" ]
}

@test "cancel removes stale registry records" {
  write_registry_record 999999

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.stale_count' <<< "$output")" = "1" ]
  [ "$(jq -r '.items[0].action' <<< "$output")" = "stale_record_removed" ]
  [ ! -f "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes/999999.json" ]
}

@test "cancel removes authenticated PID-reuse records without signaling the replacement" {
  sleep 300 &
  CANCEL_TEST_PID="$!"
  write_registry_record "$CANCEL_TEST_PID" "sleep 300" "stale-process-identity"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.status' <<< "$output")" = "cleaned" ]
  [ "$(jq -r '.stale_count' <<< "$output")" = "1" ]
  [ "$(jq -r '.items[0].action' <<< "$output")" = "stale_identity_record_removed" ]
  kill -0 "$CANCEL_TEST_PID" >/dev/null 2>&1
  [ ! -f "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes/${CANCEL_TEST_PID}.json" ]
}

@test "cancel stops live registered process trees" {
  sleep 300 &
  CANCEL_TEST_PID="$!"
  write_registry_record "$CANCEL_TEST_PID"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.cancelled_count' <<< "$output")" = "1" ]
  [[ "$(jq -r '.items[0].action' <<< "$output")" =~ ^(terminated|killed)$ ]]
  ! kill -0 "$CANCEL_TEST_PID" >/dev/null 2>&1
  CANCEL_TEST_PID=""
}

@test "forged project process metadata cannot override external authenticated identity" {
  sleep 300 &
  CANCEL_TEST_PID="$!"
  write_registry_record "$CANCEL_TEST_PID"
  jq '.process_identity="forged-process-identity"' \
    "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes/${CANCEL_TEST_PID}.json" > "$TEST_PROJECT_DIR/record.tmp"
  mv "$TEST_PROJECT_DIR/record.tmp" "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes/${CANCEL_TEST_PID}.json"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.cancelled_count' <<< "$output")" = "1" ]
  ! kill -0 "$CANCEL_TEST_PID" >/dev/null 2>&1
  CANCEL_TEST_PID=""
}

@test "project-only forged process metadata never authorizes a signal" {
  sleep 300 &
  CANCEL_TEST_PID="$!"
  process_identity="$(_process_identity_snapshot "$CANCEL_TEST_PID")"
  jq -n --arg pid "$CANCEL_TEST_PID" --arg root "$TEST_PROJECT_DIR" --arg identity "$process_identity" '
    {pid:($pid|tonumber),project_root:$root,record_id:"forged",credential_id:"forged",process_identity:$identity,command:"forged"}
  ' > "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes/${CANCEL_TEST_PID}.json"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.items[] | select(.kind == "registry") | .action' <<< "$output")" = "unauthenticated_record_removed" ]
  kill -0 "$CANCEL_TEST_PID" >/dev/null 2>&1
  [ ! -e "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes/${CANCEL_TEST_PID}.json" ]
  [ "$(_cleanup_live_conflicts_json | jq 'length')" -eq 0 ]
}

@test "cancel retains both authenticated records when process identity is unavailable" {
  sleep 300 &
  CANCEL_TEST_PID="$!"
  write_registry_record "$CANCEL_TEST_PID"
  auth_file="$(_runtime_watchdog_auth_record_for_project_record "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes/${CANCEL_TEST_PID}.json")"
  mkdir mock-identity
  cat > mock-identity/ps <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
  chmod +x mock-identity/ps

  run env PATH="$PWD/mock-identity:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.items[0].action' <<< "$output")" = "identity_unavailable_ignored" ]
  [ -f "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes/${CANCEL_TEST_PID}.json" ]
  [ -f "$auth_file" ]
  kill -0 "$CANCEL_TEST_PID" >/dev/null 2>&1
}

@test "watchdog unregister preserves a successor record generation" {
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes"
  record_file="$TEST_PROJECT_DIR/.lumber-hack/runtime/processes/999999.json"
  printf '{"record_id":"successor"}\n' > "$record_file"

  _unregister_watchdog_process "$record_file" "predecessor"

  [ -f "$record_file" ]
  [ "$(jq -r '.record_id' "$record_file")" = "successor" ]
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

@test "cancel leaves a live lock untouched when process identity does not match" {
  sleep 300 &
  CANCEL_TEST_PID="$!"
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/.lock/command"
  printf 'pid=%s command=run started=now cwd=%s lock_id=forged handoff_hash=x process_identity=forged\n' \
    "$CANCEL_TEST_PID" "$TEST_PROJECT_DIR" > "$TEST_PROJECT_DIR/.lumber-hack/.lock/command/owner"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.status' <<< "$output")" = "identity_mismatch" ]
  [ "$(jq -r '.items[] | select(.kind == "project_lock") | .action' <<< "$output")" = "unauthenticated_lock_ignored" ]
  kill -0 "$CANCEL_TEST_PID" >/dev/null 2>&1
  [ -f "$TEST_PROJECT_DIR/.lumber-hack/.lock/command/owner" ]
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

@test "cancel rejects a linked runtime registry before reading or signaling outside records" {
  require_cancel_symlinks
  rm -rf "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes"
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/runtime" "$TEST_PROJECT_DIR/outside-processes"
  sleep 300 &
  CANCEL_TEST_PID=$!
  jq -n --arg pid "$CANCEL_TEST_PID" --arg project_root "$TEST_PROJECT_DIR" \
    '{pid:($pid|tonumber),project_root:$project_root,command:"outside",stage:"scan"}' \
    > "$TEST_PROJECT_DIR/outside-processes/${CANCEL_TEST_PID}.json"
  ln -s "$TEST_PROJECT_DIR/outside-processes" "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel --json

  [ "$status" -ne 0 ]
  kill -0 "$CANCEL_TEST_PID" >/dev/null 2>&1
  [ -f "$TEST_PROJECT_DIR/outside-processes/${CANCEL_TEST_PID}.json" ]
}

@test "cancel rejects linked registry and lock files without touching their targets" {
  require_cancel_symlinks
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes" "$TEST_PROJECT_DIR/outside-records"
  printf '{"pid":999999,"command":"outside-registry"}\n' > "$TEST_PROJECT_DIR/outside-records/999999.json"
  ln -s "$TEST_PROJECT_DIR/outside-records/999999.json" "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes/999999.json"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel --json
  [ "$status" -ne 0 ]
  grep -q 'outside-registry' "$TEST_PROJECT_DIR/outside-records/999999.json"

  rm "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes/999999.json"
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/.lock/command"
  printf 'pid=999999 command=outside-lock\n' > "$TEST_PROJECT_DIR/outside-owner"
  ln -s "$TEST_PROJECT_DIR/outside-owner" "$TEST_PROJECT_DIR/.lumber-hack/.lock/command/owner"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel --json
  [ "$status" -ne 0 ]
  grep -q 'outside-lock' "$TEST_PROJECT_DIR/outside-owner"

  rm "$TEST_PROJECT_DIR/.lumber-hack/.lock/command/owner"
  mkdir -p "$TEST_PROJECT_DIR/outside-run-lock"
  printf 'pid=999998 command=outside-run-lock\n' > "$TEST_PROJECT_DIR/outside-run-lock/owner"
  ln -s "$TEST_PROJECT_DIR/outside-run-lock" "$TEST_PROJECT_DIR/.lumber-hack/runs/001/.lock"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel --json
  [ "$status" -ne 0 ]
  grep -q 'outside-run-lock' "$TEST_PROJECT_DIR/outside-run-lock/owner"
}

@test "cancel sanitizes artifact text only for human terminal rendering" {
  malicious_command=$'visible\033[31mred\033[0m\033]0;owned-title\aend\rreturn'
  write_registry_record 999999 "$malicious_command"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel
  [ "$status" -eq 0 ]
  [[ "$output" != *$'\033'* ]]
  [[ "$output" != *$'\a'* ]]
  [[ "$output" != *$'\r'* ]]
  [[ "$output" != *"owned-title"* ]]
  [[ "$output" == *"visibleredend return"* ]]

  write_registry_record 999999 "$malicious_command"
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" cancel --json
  [ "$status" -eq 0 ]
  [ "$(jq -r '.items[0].command' <<< "$output")" = "$malicious_command" ]
}

@test "Windows tree signaling treats post-signal identity change as stopped and refuses taskkill" {
  taskkill_log="$TEST_PROJECT_DIR/taskkill.log"
  taskkill() { printf 'called\n' >> "$taskkill_log"; }
  _signal_pid_tree_posix() { return 0; }
  _pid_is_live() { return 0; }
  _process_identity_matches() { return 1; }

  run _signal_pid_tree_windows 4242 KILL expected-identity

  [ "$status" -eq 0 ]
  [ ! -e "$taskkill_log" ]
}

@test "resume of another run reports contention and preserves live work for explicit cancel" {
  create_run_fixture 002
  sleep 300 &
  CANCEL_TEST_PID=$!
  write_registry_record "$CANCEL_TEST_PID"
  run bash "$LUMBERHACK_DIR/resume.sh" 002 --json
  [ "$status" -ne 0 ]
  kill -0 "$CANCEL_TEST_PID"
  [[ "$output" == *"lumberhack cancel"* ]]
  [ -f ".lumber-hack/runtime/processes/$CANCEL_TEST_PID.json" ]
  run bash "$LUMBERHACK_DIR/cancel.sh" --json
  [ "$status" -eq 0 ]
  jq -e '.cancelled_count == 1' <<< "$output"
}
