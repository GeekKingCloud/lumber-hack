#!/usr/bin/env bats
# tests/unit/clean.bats - run cleanup command tests

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  _load_config "$TEST_PROJECT_DIR"
}

teardown() {
  [[ -n "${CLEAN_TEST_PID:-}" ]] && kill "$CLEAN_TEST_PID" >/dev/null 2>&1 || true
  teardown_project
}

create_completed_run_fixture() {
  local run_id="$1" lifecycle_status="${2:-adapter_apply_complete}"
  local run_dir="$TEST_PROJECT_DIR/.lumber-hack/runs/${run_id}" run_real attempt="fixture"
  local digest count request output
  create_run_fixture "$run_id"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-approved.json" "$run_dir/tickets.json"
  run_real="$(cd -P -- "$run_dir" && pwd -P)"
  digest="$(_run_retry_ticket_digest "$run_dir")"
  count="$(jq 'length' "$run_dir/tickets.json")"
  mkdir -p "$run_dir/apply-attempts/$attempt"
  cp "$run_dir/tickets.json" "$run_dir/apply-attempts/$attempt/tickets.json"
  request="$run_dir/apply-attempts/$attempt/adapter-request.json"
  output="$run_dir/apply-attempts/$attempt/adapter-output.json"
  jq -n --arg project_root "$TEST_PROJECT_DIR" --arg run_id "$run_id" --arg run_dir "$run_real" \
    --arg attempt "$attempt" --arg adapter test_ticket_manager --arg digest "$digest" \
    --arg output "$run_real/apply-attempts/$attempt/adapter-output.json" --slurpfile tickets "$run_dir/tickets.json" '
      {operation:"import_tickets",project_root:$project_root,run_id:$run_id,run_dir:$run_dir,
       attempt_id:$attempt,adapter:$adapter,ticket_digest:$digest,output_path:$output,tickets:$tickets[0]}
    ' > "$request"
  jq -n --argjson count "$count" '{ok:true,status:"imported",imported_count:$count}' > "$output"
  cp "$request" "$run_dir/adapter-request.json"
  cp "$output" "$run_dir/adapter-output.json"
  jq -n --arg attempt "$attempt" --arg digest "$digest" \
    --arg request "$run_real/apply-attempts/$attempt/adapter-request.json" \
    --arg output "$run_real/apply-attempts/$attempt/adapter-output.json" '
      {status:"started",attempt_id:$attempt,adapter:"test_ticket_manager",ticket_digest:$digest,
       started_at:"2026-01-01T00:00:00Z",request_file:$request,result_file:$output}
    ' > "$run_dir/apply-attempt.json"
  jq -n --arg attempt "$attempt" --arg digest "$digest" --argjson count "$count" --slurpfile result "$output" '
      {status:"completed",attempt_id:$attempt,adapter:"test_ticket_manager",ticket_digest:$digest,
       started_at:"2026-01-01T00:00:00Z",completed_at:"2026-01-01T00:01:00Z",
       ticket_count:$count,adapter_result:$result[0]}
    ' > "$run_dir/apply-receipt.json"
  jq --arg status "$lifecycle_status" --arg attempt "$attempt" --arg digest "$digest" \
    --argjson count "$count" --slurpfile result "$output" '
      .status = $status
      | .apply = {status:"completed",attempt_id:$attempt,adapter:"test_ticket_manager",ticket_digest:$digest,
          started_at:"2026-01-01T00:00:00Z",completed_at:"2026-01-01T00:01:00Z",
          ticket_count:$count,adapter_result:$result[0]}
    ' "$run_dir/meta.json" > "$TEST_PROJECT_DIR/meta.tmp"
  mv "$TEST_PROJECT_DIR/meta.tmp" "$run_dir/meta.json"
}

@test "cleanup completion classification accepts both apply lifecycle statuses" {
  create_completed_run_fixture 001 adapter_apply_complete
  create_completed_run_fixture 002 pipeline_complete

  result="$(_cleanup_candidates_json 1)"

  [ "$(jq -r 'map(select(.completed) | .run_id) | join(",")' <<< "$result")" = "001,002" ]
}

@test "cleanup completion classification rejects metadata-only completion evidence" {
  create_run_fixture 001
  jq '.status="pipeline_complete" | .apply={status:"completed"}' .lumber-hack/runs/001/meta.json > meta.tmp
  mv meta.tmp .lumber-hack/runs/001/meta.json

  [ "$(_cleanup_run_classification .lumber-hack/runs/001)" = "active:pipeline_complete" ]
}

@test "cleanup completion classification accepts matching confirmed reconciliation" {
  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-approved.json" .lumber-hack/runs/001/tickets.json
  digest="$(_run_retry_ticket_digest .lumber-hack/runs/001)"
  jq --arg digest "$digest" '.status="apply_started" | .apply={status:"started",attempt_id:"a1",adapter:"test_ticket_manager",ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z"}' \
    .lumber-hack/runs/001/meta.json > meta.tmp
  mv meta.tmp .lumber-hack/runs/001/meta.json
  write_confirmed_complete_reconciliation \
    .lumber-hack/runs/001 a1 test_ticket_manager "$digest"

  [ "$(_cleanup_run_classification .lumber-hack/runs/001)" = completed ]
}

@test "archive revalidation refuses changed classification" {
  create_run_fixture 001
  expected="$(_cleanup_run_classification .lumber-hack/runs/001)"
  jq '.status = "scan_complete"' .lumber-hack/runs/001/meta.json > meta.tmp
  mv meta.tmp .lumber-hack/runs/001/meta.json

  result="$(_cleanup_archive_run 001 "$expected")"

  [ "$(jq -r '.ok' <<< "$result")" = "false" ]
  [[ "$(jq -r '.reason' <<< "$result")" == *"classification changed"* ]]
  [ -d .lumber-hack/runs/001 ]
}

@test "clean defaults to non-completed candidates and preserves monotonic ids" {
  create_run_fixture 001
  create_completed_run_fixture 002
  printf '[{"title":"preserved"}]\n' > .lumber-hack/runs/001/tickets.json

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" clean --dangerous -j

  [ "$status" -eq 0 ]
  [ "$(jq -r '.status' <<< "$output")" = "cleaned" ]
  [ "$(jq -r '.candidates | map(.run_id) | join(",")' <<< "$output")" = "001" ]
  [ "$(jq -r '.archived[0].path' <<< "$output")" = "$(find .lumber-hack/aborted-runs -mindepth 2 -maxdepth 2 -type d -name run -print | sed 's#^./##')" ]
  [ -d "$(jq -r '.archived[0].path' <<< "$output")" ]
  jq -e '.[0].title == "preserved"' "$(jq -r '.archived[0].path' <<< "$output")/tickets.json" >/dev/null
  [ "$(jq -r '.archived_paths[0]' <<< "$output")" = "$(jq -r '.archived[0].path' <<< "$output")" ]
  [ "$(jq -r '.classifications[0].classification' <<< "$output")" = "active:unknown" ]
  [ -d .lumber-hack/runs/002 ]
  [ "$(_generate_run_id)" = "003" ]
}

@test "clean includes completed runs and normalizes all keep selector forms before mutation" {
  create_run_fixture 001
  create_run_fixture 002
  create_completed_run_fixture 003

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" clean --completed --keep 1,latest 2 --keep 001 --dangerous --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.status' <<< "$output")" = "nothing_to_clean" ]
  [ "$(jq -r '.kept_runs | join(",")' <<< "$output")" = "001,002,003" ]
  [ "$(find .lumber-hack/runs -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d ' ')" = "3" ]
}

@test "latest and explicit keep resolve against all active runs without completed cleanup" {
  create_run_fixture 001
  create_completed_run_fixture 002 pipeline_complete

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" clean --keep latest --keep 002 --dangerous --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.kept_runs | join(",")' <<< "$output")" = "002" ]
  [ "$(jq -r '.archived | map(.run_id) | join(",")' <<< "$output")" = "001" ]
  [ -d .lumber-hack/runs/002 ]
}

@test "clean validates every keep selector before moving any run" {
  create_run_fixture 001
  create_run_fixture 002

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" clean --keep 1,999 --dangerous --json

  [ "$status" -eq 1 ]
  [[ "$output" == *"invalid --keep selector"* ]]
  [ -d .lumber-hack/runs/001 ]
  [ -d .lumber-hack/runs/002 ]
  [ ! -d .lumber-hack/aborted-runs ]
}

@test "clean rejects empty comma-separated selectors before moving any run" {
  create_run_fixture 001

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" clean --keep 1, --dangerous --json

  [ "$status" -eq 1 ]
  [[ "$output" == *"--keep contains an empty selector"* ]]
  [ -d .lumber-hack/runs/001 ]
}

@test "clean requires dangerous outside a TTY" {
  create_run_fixture 001

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" clean --json

  [ "$status" -eq 1 ]
  [[ "$output" == *"Pass --dangerous for non-interactive cleanup"* ]]
  [ -d .lumber-hack/runs/001 ]
}

@test "clean refuses live locks without stopping work or changing tickets" {
  create_run_fixture 001
  printf '[{"title":"unchanged"}]\n' > .lumber-hack/runs/001/tickets.json
  sleep 30 &
  CLEAN_TEST_PID="$!"
  mkdir -p .lumber-hack/runs/001/.lock
  printf 'pid=%s started=2026-07-12T00:00:00Z cwd=%s\n' "$CLEAN_TEST_PID" "$TEST_PROJECT_DIR" > .lumber-hack/runs/001/.lock/owner

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" clean --dangerous --json

  [ "$status" -eq 1 ]
  [ "$(jq -r '.status' <<< "$output")" = "partial_failure" ]
  [ "$(jq -r '.failures[0].kind' <<< "$output")" = "live_work_detected" ]
  kill -0 "$CLEAN_TEST_PID"
  jq -e '.[0].title == "unchanged"' .lumber-hack/runs/001/tickets.json >/dev/null
  [ -d .lumber-hack/runs/001 ]
}

@test "clean cannot acquire a project held by another command" {
  create_run_fixture 001
  sleep 30 &
  CLEAN_TEST_PID="$!"
  mkdir -p .lumber-hack/.lock/command
  printf 'pid=%s command=run started=2026-07-12T00:00:00Z cwd=%s\n' "$CLEAN_TEST_PID" "$TEST_PROJECT_DIR" > .lumber-hack/.lock/command/owner

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" clean --dangerous --json

  [ "$status" -eq 1 ]
  [[ "$output" == *"Another lumber-hack command is already active"* ]]
  [ -d .lumber-hack/runs/001 ]
}

@test "clean reports a live registered process while excluding its own project lock" {
  create_run_fixture 001
  sleep 30 &
  CLEAN_TEST_PID="$!"
  _register_watchdog_process "$CLEAN_TEST_PID" "" "" "" sleep 30 >/dev/null

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" clean --dangerous --json

  [ "$status" -eq 1 ]
  [ "$(jq -r '.failures[0].conflicts | map(.kind) | join(",")' <<< "$output")" = "registry" ]
  [ -d .lumber-hack/runs/001 ]
}

@test "an ownerless project lock reservation cannot be stolen" {
  mkdir -p .lumber-hack/.lock/command

  run bash -lc 'source "$1/funcs/helpers.sh"; cd "$2"; _setup; _acquire_project_command_lock clean' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"

  [ "$status" -eq 1 ]
  [[ "$output" == *"Another lumber-hack command is already active"* ]]
  [ -d .lumber-hack/.lock/command ]
}

@test "clean holds the project lock through the archive rename" {
  create_run_fixture 001
  real_mv="$(command -v mv)"
  mkdir -p "$TEST_PROJECT_DIR/mockbin"
  cat > "$TEST_PROJECT_DIR/mockbin/mv" <<'EOF'
#!/usr/bin/env bash
touch "$CLEAN_MOVE_MARKER"
sleep 3
exec "$REAL_MV" "$@"
EOF
  chmod +x "$TEST_PROJECT_DIR/mockbin/mv"

  PATH="$TEST_PROJECT_DIR/mockbin:$PATH" REAL_MV="$real_mv" CLEAN_MOVE_MARKER="$TEST_PROJECT_DIR/move.started" \
    bash "$LUMBERHACK_DIR/lumber-hack.sh" clean --dangerous --json > "$TEST_PROJECT_DIR/clean.out" 2>&1 &
  CLEAN_TEST_PID="$!"
  for _ in {1..50}; do
    [[ -f "$TEST_PROJECT_DIR/move.started" ]] && break
    sleep 0.1
  done
  [ -f "$TEST_PROJECT_DIR/move.started" ]

  run bash -lc 'source "$1/funcs/helpers.sh"; cd "$2"; _setup; _acquire_project_command_lock apply' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"

  [ "$status" -eq 1 ]
  [[ "$output" == *"Another lumber-hack command is already active"* ]]
  wait "$CLEAN_TEST_PID"
  CLEAN_TEST_PID=""
  [ "$(jq -r '.status' "$TEST_PROJECT_DIR/clean.out")" = "cleaned" ]
}

@test "clean rejects a symlinked run entry" {
  outside_run="$TEST_PROJECT_DIR/outside-run"
  mkdir -p "$outside_run"
  printf '{"run_id":"001"}\n' > "$outside_run/meta.json"
  ln -s "$outside_run" .lumber-hack/runs/001 2>/dev/null || skip "symbolic links are unavailable"
  [[ -L .lumber-hack/runs/001 ]] || skip "symbolic links are unavailable"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" clean --dangerous --json

  [ "$status" -eq 1 ]
  [[ "$(jq -r '.failures[0].message' <<< "$output")" == *"symlinked"* ]]
  [ -f "$outside_run/meta.json" ]
}

@test "clean rejects a symlinked archive parent" {
  create_run_fixture 001
  outside_archive="$TEST_PROJECT_DIR/outside-archive"
  mkdir -p "$outside_archive"
  ln -s "$outside_archive" .lumber-hack/aborted-runs 2>/dev/null || skip "symbolic links are unavailable"
  [[ -L .lumber-hack/aborted-runs ]] || skip "symbolic links are unavailable"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" clean --dangerous --json

  [ "$status" -eq 1 ]
  [[ "$(jq -r '.failures[0].message' <<< "$output")" == *"symlinked"* ]]
  [ -d .lumber-hack/runs/001 ]
  [ -z "$(find "$outside_archive" -mindepth 1 -print -quit)" ]
}

@test "partial human output names archived paths and failed run reasons" {
  create_run_fixture 001
  create_run_fixture 002
  real_mv="$(command -v mv)"
  mkdir -p "$TEST_PROJECT_DIR/mockbin"
  cat > "$TEST_PROJECT_DIR/mockbin/mv" <<'EOF'
#!/usr/bin/env bash
if [[ " $* " == *"/runs/002 "* ]]; then
  exit 1
fi
exec "$REAL_MV" "$@"
EOF
  chmod +x "$TEST_PROJECT_DIR/mockbin/mv"

  run env PATH="$TEST_PROJECT_DIR/mockbin:$PATH" REAL_MV="$real_mv" \
    bash "$LUMBERHACK_DIR/lumber-hack.sh" clean --dangerous

  [ "$status" -eq 1 ]
  [[ "$output" == *"Archived run 001: .lumber-hack/aborted-runs/001-"* ]]
  [[ "$output" == *"Failed run 002: Atomic archive rename failed; source remained in place."* ]]
  [ -d .lumber-hack/runs/002 ]
}

@test "clean preserves ticket and adapter bytes while archiving" {
  create_run_fixture 001
  mkdir -p .lumber-hack/adapters
  printf '[{"title":"immutable"}]\n' > .lumber-hack/runs/001/tickets.json
  printf 'adapter-state\n' > .lumber-hack/adapters/state.txt
  ticket_hash="$(sha256sum .lumber-hack/runs/001/tickets.json | awk '{print $1}')"
  adapter_hash="$(sha256sum .lumber-hack/adapters/state.txt | awk '{print $1}')"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" clean --dangerous --json

  [ "$status" -eq 0 ]
  archive_path="$(jq -r '.archived[0].path' <<< "$output")"
  [ "$(sha256sum "$archive_path/tickets.json" | awk '{print $1}')" = "$ticket_hash" ]
  [ "$(sha256sum .lumber-hack/adapters/state.txt | awk '{print $1}')" = "$adapter_hash" ]
}

@test "cleanup decision collection asks once per unkept candidate before mutation" {
  candidates='[{"run_id":"001","classification":"active:scan_complete"},{"run_id":"002","classification":"invalid_metadata"},{"run_id":"003","classification":"active:unknown"}]'
  answers_file="$TEST_PROJECT_DIR/answers"
  printf 'yes\nno\n' > "$answers_file"
  ask_yn() {
    printf '%s\n' "$1" >> "$TEST_PROJECT_DIR/prompts"
    IFS= read -r answer <&9
    [[ "$answer" == "yes" ]]
  }

  exec 9<"$answers_file"
  result="$(_cleanup_collect_decisions "$candidates" '["002"]' 0)"
  exec 9<&-

  [ "$(jq -r '.archive | join(",")' <<< "$result")" = "001" ]
  [ "$(jq -r '.declined | join(",")' <<< "$result")" = "003" ]
  [ "$(wc -l < "$TEST_PROJECT_DIR/prompts" | tr -d ' ')" = "2" ]
  [ -d .lumber-hack/runs ]
}
