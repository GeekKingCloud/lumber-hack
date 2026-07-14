#!/usr/bin/env bats
# tests/unit/resume.bats - same-run lifecycle continuation tests

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  MOCK_BIN_DIR=$(create_mock_coding_agent)
  _set_config_var "$CONFIG_FILE" "ADAPTER" "test_ticket_manager"
  _set_config_var "$CONFIG_FILE" "LUMBERHACK_ASSESS_MAX_ROUNDS" "8"
  for stage in SCAN ASSESS DELEGATE SLICE TICKET REALIGN APPLY; do
    _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_${stage}" "90"
  done
  export DELEGATE_MINIMAL=1
}

teardown() {
  if [[ -n "${RESUME_TEST_PID:-}" ]]; then
    kill "$RESUME_TEST_PID" >/dev/null 2>&1 || true
    wait "$RESUME_TEST_PID" 2>/dev/null || true
  fi
  teardown_project
}

require_resume_symlinks() {
  mkdir -p "$TEST_PROJECT_DIR/symlink-probe-target" "$TEST_PROJECT_DIR/symlink-probe"
  ln -s "$TEST_PROJECT_DIR/symlink-probe-target" "$TEST_PROJECT_DIR/symlink-probe/link" 2>/dev/null ||
    skip "symbolic links are unavailable"
  [[ -L "$TEST_PROJECT_DIR/symlink-probe/link" ]] || skip "symbolic links are not represented as links by this shell"
  rm "$TEST_PROJECT_DIR/symlink-probe/link"
}

seed_ready_run() {
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/001/
  printf '{"classification":"existing prototype","evidence":[],"key_files":[],"missing_foundations":[],"constraints":[],"verification_commands":[]}\n' > .lumber-hack/runs/001/scan_metadata.json
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumber-hack/runs/001/
  RUN_ID=001 RUN_DIR=.lumber-hack/runs/001 _delivery_target_write_from_plan .lumber-hack/runs/001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/disciplines-minimal.json" .lumber-hack/runs/001/disciplines.json
  jq '.status="delegation_complete" | .discipline_count=1' .lumber-hack/runs/001/meta.json > .lumber-hack/runs/001/meta.tmp
  mv .lumber-hack/runs/001/meta.tmp .lumber-hack/runs/001/meta.json
}

seed_apply_boundary_run() {
  local run_id="${1:-001}" run_dir=".lumber-hack/runs/${1:-001}" source_dir digest
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  source_dir="$LUMBERHACK_REPO_DIR/.lumber-hack.example/runs/001"
  create_run_fixture "$run_id"
  for name in project_context.md scan_metadata.json development_plan.md disciplines.json slices.json slice-flags.json unapproved_tickets.json ticket-flags.json tickets.json; do
    cp "$source_dir/$name" "$run_dir/$name"
  done
  RUN_ID="$run_id" RUN_DIR="$run_dir" _delivery_target_write_from_plan "$run_dir"
  jq -n --slurpfile slices "$run_dir/slices.json" '
    [$slices[0] | to_entries[] | {id:(.key + 1),discipline:.value.discipline,slice:.value.slice}]
  ' > "$run_dir/ticket-sources.json"
  digest="$(_run_retry_ticket_digest "$run_dir")"
  jq --arg digest "$digest" '
    .status="apply_started"
    | .apply={status:"started",attempt_id:"a1",adapter:"test_ticket_manager",ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z"}
  ' "$run_dir/meta.json" > "$run_dir/meta.tmp"
  mv "$run_dir/meta.tmp" "$run_dir/meta.json"
}

@test "resume rejects source injection because it resumes recorded state" {
  create_run_fixture 001
  for option in --scan --spec --scan-from --assess-from; do
    run bash "$LUMBERHACK_DIR/resume.sh" 001 "$option" value
    [ "$status" -ne 0 ]
    [[ "$output" == *"unknown option for resume: $option"* ]]
  done
}

@test "resume refuses to replay an ambiguous apply attempt" {
  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-approved.json" .lumber-hack/runs/001/tickets.json
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  digest="$(_run_retry_ticket_digest .lumber-hack/runs/001)"
  jq --arg digest "$digest" '.status="apply_started" | .apply={status:"started",attempt_id:"a1",adapter:"test_ticket_manager",ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z"}' \
    .lumber-hack/runs/001/meta.json > .lumber-hack/runs/001/meta.tmp
  mv .lumber-hack/runs/001/meta.tmp .lumber-hack/runs/001/meta.json

  run bash "$LUMBERHACK_DIR/resume.sh" 001
  [ "$status" -ne 0 ]
  [[ "$output" == *"apply will not be replayed"* ]]
  [ ! -f adapter-apply.log ]
  [ ! -d .lumber-hack/runs/002 ]
}

@test "resume applies after confirmed no-side-effects reconciliation without rerunning planning" {
  seed_apply_boundary_run 001
  digest="$(_run_retry_ticket_digest .lumber-hack/runs/001)"
  before="$(_run_retry_tree_hash .lumber-hack/runs/001)"
  jq -n --arg digest "$digest" '{attempt_id:"a1",adapter:"test_ticket_manager",ticket_digest:$digest,resolution:"confirmed_no_side_effects"}' \
    > .lumber-hack/runs/001/apply-reconciliation.json

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/resume.sh" 001 --quiet --json
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.executed_steps | join(",")')" = apply ]
  [ "$(printf '%s\n' "$output" | jq -r '.status')" = pipeline_complete ]
  [ ! -d .lumber-hack/runs/002 ]
  [ -f adapter-apply.log ]
  after="$(_run_retry_tree_hash .lumber-hack/runs/001)"
  [ "$before" != "$after" ]
  cmp "$LUMBERHACK_REPO_DIR/.lumber-hack.example/runs/001/project_context.md" .lumber-hack/runs/001/project_context.md
  cmp "$LUMBERHACK_REPO_DIR/.lumber-hack.example/runs/001/disciplines.json" .lumber-hack/runs/001/disciplines.json
}

@test "resume finishes confirmed-complete reconciliation without rerunning stages" {
  seed_apply_boundary_run 001
  digest="$(_run_retry_ticket_digest .lumber-hack/runs/001)"
  write_confirmed_complete_reconciliation \
    .lumber-hack/runs/001 a1 test_ticket_manager "$digest"

  run bash "$LUMBERHACK_DIR/resume.sh" 001 --quiet --json
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.executed_steps | length')" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.status')" = pipeline_complete ]
  jq -e '.status == "pipeline_complete" and .apply.status == "completed"
    and .apply.attempt_id == "a1" and .apply.adapter == "test_ticket_manager"
    and .apply.reconciled == true and .apply.reconciliation_resolution == "confirmed_complete"
    and .apply.ticket_count == 2 and .apply.adapter_result.status == "imported"
    and .apply.verifier.method == "test_adapter_query"' \
    .lumber-hack/runs/001/meta.json >/dev/null
  [ ! -f adapter-apply.log ]
}

@test "resume recognizes a completed receipt written before final metadata status" {
  seed_apply_boundary_run 001
  run_dir="$(cd -P .lumber-hack/runs/001 && pwd -P)"
  attempt_dir="$run_dir/apply-attempts/a1"
  digest="$(_run_retry_ticket_digest "$run_dir")"
  ticket_count="$(jq 'length' "$run_dir/tickets.json")"
  mkdir -p "$attempt_dir"
  cp "$run_dir/tickets.json" "$attempt_dir/tickets.json"
  jq -n --arg project_root "$TEST_PROJECT_DIR" --arg run_dir "$run_dir" --arg digest "$digest" \
    --arg output "$attempt_dir/adapter-output.json" --slurpfile tickets "$run_dir/tickets.json" '
      {operation:"import_tickets",project_root:$project_root,run_id:"001",run_dir:$run_dir,attempt_id:"a1",
       adapter:"test_ticket_manager",ticket_digest:$digest,output_path:$output,tickets:$tickets[0]}
    ' > "$attempt_dir/adapter-request.json"
  cp "$attempt_dir/adapter-request.json" "$run_dir/adapter-request.json"
  jq -n --argjson count "$ticket_count" '{ok:true,status:"imported",imported_count:$count}' \
    > "$attempt_dir/adapter-output.json"
  cp "$attempt_dir/adapter-output.json" "$run_dir/adapter-output.json"
  jq -n --arg run_dir "$run_dir" --arg digest "$digest" '
    {status:"started",attempt_id:"a1",adapter:"test_ticket_manager",ticket_digest:$digest,
     started_at:"2026-01-01T00:00:00Z",request_file:($run_dir + "/apply-attempts/a1/adapter-request.json"),
     result_file:($run_dir + "/apply-attempts/a1/adapter-output.json")}
    ' > "$run_dir/apply-attempt.json"
  jq -n --arg digest "$digest" --argjson count "$ticket_count" --slurpfile result "$run_dir/adapter-output.json" '
    {status:"completed",attempt_id:"a1",adapter:"test_ticket_manager",ticket_digest:$digest,
     started_at:"2026-01-01T00:00:00Z",completed_at:"2026-01-01T00:01:00Z",ticket_count:$count,
     adapter_result:$result[0]}
    ' \
    > .lumber-hack/runs/001/apply-receipt.json

  run _run_retry_apply_artifacts_match_identity "$run_dir" a1 test_ticket_manager "$digest"
  [ "$status" -eq 0 ]
  run _run_retry_receipt_completion_matches "$run_dir" a1 test_ticket_manager "$digest"
  [ "$status" -eq 0 ]

  run bash "$LUMBERHACK_DIR/resume.sh" 001 --quiet --json
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.executed_steps | length')" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.status')" = pipeline_complete ]
  jq -e '.status == "pipeline_complete" and .apply.status == "completed"
    and .apply.attempt_id == "a1" and .apply.adapter == "test_ticket_manager"
    and .apply.adapter_result.ok == true' .lumber-hack/runs/001/meta.json >/dev/null
  [ ! -f adapter-apply.log ]
}

@test "resume defaults to latest and does not allocate another run" {
  create_run_fixture 001
  run bash "$LUMBERHACK_DIR/resume.sh"
  [ "$status" -ne 0 ]
  [ ! -d .lumber-hack/runs/002 ]
}

@test "resume rejects skip and removed run selector flags" {
  seed_ready_run
  run bash "$LUMBERHACK_DIR/resume.sh" --skip scan
  [ "$status" -ne 0 ]
  [[ "$output" == *"unknown option for resume: --skip"* ]]

  run bash "$LUMBERHACK_DIR/resume.sh" --run latest
  [ "$status" -ne 0 ]
  [[ "$output" == *"unknown option for resume: --run"* ]]
}

@test "resume aliases preserve same-run continuation" {
  for alias_name in redouble unpause; do
    rm -rf .lumber-hack/runs/001
    seed_ready_run
    run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet "$alias_name" 1 --json
    [ "$status" -eq 0 ]
    [ "$(printf '%s\n' "$output" | jq -r '.run_id')" = 001 ]
    [ "$(printf '%s\n' "$output" | jq -r '.status')" = pipeline_complete ]
    [ ! -d .lumber-hack/runs/002 ]
  done
}

@test "resume preserves a run created with recorded assumption mode" {
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/run.sh" --assume --quiet --json "Build test app"
  [ "$status" -eq 0 ]
  [ "$(jq -r '.assume' .lumber-hack/runs/001/invocation.json)" = true ]

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/resume.sh" --quiet --json
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.run_id')" = 001 ]
  [ "$(printf '%s\n' "$output" | jq -r '.status')" = pipeline_complete ]
  [ ! -d .lumber-hack/runs/002 ]
}

@test "resume rejects missing invocation metadata before cancellation or repair" {
  create_run_fixture 001
  rm .lumber-hack/runs/001/invocation.json

  run bash "$LUMBERHACK_DIR/resume.sh" 001 --json

  [ "$status" -ne 0 ]
  [[ "$output" == *"missing valid invocation metadata"* ]]
  [ ! -f .lumber-hack/runs/001/resume-cancel.json ]
}

@test "resume rejects changed or blank invocation metadata before cancellation" {
  create_run_fixture 001
  jq '.assume = true' .lumber-hack/runs/001/invocation.json > .lumber-hack/runs/001/invocation.tmp
  mv .lumber-hack/runs/001/invocation.tmp .lumber-hack/runs/001/invocation.json

  run bash "$LUMBERHACK_DIR/resume.sh" 001 --json

  [ "$status" -ne 0 ]
  [[ "$output" == *"missing valid invocation metadata"* ]]
  [ ! -f .lumber-hack/runs/001/resume-cancel.json ]

  jq '.concept = ""' .lumber-hack/runs/001/invocation.json > .lumber-hack/runs/001/invocation.tmp
  mv .lumber-hack/runs/001/invocation.tmp .lumber-hack/runs/001/invocation.json
  sync_run_invocation_digest .lumber-hack/runs/001

  run bash "$LUMBERHACK_DIR/resume.sh" 001 --json

  [ "$status" -ne 0 ]
  [[ "$output" == *"missing valid invocation metadata"* ]]
  [ ! -f .lumber-hack/runs/001/resume-cancel.json ]
}

@test "resume preflight clears stale command and run locks" {
  seed_ready_run
  mkdir -p .lumber-hack/.lock/command .lumber-hack/runs/001/.lock
  printf 'pid=999999 command=run started=now cwd=%s\n' "$TEST_PROJECT_DIR" > .lumber-hack/.lock/command/owner
  printf 'pid=999998 started=now cwd=%s\n' "$TEST_PROJECT_DIR" > .lumber-hack/runs/001/.lock/owner

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/resume.sh" --quiet --json
  [ "$status" -eq 0 ]
  jq -e '.stale_count == 2 and .cancelled_count == 0' .lumber-hack/runs/001/resume-cancel.json >/dev/null
  [ ! -f .lumber-hack/.lock/command/owner ]
}

@test "resume rejects a linked runtime registry without signaling outside work" {
  require_resume_symlinks
  seed_ready_run
  mkdir -p .lumber-hack/runtime "$TEST_PROJECT_DIR/outside-resume-processes"
  rm -rf .lumber-hack/runtime/processes
  sleep 30 &
  RESUME_TEST_PID=$!
  jq -n --arg pid "$RESUME_TEST_PID" --arg project_root "$TEST_PROJECT_DIR" \
    '{pid:($pid|tonumber),project_root:$project_root,command:"outside",stage:"scan"}' \
    > "$TEST_PROJECT_DIR/outside-resume-processes/${RESUME_TEST_PID}.json"
  ln -s "$TEST_PROJECT_DIR/outside-resume-processes" .lumber-hack/runtime/processes

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/resume.sh" 001 --quiet --json

  [ "$status" -ne 0 ]
  kill -0 "$RESUME_TEST_PID" >/dev/null 2>&1
  [ -f "$TEST_PROJECT_DIR/outside-resume-processes/${RESUME_TEST_PID}.json" ]
  [ ! -e .lumber-hack/.lock/command/owner ]
}

@test "resume rejects manual repair mode flags" {
  seed_ready_run
  for option in --fix --no-fix; do
    run bash "$LUMBERHACK_DIR/resume.sh" "$option"
    [ "$status" -ne 0 ]
    [[ "$output" == *"unknown option for resume: $option"* ]]
  done
}

@test "resume automatically reconstructs missing metadata when needed" {
  seed_ready_run
  rm .lumber-hack/runs/001/meta.json
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/resume.sh" --quiet -j
  [ "$status" -eq 0 ]
  jq -e '.fix.outcome == "repaired" and .fix.method == "deterministic_bounded" and .fix.before.status == "missing_meta" and .status == "delegation_complete"' .lumber-hack/runs/001/resume-check-fix.json >/dev/null
  [ ! -e .lumber-hack/.lock/command/owner ]
}

@test "resume automatically reconstructs malformed metadata without changing planning evidence" {
  local backup_file
  seed_ready_run
  cp .lumber-hack/runs/001/project_context.md "$TEST_PROJECT_DIR/original-project-context.md"
  printf '{invalid\n' > "$TEST_PROJECT_DIR/original-meta.json"
  cp "$TEST_PROJECT_DIR/original-meta.json" .lumber-hack/runs/001/meta.json

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/resume.sh" --quiet -j

  [ "$status" -eq 0 ]
  jq -e '.fix.outcome == "repaired" and .fix.method == "deterministic_bounded" and .fix.before.status == "invalid_meta" and .status == "delegation_complete"' .lumber-hack/runs/001/resume-check-fix.json >/dev/null
  backup_file="$(jq -r '.fix.before_report.dir + "/meta.before-repair.json"' .lumber-hack/runs/001/resume-check-fix.json)"
  [ -f "$backup_file" ]
  [ ! -L "$backup_file" ]
  cmp "$TEST_PROJECT_DIR/original-meta.json" "$backup_file"
  jq -e '. as $root | ($root.fix.changed_paths | length) == 2 and (($root.fix.changed_paths | index($root.run_dir + "/meta.json")) != null) and (($root.fix.changed_paths | index($root.fix.before_report.dir + "/meta.before-repair.json")) != null)' .lumber-hack/runs/001/resume-check-fix.json >/dev/null
  jq -e '.run_id == "001"' .lumber-hack/runs/001/meta.json >/dev/null
  cmp "$TEST_PROJECT_DIR/original-project-context.md" .lumber-hack/runs/001/project_context.md
  [ ! -e .lumber-hack/.lock/command/owner ]
}

@test "ordinary resume sends realign failures back through the realign stage" {
  seed_apply_boundary_run 001
  rm .lumber-hack/runs/001/tickets.json
  jq '.status="realign_failed" | del(.apply) | .realign={status:"failed",reason:"invalid_ticket_contract",error:"retry realign"}' \
    .lumber-hack/runs/001/meta.json > .lumber-hack/runs/001/meta.tmp
  mv .lumber-hack/runs/001/meta.tmp .lumber-hack/runs/001/meta.json

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/resume.sh" 001 --quiet --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.executed_steps | join(",")' <<< "$output")" = "realign,apply" ]
  [ ! -f .lumber-hack/runs/001/resume-check-fix.json ]
}
