#!/usr/bin/env bats
# tests/unit/retry.bats - immutable planning-lineage retry tests

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  MOCK_BIN_DIR=$(create_mock_coding_agent)
  _set_config_var "$CONFIG_FILE" "ADAPTER" "test_ticket_manager"
  _set_config_var "$CONFIG_FILE" "LUMBERHACK_ASSESS_MAX_ROUNDS" "8"
  export DELEGATE_MINIMAL=1
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
}

teardown() { teardown_project; }

seed_scan() {
  local id="$1" d=".lumber-hack/runs/$1"
  create_run_fixture "$id"
  jq '.concept = "Build a focused local app"' "$d/meta.json" > "$d/meta.tmp" && mv "$d/meta.tmp" "$d/meta.json"
  printf '# Project Context\n\nValidated context.\n' > "$d/project_context.md"
  printf '{"classification":"greenfield","evidence":[],"key_files":[],"missing_foundations":[],"constraints":[],"verification_commands":[]}\n' > "$d/scan_metadata.json"
}

seed_complete_assessment() {
  local d="$1"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" "$d/development_plan.md"
  RUN_ID="$(basename "$d")" RUN_DIR="$d" _delivery_target_write_from_plan "$d"
}

seed_completed_receipt_apply() {
  local d="$1" run_id run_real attempt="a1" digest count request output
  run_id="$(basename "$d")"
  run_real="$(cd -P -- "$d" && pwd -P)"
  digest="$(_run_retry_ticket_digest "$d")"
  count="$(jq 'length' "$d/tickets.json")"
  mkdir -p "$d/apply-attempts/$attempt"
  cp "$d/tickets.json" "$d/apply-attempts/$attempt/tickets.json"
  request="$d/apply-attempts/$attempt/adapter-request.json"
  output="$d/apply-attempts/$attempt/adapter-output.json"
  jq -n \
    --arg project_root "$PWD" --arg run_id "$run_id" --arg run_dir "$run_real" \
    --arg attempt "$attempt" --arg adapter "opaque" --arg digest "$digest" \
    --arg output "$run_real/apply-attempts/$attempt/adapter-output.json" \
    --slurpfile tickets "$d/tickets.json" \
    '{operation:"import_tickets",project_root:$project_root,run_id:$run_id,run_dir:$run_dir,attempt_id:$attempt,adapter:$adapter,ticket_digest:$digest,output_path:$output,tickets:$tickets[0]}' \
    > "$request"
  jq -n --argjson count "$count" '{ok:true,status:"imported",imported_count:$count}' > "$output"
  cp "$request" "$d/adapter-request.json"
  cp "$output" "$d/adapter-output.json"
  jq -n \
    --arg attempt "$attempt" --arg adapter "opaque" --arg digest "$digest" \
    --arg request "$run_real/apply-attempts/$attempt/adapter-request.json" \
    --arg output "$run_real/apply-attempts/$attempt/adapter-output.json" \
    '{status:"started",attempt_id:$attempt,adapter:$adapter,ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z",request_file:$request,result_file:$output}' \
    > "$d/apply-attempt.json"
  jq -n \
    --arg attempt "$attempt" --arg adapter "opaque" --arg digest "$digest" --argjson count "$count" \
    --slurpfile result "$output" \
    '{status:"completed",attempt_id:$attempt,adapter:$adapter,ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z",completed_at:"2026-01-01T00:01:00Z",ticket_count:$count,adapter_result:$result[0]}' \
    > "$d/apply-receipt.json"
  jq \
    --arg attempt "$attempt" --arg adapter "opaque" --arg digest "$digest" --argjson count "$count" \
    --slurpfile result "$output" \
    '.status="pipeline_complete" | .apply={status:"completed",attempt_id:$attempt,adapter:$adapter,ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z",completed_at:"2026-01-01T00:01:00Z",ticket_count:$count,adapter_result:$result[0]}' \
    "$d/meta.json" > "$d/meta.tmp" && mv "$d/meta.tmp" "$d/meta.json"
}

@test "retry defaults to latest, allocates monotonically, preserves source, and omits incidental state" {
  seed_scan 001
  mkdir -p .lumber-hack/aborted-runs/004-old/run .lumber-hack/runs/001/check_reports .lumber-hack/runs/001/agent-tasks/stale .lumber-hack/runs/001/logs
  printf stale > .lumber-hack/runs/001/check_reports/001.md
  printf stale > .lumber-hack/runs/001/agent-tasks/stale/request.json
  printf stale > .lumber-hack/runs/001/logs/source-only.log
  printf stale > .lumber-hack/runs/001/raw.log
  before="$(_run_retry_tree_hash .lumber-hack/runs/001)"

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/retry.sh" --assume -j
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.run_id')" = "005" ]
  [ "$(printf '%s\n' "$output" | jq -r '.source_run_id')" = "001" ]
  [ "$before" = "$(_run_retry_tree_hash .lumber-hack/runs/001)" ]
  jq -e '.source_immutable == true and .first_incomplete_stage == "assess"' .lumber-hack/runs/005/retry-lineage.json >/dev/null
  [ ! -e .lumber-hack/runs/005/raw.log ]
  [ ! -e .lumber-hack/runs/005/check_reports/001.md ]
  [ ! -e .lumber-hack/runs/005/agent-tasks/stale/request.json ]
  [ ! -e .lumber-hack/runs/005/logs/source-only.log ]
}

@test "retry starting at scan uses the preallocated destination run" {
  create_run_fixture 001
  jq '.concept="Build a focused local app"' .lumber-hack/runs/001/meta.json > .lumber-hack/runs/001/meta.tmp
  mv .lumber-hack/runs/001/meta.tmp .lumber-hack/runs/001/meta.json

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/retry.sh" 001 --assume --json
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.run_id')" = 002 ]
  [ "$(printf '%s\n' "$output" | jq -r '.first_incomplete_stage')" = scan ]
  [ "$(printf '%s\n' "$output" | jq -r '.executed_steps[0]')" = scan ]
  [ -f .lumber-hack/runs/002/project_context.md ]
  [ ! -d .lumber-hack/runs/003 ]
}

@test "retry accepts only its lifecycle selector and output options" {
  seed_scan 001
  for option in --skip --fix --no-fix --scan --spec --scan-from --assess-from --run; do
    run bash "$LUMBERHACK_DIR/retry.sh" "$option"
    [ "$status" -ne 0 ]
    [[ "$output" == *"unknown option for retry"* ]]
  done

  run bash "$LUMBERHACK_DIR/retry.sh" concept
  [ "$status" -ne 0 ]
  [[ "$output" == *"Unknown run id"* ]]
}

@test "retry refuses a live source run before allocation" {
  seed_scan 001
  mkdir -p .lumber-hack/runs/001/.lock
  printf 'pid=%s started=now cwd=%s\n' "$$" "$PWD" > .lumber-hack/runs/001/.lock/owner
  run bash "$LUMBERHACK_DIR/retry.sh" 001
  [ "$status" -ne 0 ]
  [[ "$output" == *"source run is live"* ]]
  [ ! -d .lumber-hack/runs/002 ]

}

@test "retry refuses a symlinked source run before allocation" {
  seed_scan 001
  mkdir outside
  mv .lumber-hack/runs/001 outside/001
  ln -s "$PWD/outside/001" .lumber-hack/runs/001 2>/dev/null || skip "symbolic links are unavailable"
  if [[ ! -L .lumber-hack/runs/001 ]] && ! readlink .lumber-hack/runs/001 >/dev/null 2>&1; then
    skip "the platform did not create a detectable symbolic link"
  fi
  run bash "$LUMBERHACK_DIR/retry.sh" 001
  [ "$status" -ne 0 ]
  [[ "$output" == *"must not be a symlink"* ]]
}

@test "retry archives a destination when its immutable source changes during copy" {
  seed_scan 001
  mkdir mock-copy
  real_cp="$(command -v cp)"
  cat > mock-copy/cp <<EOF
#!/usr/bin/env bash
"$real_cp" "\$@"
if [[ "\${RETRY_DRIFT_ONCE:-0}" == 1 && ! -f "$PWD/drift-triggered" ]]; then
  printf drift > "$PWD/drift-triggered"
  printf '\nchanged during retry\n' >> "$PWD/.lumber-hack/runs/001/project_context.md"
fi
EOF
  chmod +x mock-copy/cp

  run env RETRY_DRIFT_ONCE=1 PATH="$PWD/mock-copy:$PATH" bash "$LUMBERHACK_DIR/retry.sh" 001 --json
  [ "$status" -ne 0 ]
  [[ "$output" == *"rejected destination 002 was archived"* ]]
  [ ! -d .lumber-hack/runs/002 ]
  [ -d .lumber-hack/aborted-runs/002-*/run ]
  [ "$(_latest_existing_run_id)" = 001 ]
}

@test "retry archives a provisional destination when preparation fails" {
  seed_scan 001
  mkdir mock-copy
  cat > mock-copy/cp <<'EOF'
#!/usr/bin/env bash
exit 71
EOF
  chmod +x mock-copy/cp

  run env PATH="$PWD/mock-copy:$PATH" bash "$LUMBERHACK_DIR/retry.sh" 001 --json
  [ "$status" -ne 0 ]
  [ ! -d .lumber-hack/runs/002 ]
  [ -d .lumber-hack/aborted-runs/002-*/run ]
  [ "$(_latest_existing_run_id)" = 001 ]
}

@test "partial slice and ticket progress is truncated to a valid contiguous prefix" {
  seed_scan 001
  d=.lumber-hack/runs/001
  seed_complete_assessment "$d"
  cat > "$d/disciplines.json" <<'JSON'
[{"discipline":"Architecture","context":"A"},{"discipline":"Core","context":"B"}]
JSON
  cat > "$d/slices.json" <<'JSON'
[{"discipline":"Architecture","slice":"First","context":"Valid"},{"discipline":"Core","slice":7,"context":"Invalid"},{"discipline":"Core","slice":"Stale","context":"Stale"}]
JSON
  printf '[{"discipline":"Architecture","slice":"First","flags":[]}]\n' > "$d/slice-flags.json"
  mkdir -p .lumber-hack/runs/002
  _run_retry_copy_prefix "$d" .lumber-hack/runs/002 slice
  jq -e 'length == 1 and .[0].slice == "First"' .lumber-hack/runs/002/slices.json >/dev/null

  cat > "$d/slices.json" <<'JSON'
[{"discipline":"Architecture","slice":"First","context":"Valid"},{"discipline":"Core","slice":"Second","context":"Valid"}]
JSON
  jq '[.[0], .[1] | .id = (if .id == 2 then 99 else .id end)]' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-approved.json" > "$d/unapproved_tickets.json"
  cat > "$d/ticket-sources.json" <<'JSON'
[{"id":1,"discipline":"Architecture","slice":"First"},{"id":2,"discipline":"Core","slice":"Second"}]
JSON
  printf '[{"discipline":"Architecture","slice":"First","flags":[]},{"discipline":"Core","slice":"Second","flags":[]}]\n' > "$d/ticket-flags.json"
  rm -rf .lumber-hack/runs/002
  mkdir -p .lumber-hack/runs/002
  _run_retry_copy_prefix "$d" .lumber-hack/runs/002 ticket
  jq -e 'length == 1 and .[0].id == 1' .lumber-hack/runs/002/unapproved_tickets.json >/dev/null
  jq -e 'length == 1 and .[0].id == 1' .lumber-hack/runs/002/ticket-sources.json >/dev/null
}

@test "retry preserves a validated v2 slice graph as one artifact set" {
  seed_scan 001
  d=.lumber-hack/runs/001
  seed_complete_assessment "$d"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/disciplines.json" "$d/disciplines.json"
  jq '[.[] | {discipline,slice,context}]' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json" > "$d/slice-candidates.json"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json" "$d/slices.json"
  jq '[.[] | {discipline,slice,flags:[]}]' "$d/slices.json" > "$d/slice-candidate-flags.json"
  jq -n --slurpfile slices "$d/slice-candidates.json" --slurpfile flags "$d/slice-candidate-flags.json" \
    '{schema_version:1,slices:$slices[0],flags:$flags[0]}' > "$d/slice-candidate-state.json"
  cp "$d/execution_memory.md" "$d/slice-graph-execution-memory.md"
  cp "$d/slice-candidate-flags.json" "$d/slice-flags.json"
  digest="$(_slices_graph_input_digest "$d/slice-candidates.json" "$d/slice-candidate-flags.json" "$d")"
  jq -n --arg digest "$digest" --slurpfile slices "$d/slices.json" --slurpfile flags "$d/slice-flags.json" \
    '{schema_version:2,status:"linked",input_digest:$digest,slices:$slices[0],flags:$flags[0]}' > "$d/slice-graph.json"

  mkdir -p .lumber-hack/runs/002
  _run_retry_copy_prefix "$d" .lumber-hack/runs/002 ticket
  cmp "$d/slice-candidates.json" .lumber-hack/runs/002/slice-candidates.json
  cmp "$d/slice-candidate-state.json" .lumber-hack/runs/002/slice-candidate-state.json
  cmp "$d/slice-graph-execution-memory.md" .lumber-hack/runs/002/slice-graph-execution-memory.md
  cmp "$d/slice-graph.json" .lumber-hack/runs/002/slice-graph.json
  cmp "$d/slices.json" .lumber-hack/runs/002/slices.json
  _slices_graph_artifacts_valid .lumber-hack/runs/002
}

@test "retry reconstructs a large v2 ticket prefix without argv expansion" {
  d=.lumber-hack/runs/001
  mkdir -p "$d"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json" "$d/slices.json"
  jq 'map(.description += ("A" * 6000))' \
    "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" > "$d/unapproved_tickets.json"
  jq 'to_entries | map({id:(.key + 1),slice_id:.value.slice_id,discipline:.value.discipline,slice:.value.slice})' \
    "$d/slices.json" > "$d/ticket-sources.json"
  jq 'map({discipline,slice,flags:[]})' "$d/slices.json" > "$d/ticket-flags.json"

  _run_retry_ticket_prefix "$d" "$d/kept.json" "$d/kept-sources.json"
  jq -e 'length == 10 and [.[].id] == [1,2,3,4,5,6,7,8,9,10]' "$d/kept.json" >/dev/null
  jq -e 'length == 10 and [.[].slice_id] == ["slice-1","slice-2","slice-3","slice-4","slice-5","slice-6","slice-7","slice-8","slice-9","slice-10"]' \
    "$d/kept-sources.json" >/dev/null
}

@test "partial assessment progress is preserved and destination mirrors are rebuilt" {
  seed_scan 001
  d=.lumber-hack/runs/001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" "$d/development_plan.md"
  printf '{"1":"saved answer"}\n' > "$d/answers.json"
  mkdir -p .lumber-hack/runs/002
  _run_retry_copy_prefix "$d" .lumber-hack/runs/002 assess
  [ "$(grep '^- \*\*Run ID\*\*:' .lumber-hack/runs/002/development_plan.md)" = "- **Run ID**: 002" ]
  [ "$(_assessment_questions_json "$d/development_plan.md")" = "$(_assessment_questions_json .lumber-hack/runs/002/development_plan.md)" ]
  cmp "$d/answers.json" .lumber-hack/runs/002/answers.json
  cmp .lumber-hack/runs/002/development_plan.md .lumber-hack/runs/002/spec/development_plan.md
  cmp .lumber-hack/runs/002/development_plan.md .lumber-hack/runs/002/spec/spec.md
}

@test "retry preserves only validated assessment source material metadata" {
  seed_scan 001
  d=.lumber-hack/runs/001
  jq '.assessment.source_material={status:"complete",count:2,updated_at:"2026-01-01T00:00:00Z"}' "$d/meta.json" > "$d/meta.tmp"
  mv "$d/meta.tmp" "$d/meta.json"
  mkdir -p .lumber-hack/runs/002

  _run_retry_write_meta "$d" .lumber-hack/runs/002 001 002 assess hash not_started
  jq -e '.assessment.source_material == {status:"complete",count:2,updated_at:"2026-01-01T00:00:00Z"}' .lumber-hack/runs/002/meta.json >/dev/null

  jq '.assessment.source_material.count="two"' "$d/meta.json" > "$d/meta.tmp"
  mv "$d/meta.tmp" "$d/meta.json"
  _run_retry_write_meta "$d" .lumber-hack/runs/002 001 002 assess hash not_started
  jq -e '.assessment == null' .lumber-hack/runs/002/meta.json >/dev/null
}

@test "prefix validation requires grouped flags exact source identity and contiguous ticket ids" {
  seed_scan 001
  d=.lumber-hack/runs/001
  seed_complete_assessment "$d"
  printf '[{"discipline":"Architecture","context":"A"}]\n' > "$d/disciplines.json"
  printf '[{"discipline":"Architecture","slice":"First","context":"Valid"}]\n' > "$d/slices.json"
  printf '[{"discipline":"Architecture","slice":"Wrong","flags":[]}]\n' > "$d/slice-flags.json"
  [ "$(_run_retry_slice_prefix_json "$d" | jq 'length')" -eq 0 ]

  printf '[{"discipline":"Architecture","slice":"First","flags":[]}]\n' > "$d/slice-flags.json"
  jq '[.[0] | .id=2]' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-approved.json" > "$d/unapproved_tickets.json"
  printf '[{"id":2,"discipline":"Architecture","slice":"First"}]\n' > "$d/ticket-sources.json"
  printf '[{"discipline":"Architecture","slice":"First","flags":[]}]\n' > "$d/ticket-flags.json"
  _run_retry_ticket_prefix "$d" "$d/kept.json" "$d/kept-sources.json"
  jq -e 'length == 0' "$d/kept.json" >/dev/null

  jq '[.[0] | .id=1]' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-approved.json" > "$d/unapproved_tickets.json"
  printf '[{"id":1,"discipline":"Core","slice":"First"}]\n' > "$d/ticket-sources.json"
  _run_retry_ticket_prefix "$d" "$d/kept.json" "$d/kept-sources.json"
  jq -e 'length == 0' "$d/kept.json" >/dev/null

  cp "$d/unapproved_tickets.json" "$d/tickets.json"
  jq '.[0].id=2' "$d/tickets.json" > "$d/tickets.tmp" && mv "$d/tickets.tmp" "$d/tickets.json"
  ! _run_retry_realign_valid "$d"
}

@test "source tree hashing detects drift" {
  seed_scan 001
  before="$(_run_retry_tree_hash .lumber-hack/runs/001)"
  mkdir .lumber-hack/runs/001/empty-evidence-directory
  after="$(_run_retry_tree_hash .lumber-hack/runs/001)"
  [ "$before" != "$after" ]

  before="$after"
  printf '\nchanged\n' >> .lumber-hack/runs/001/project_context.md
  after="$(_run_retry_tree_hash .lumber-hack/runs/001)"
  [ "$before" != "$after" ]
}

@test "retry tree validation rejects special filesystem nodes" {
  command -v mkfifo >/dev/null 2>&1 || skip "mkfifo is unavailable"
  seed_scan 001
  mkfifo .lumber-hack/runs/001/untrusted-node || skip "named pipes are unavailable"

  run _run_retry_validate_tree_no_links .lumber-hack/runs/001

  [ "$status" -ne 0 ]
  [[ "$output" == *"untrusted-node"* ]]
}

@test "semantic lineage ignores check reports but detects planning artifact mutation" {
  seed_scan 001
  d=.lumber-hack/runs/001
  before="$(_run_retry_lineage_hash "$d")"

  mkdir -p "$d/check_reports/001"
  printf '{"diagnostic":"incidental"}\n' > "$d/check_reports/001/report.json"
  [ "$(_run_retry_lineage_hash "$d")" = "$before" ]

  printf '\nplanning mutation\n' >> "$d/project_context.md"
  [ "$(_run_retry_lineage_hash "$d")" != "$before" ]
}

@test "retry digests do not depend on optional sha utilities" {
  seed_scan 001
  printf '[]\n' > .lumber-hack/runs/001/tickets.json
  mkdir failing-digests
  for command in sha256sum shasum; do
    cat > "failing-digests/$command" <<'EOF'
#!/usr/bin/env bash
exit 99
EOF
    chmod +x "failing-digests/$command"
  done

  run env PATH="$PWD/failing-digests:$PATH" bash -c '
    set -euo pipefail
    source "$1/funcs/helpers.sh"
    test -n "$(_run_retry_tree_hash "$2/.lumber-hack/runs/001")"
    test -n "$(_run_retry_ticket_digest "$2/.lumber-hack/runs/001")"
  ' _ "$LUMBERHACK_DIR" "$PWD"
  [ "$status" -eq 0 ]
}

@test "apply classification is fail-closed and reconciliation is explicit" {
  seed_scan 001
  d=.lumber-hack/runs/001
  printf '[]\n' > "$d/tickets.json"
  digest="$(_run_retry_ticket_digest "$d")"
  jq --arg digest "$digest" '.apply={status:"started",attempt_id:"a1",adapter:"opaque",ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z"}' \
    "$d/meta.json" > "$d/meta.tmp" && mv "$d/meta.tmp" "$d/meta.json"
  [ "$(_run_retry_classify_apply "$d")" = ambiguous ]

  jq -n --arg digest "$digest" '{attempt_id:"a1",adapter:"opaque",ticket_digest:$digest,resolution:"confirmed_no_side_effects"}' > "$d/apply-reconciliation.json"
  [ "$(_run_retry_classify_apply "$d")" = not_started ]
  jq '.resolution="partial"' "$d/apply-reconciliation.json" > "$d/recon.tmp" && mv "$d/recon.tmp" "$d/apply-reconciliation.json"
  [ "$(_run_retry_classify_apply "$d")" = partial ]
  write_confirmed_complete_reconciliation "$d" a1 opaque "$digest"
  [ "$(_run_retry_classify_apply "$d")" = completed ]
}

@test "confirmed-complete reconciliation requires canonical counts result and verifier evidence" {
  seed_scan 001
  d=.lumber-hack/runs/001
  printf '[]\n' > "$d/tickets.json"
  digest="$(_run_retry_ticket_digest "$d")"
  jq --arg digest "$digest" '.status="apply_started" | .apply={status:"started",attempt_id:"a1",adapter:"opaque",ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z"}' \
    "$d/meta.json" > "$d/meta.tmp" && mv "$d/meta.tmp" "$d/meta.json"
  write_confirmed_complete_reconciliation "$d" a1 opaque "$digest"

  cp "$d/apply-reconciliation.json" "$d/reconciliation.valid"
  for mutation in missing_verifier wrong_status wrong_ticket_count wrong_imported_count; do
    case "$mutation" in
      missing_verifier) jq 'del(.verifier)' "$d/reconciliation.valid" ;;
      wrong_status) jq '.adapter_result.status="created"' "$d/reconciliation.valid" ;;
      wrong_ticket_count) jq '.ticket_count += 1' "$d/reconciliation.valid" ;;
      wrong_imported_count) jq '.adapter_result.imported_count += 1' "$d/reconciliation.valid" ;;
    esac > "$d/apply-reconciliation.json"
    [ "$(_run_retry_classify_apply "$d")" = ambiguous ]
  done

  cp "$d/reconciliation.valid" "$d/apply-reconciliation.json"
  [ "$(_run_retry_classify_apply "$d")" = completed ]
}

@test "first incomplete stage follows every validated prefix boundary" {
  seed_scan 001
  d=.lumber-hack/runs/001
  [ "$(_run_retry_first_incomplete_stage "$d")" = assess ]
  seed_complete_assessment "$d"
  [ "$(_run_retry_first_incomplete_stage "$d")" = delegate ]
  printf '[{"discipline":"Architecture","context":"A"}]\n' > "$d/disciplines.json"
  [ "$(_run_retry_first_incomplete_stage "$d")" = slice ]
  printf '[{"discipline":"Architecture","slice":"First","context":"Valid"}]\n' > "$d/slices.json"
  printf '[{"discipline":"Architecture","slice":"First","flags":[]}]\n' > "$d/slice-flags.json"
  [ "$(_run_retry_first_incomplete_stage "$d")" = ticket ]
  jq '[.[0]]' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-approved.json" > "$d/unapproved_tickets.json"
  printf '[{"id":1,"discipline":"Architecture","slice":"First"}]\n' > "$d/ticket-sources.json"
  printf '[{"discipline":"Architecture","slice":"First","flags":[]}]\n' > "$d/ticket-flags.json"
  [ "$(_run_retry_first_incomplete_stage "$d")" = realign ]
  cp "$d/unapproved_tickets.json" "$d/tickets.json"
  [ "$(_run_retry_first_incomplete_stage "$d")" = apply ]
  seed_completed_receipt_apply "$d"
  [ "$(_run_retry_first_incomplete_stage "$d")" = pipeline_complete ]
}

@test "completed source creates a monotonic no-op pipeline_complete run" {
  seed_scan 001
  d=.lumber-hack/runs/001
  seed_complete_assessment "$d"
  printf '[{"discipline":"Architecture","context":"A"}]\n' > "$d/disciplines.json"
  printf '[{"discipline":"Architecture","slice":"First","context":"Valid"}]\n' > "$d/slices.json"
  printf '[{"discipline":"Architecture","slice":"First","flags":[]}]\n' > "$d/slice-flags.json"
  jq '[.[0]]' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-approved.json" > "$d/unapproved_tickets.json"
  printf '[{"id":1,"discipline":"Architecture","slice":"First"}]\n' > "$d/ticket-sources.json"
  printf '[{"discipline":"Architecture","slice":"First","flags":[]}]\n' > "$d/ticket-flags.json"
  cp "$d/unapproved_tickets.json" "$d/tickets.json"
  seed_completed_receipt_apply "$d"

  run bash "$LUMBERHACK_DIR/retry.sh" 001 --json
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.run_id')" = 002 ]
  [ "$(printf '%s\n' "$output" | jq -r '.status')" = pipeline_complete ]
  [ "$(printf '%s\n' "$output" | jq -r '.executed_steps | length')" -eq 0 ]
  jq -e '.status == "pipeline_complete" and .apply.status == "completed"' .lumber-hack/runs/002/meta.json >/dev/null
  jq -e '.apply.inherited_from_run == "001" and (.apply.inherited_at | type == "string" and length > 0)' .lumber-hack/runs/002/meta.json >/dev/null
  jq -e '.inherited_from_run == "001" and .origin_run_id == "001" and .origin_attempt_id == "a1" and .origin_evidence_type == "receipt" and .inheritance_chain == ["001"] and (.inherited_at | type == "string" and length > 0)' .lumber-hack/runs/002/apply-receipt.json >/dev/null
  destination_real="$(cd -P -- .lumber-hack/runs/002 && pwd -P)"
  jq -e --arg run_dir "$destination_real" --arg output "$destination_real/apply-attempts/a1/adapter-output.json" \
    '.run_id == "002" and .run_dir == $run_dir and .output_path == $output' .lumber-hack/runs/002/adapter-request.json >/dev/null
  [ "$(_run_retry_classify_apply .lumber-hack/runs/002)" = completed ]
  [ "$(_run_retry_first_incomplete_stage .lumber-hack/runs/002)" = pipeline_complete ]
  [ ! -f adapter-apply.log ]

  run bash "$LUMBERHACK_DIR/retry.sh" 002 --json
  [ "$status" -eq 0 ]
  jq -e '.inherited_from_run == "002" and .origin_run_id == "001" and .origin_attempt_id == "a1" and .origin_evidence_type == "receipt" and .inheritance_chain == ["001","002"]' .lumber-hack/runs/003/apply-receipt.json >/dev/null
  [ "$(_run_retry_classify_apply .lumber-hack/runs/003)" = completed ]
  [ "$(_run_retry_first_incomplete_stage .lumber-hack/runs/003)" = pipeline_complete ]
  jq '.apply.inheritance_chain = ["tampered"]' .lumber-hack/runs/003/meta.json > .lumber-hack/runs/003/meta.tmp
  mv .lumber-hack/runs/003/meta.tmp .lumber-hack/runs/003/meta.json
  [ "$(_run_retry_classify_apply .lumber-hack/runs/003)" = ambiguous ]
}

@test "completed reconciliation is inherited without fabricating an apply receipt" {
  seed_scan 001
  d=.lumber-hack/runs/001
  seed_complete_assessment "$d"
  printf '[{"discipline":"Architecture","context":"A"}]\n' > "$d/disciplines.json"
  printf '[{"discipline":"Architecture","slice":"First","context":"Valid"}]\n' > "$d/slices.json"
  printf '[{"discipline":"Architecture","slice":"First","flags":[]}]\n' > "$d/slice-flags.json"
  jq '[.[0]]' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-approved.json" > "$d/unapproved_tickets.json"
  printf '[{"id":1,"discipline":"Architecture","slice":"First"}]\n' > "$d/ticket-sources.json"
  printf '[{"discipline":"Architecture","slice":"First","flags":[]}]\n' > "$d/ticket-flags.json"
  cp "$d/unapproved_tickets.json" "$d/tickets.json"
  digest="$(_run_retry_ticket_digest "$d")"
  jq --arg digest "$digest" '.status="apply_started" | .apply={status:"started",attempt_id:"a1",adapter:"opaque",ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z"}' \
    "$d/meta.json" > "$d/meta.tmp" && mv "$d/meta.tmp" "$d/meta.json"
  write_confirmed_complete_reconciliation "$d" a1 opaque "$digest"

  run bash "$LUMBERHACK_DIR/retry.sh" 001 --json
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.status')" = pipeline_complete ]
  [ ! -f .lumber-hack/runs/002/apply-receipt.json ]
  jq -e '.status == "pipeline_complete" and .apply.status == "completed" and .apply.reconciled == true and .apply.inherited_from_run == "001"
    and .apply.ticket_count == 1 and .apply.adapter_result.status == "imported"
    and .apply.verifier.method == "test_adapter_query"' .lumber-hack/runs/002/meta.json >/dev/null
  jq -e '.resolution == "confirmed_complete" and .inherited_from_run == "001"' .lumber-hack/runs/002/apply-reconciliation.json >/dev/null
  [ "$(_run_retry_classify_apply .lumber-hack/runs/002)" = completed ]

  run bash "$LUMBERHACK_DIR/retry.sh" 002 --json
  [ "$status" -eq 0 ]
  [ ! -f .lumber-hack/runs/003/apply-receipt.json ]
  jq -e '.inherited_from_run == "002" and .origin_run_id == "001" and .origin_attempt_id == "a1" and .origin_evidence_type == "reconciliation" and .inheritance_chain == ["001","002"]' .lumber-hack/runs/003/apply-reconciliation.json >/dev/null
  [ "$(_run_retry_classify_apply .lumber-hack/runs/003)" = completed ]
  jq '.inherited_from_run = "tampered"' .lumber-hack/runs/003/apply-reconciliation.json > .lumber-hack/runs/003/reconciliation.tmp
  mv .lumber-hack/runs/003/reconciliation.tmp .lumber-hack/runs/003/apply-reconciliation.json
  [ "$(_run_retry_classify_apply .lumber-hack/runs/003)" = ambiguous ]
}
