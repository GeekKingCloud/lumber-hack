#!/usr/bin/env bats
# tests/unit/apply.bats - durable apply attempt and reconciliation tests

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-approved.json" .lumber-hack/runs/001/tickets.json
  _set_config_var "$CONFIG_FILE" "ADAPTER" "test_ticket_manager"
}

teardown() { teardown_project; }

@test "apply writes a strict completed receipt matching the imported queue" {
  run bash "$LUMBERHACK_DIR/apply.sh" --run 001 --json
  [ "$status" -eq 0 ]
  digest="$(_run_retry_ticket_digest .lumber-hack/runs/001)"
  jq -e --arg digest "$digest" '
    .status == "completed" and .ticket_digest == $digest
    and (.attempt_id | length > 0) and (.adapter | length > 0)
    and (.started_at | length > 0) and (.completed_at | length > 0)
  ' .lumber-hack/runs/001/apply-receipt.json >/dev/null
  jq -e --arg digest "$digest" '.apply.status == "completed" and .apply.ticket_digest == $digest' .lumber-hack/runs/001/meta.json >/dev/null
}

@test "apply persists started metadata before adapter invocation and leaves failure ambiguous" {
  adapter="$LUMBERHACK_DIR/adapters/ticket_managers/test_ticket_manager/adapter.sh"
  cat > "$adapter" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "--capabilities" ]]; then
  jq -n '{ok:true,status:"operational",operations:["import_tickets"]}'
  exit 0
fi
run_dir="$(jq -r '.run_dir' "$1")"
jq -e '.apply.status == "started" and (.apply.attempt_id | length > 0) and (.apply.ticket_digest | length > 0)' "$run_dir/meta.json" >/dev/null
exit 23
EOF
  chmod +x "$adapter"

  run bash "$LUMBERHACK_DIR/apply.sh" --run 001
  [ "$status" -ne 0 ]
  jq -e '.status == "apply_started" and .apply.status == "started"' .lumber-hack/runs/001/meta.json >/dev/null
  [ "$(_run_retry_classify_apply .lumber-hack/runs/001)" = ambiguous ]
  [ ! -f .lumber-hack/runs/001/apply-receipt.json ]
}

@test "confirmed_no_side_effects reconciliation permits a new apply attempt" {
  digest="$(_run_retry_ticket_digest .lumber-hack/runs/001)"
  jq --arg digest "$digest" '.status="apply_started" | .apply={status:"started",attempt_id:"old",adapter:"test_ticket_manager",ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z"}' \
    .lumber-hack/runs/001/meta.json > .lumber-hack/runs/001/meta.tmp
  mv .lumber-hack/runs/001/meta.tmp .lumber-hack/runs/001/meta.json
  jq -n --arg digest "$digest" '{attempt_id:"old",adapter:"test_ticket_manager",ticket_digest:$digest,resolution:"confirmed_no_side_effects"}' \
    > .lumber-hack/runs/001/apply-reconciliation.json

  run bash "$LUMBERHACK_DIR/apply.sh" --run 001 --json
  [ "$status" -eq 0 ]
  jq -e '.status == "completed" and .attempt_id != "old"' .lumber-hack/runs/001/apply-receipt.json >/dev/null
}

@test "reconciled apply cannot reuse stale adapter output when the adapter emits no fresh result" {
  run_dir=.lumber-hack/runs/001
  digest="$(_run_retry_ticket_digest "$run_dir")"
  jq --arg digest "$digest" '.status="apply_started" | .apply={status:"started",attempt_id:"old",adapter:"test_ticket_manager",ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z"}' \
    "$run_dir/meta.json" > "$run_dir/meta.tmp"
  mv "$run_dir/meta.tmp" "$run_dir/meta.json"
  jq -n --arg digest "$digest" '{attempt_id:"old",adapter:"test_ticket_manager",ticket_digest:$digest,resolution:"confirmed_no_side_effects"}' \
    > "$run_dir/apply-reconciliation.json"
  jq -n '{ok:true,status:"imported",imported_count:999,stale:true}' > "$run_dir/adapter-output.json"

  adapter="$LUMBERHACK_DIR/adapters/ticket_managers/test_ticket_manager/adapter.sh"
  cat > "$adapter" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "--capabilities" ]]; then
  jq -n '{ok:true,status:"operational",operations:["import_tickets"]}'
  exit 0
fi
exit 0
EOF
  chmod +x "$adapter"

  run bash "$LUMBERHACK_DIR/apply.sh" --run 001 --json
  [ "$status" -ne 0 ]
  [[ "$output" == *"adapter returned invalid JSON"* ]]
  jq -e '.stale == true and .imported_count == 999' "$run_dir/adapter-output.json" >/dev/null
  jq -e '.apply.status == "started" and .apply.attempt_id != "old"' "$run_dir/meta.json" >/dev/null
  [ ! -f "$run_dir/apply-receipt.json" ]
}

@test "reconciliation is bound to the original adapter and ticket digest" {
  digest="$(_run_retry_ticket_digest .lumber-hack/runs/001)"
  jq -n --arg digest "$digest" '{status:"started",attempt_id:"old",adapter:"test_ticket_manager",ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z"}' \
    > .lumber-hack/runs/001/apply-attempt.json
  jq --arg digest "$digest" '.status="apply_started" | .apply={status:"started",attempt_id:"old",adapter:"test_ticket_manager",ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z"}' \
    .lumber-hack/runs/001/meta.json > .lumber-hack/runs/001/meta.tmp
  mv .lumber-hack/runs/001/meta.tmp .lumber-hack/runs/001/meta.json
  jq -n --arg digest "$digest" '{attempt_id:"old",adapter:"wrong",ticket_digest:$digest,resolution:"confirmed_no_side_effects"}' \
    > .lumber-hack/runs/001/apply-reconciliation.json

  run bash "$LUMBERHACK_DIR/apply.sh" --run 001
  [ "$status" -ne 0 ]
  [[ "$output" == *"ambiguous or partial apply attempt"* ]]
  [ ! -f adapter-apply.log ]
}

@test "queue drift fails closed for confirmed_complete but is safe for explicit alternatives" {
  original_digest="$(_run_retry_ticket_digest .lumber-hack/runs/001)"
  jq -n --arg digest "$original_digest" '{status:"started",attempt_id:"old",adapter:"test_ticket_manager",ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z"}' \
    > .lumber-hack/runs/001/apply-attempt.json
  jq --arg digest "$original_digest" '.status="apply_started" | .apply={status:"started",attempt_id:"old",adapter:"test_ticket_manager",ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z"}' \
    .lumber-hack/runs/001/meta.json > .lumber-hack/runs/001/meta.tmp
  mv .lumber-hack/runs/001/meta.tmp .lumber-hack/runs/001/meta.json
  jq '.[0].title = "Queue drift"' .lumber-hack/runs/001/tickets.json > .lumber-hack/runs/001/tickets.tmp
  mv .lumber-hack/runs/001/tickets.tmp .lumber-hack/runs/001/tickets.json
  jq -n --arg digest "$original_digest" '{attempt_id:"old",adapter:"test_ticket_manager",ticket_digest:$digest,resolution:"confirmed_complete"}' \
    > .lumber-hack/runs/001/apply-reconciliation.json
  [ "$(_run_retry_classify_apply .lumber-hack/runs/001)" = ambiguous ]

  jq '.resolution="partial"' .lumber-hack/runs/001/apply-reconciliation.json > .lumber-hack/runs/001/recon.tmp
  mv .lumber-hack/runs/001/recon.tmp .lumber-hack/runs/001/apply-reconciliation.json
  [ "$(_run_retry_classify_apply .lumber-hack/runs/001)" = partial ]

  jq '.resolution="confirmed_no_side_effects"' .lumber-hack/runs/001/apply-reconciliation.json > .lumber-hack/runs/001/recon.tmp
  mv .lumber-hack/runs/001/recon.tmp .lumber-hack/runs/001/apply-reconciliation.json
  [ "$(_run_retry_classify_apply .lumber-hack/runs/001)" = not_started ]
}

@test "apply records large adapter reports without argv expansion" {
  run env APPLY_REPORT_BYTES=3000000 bash "$LUMBERHACK_DIR/apply.sh" --run 001 --json
  [ "$status" -eq 0 ]
  jq -e '.status == "adapter_apply_complete"' .lumber-hack/runs/001/meta.json >/dev/null
  [ "$(jq -r '.apply.adapter_result.items[0].notes | length' .lumber-hack/runs/001/meta.json)" -ge 3000000 ]
}

@test "apply writes a canonical adapter request" {
  run bash "$LUMBERHACK_DIR/apply.sh" --run 001 --json
  [ "$status" -eq 0 ]
  run_dir=.lumber-hack/runs/001
  attempt_request="$(_jq_text '.request_file' "$run_dir/apply-attempt.json")"
  attempt_result="$(_jq_text '.result_file' "$run_dir/apply-attempt.json")"
  [ "$attempt_request" != "$run_dir/adapter-request.json" ]
  [ "$attempt_result" != "$run_dir/adapter-output.json" ]
  jq -e --arg result "$attempt_result" --arg digest "$(_run_retry_ticket_digest "$run_dir")" '
    .operation == "import_tickets" and .output_path == $result
    and (.attempt_id | type == "string" and length > 0)
    and .adapter == "test_ticket_manager" and .ticket_digest == $digest
  ' "$attempt_request" >/dev/null
  jq -e '.tickets == input' "$attempt_request" "$run_dir/tickets.json" >/dev/null
  jq -e '.ok == true and .status == "imported"' "$attempt_result" >/dev/null
  cmp "$attempt_request" "$run_dir/adapter-request.json"
  cmp "$attempt_result" "$run_dir/adapter-output.json"
}

@test "apply preflight failures occur before adapter request creation" {
  rm .lumber-hack/runs/001/tickets.json
  run bash "$LUMBERHACK_DIR/apply.sh" --run 001
  [ "$status" -ne 0 ]
  [[ "$output" == *"Missing tickets.json"* ]]
  [ ! -f .lumber-hack/runs/001/adapter-request.json ]

  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-approved.json" .lumber-hack/runs/001/tickets.json
  _set_config_var "$CONFIG_FILE" "ADAPTER" ""
  run bash "$LUMBERHACK_DIR/apply.sh" --run 001
  [ "$status" -ne 0 ]
  [[ "$output" == *"No adapter configured"* ]]
  [ ! -f .lumber-hack/runs/001/adapter-request.json ]
}

@test "apply rejects adapter override flag" {
  run bash "$LUMBERHACK_DIR/apply.sh" --run 001 --adapter test_ticket_manager
  [ "$status" -ne 0 ]
  [[ "$output" == *"unknown option for apply: --adapter"* ]]
}

@test "apply rejects scaffold adapters before writing a request" {
  mkdir -p "$LUMBERHACK_DIR/adapters/ticket_managers/scaffold"
  printf '# Scaffold\n' > "$LUMBERHACK_DIR/adapters/ticket_managers/scaffold/AGENTS.md"
  cat > "$LUMBERHACK_DIR/adapters/ticket_managers/scaffold/adapter.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "--capabilities" ]]; then
  jq -n '{ok:false,status:"scaffold",operations:[],error:"scaffold adapter is not ready"}'
  exit 1
fi
exit 99
EOF
  chmod +x "$LUMBERHACK_DIR/adapters/ticket_managers/scaffold/adapter.sh"
  _set_config_var "$CONFIG_FILE" "ADAPTER" "scaffold"

  run bash "$LUMBERHACK_DIR/apply.sh" --run 001
  [ "$status" -ne 0 ]
  [[ "$output" == *"Adapter 'scaffold' is not operational"* ]]
  [ ! -f .lumber-hack/runs/001/adapter-request.json ]
}
