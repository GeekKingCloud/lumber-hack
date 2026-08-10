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
    and (.ticket_count | type == "number" and floor == .)
    and .adapter_result.status == "imported"
    and .adapter_result.imported_count == .ticket_count
  ' .lumber-hack/runs/001/apply-receipt.json >/dev/null
  jq -e --arg digest "$digest" '.apply.status == "completed" and .apply.ticket_digest == $digest' .lumber-hack/runs/001/meta.json >/dev/null
  [ "$(_run_retry_classify_apply .lumber-hack/runs/001)" = completed ]
}

@test "apply fails closed on partial or mismatched adapter success" {
  adapter="$LUMBERHACK_DIR/adapters/ticket_managers/test_ticket_manager/adapter.sh"
  cat > "$adapter" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "--capabilities" ]]; then
  jq -n '{ok:true,status:"operational",operations:["import_tickets"]}'
  exit 0
fi
request_file="$1"
output_path="$(jq -r '.output_path' "$request_file")"
count="$(jq '.tickets | length' "$request_file")"
case "${CONTRACT_RESULT:?}" in
  wrong-status) payload="$(jq -n --argjson count "$count" '{ok:true,status:"created",imported_count:$count}')" ;;
  partial) payload="$(jq -n --argjson count "$((count - 1))" '{ok:true,status:"imported",imported_count:$count}')" ;;
  extra) payload="$(jq -n --argjson count "$((count + 1))" '{ok:true,status:"imported",imported_count:$count}')" ;;
  fractional) payload='{"ok":true,"status":"imported","imported_count":0.5}' ;;
  string-count) payload="$(jq -n --arg count "$count" '{ok:true,status:"imported",imported_count:$count}')" ;;
esac
printf '%s\n' "$payload" > "$output_path"
printf '%s\n' "$payload"
EOF
  chmod +x "$adapter"

  for contract_result in wrong-status partial extra fractional string-count; do
    rm -rf .lumber-hack/runs/001
    create_run_fixture 001
    cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumber-hack/runs/001/
    cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-approved.json" .lumber-hack/runs/001/tickets.json

    run env CONTRACT_RESULT="$contract_result" bash "$LUMBERHACK_DIR/apply.sh" --run 001 --json
    [ "$status" -ne 0 ]
    [[ "$output" == *"integer imported_count equal to ticket count"* ]]
    [ ! -f .lumber-hack/runs/001/apply-receipt.json ]
    [ "$(_run_retry_classify_apply .lumber-hack/runs/001)" = ambiguous ]
  done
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
  [ ! -f .lumber-hack/runs/001/apply-reconciliation.json ]
  jq -e '.resolution == "confirmed_no_side_effects" and .attempt_id == "old"' \
    .lumber-hack/runs/001/apply-history/old/apply-reconciliation.json >/dev/null
  [ "$(_run_retry_classify_apply .lumber-hack/runs/001)" = completed ]
}

@test "confirmed_no_side_effects replacement recovers when the new boundary write fails" {
  run_dir="$PWD/.lumber-hack/runs/001"
  digest="$(_run_retry_ticket_digest "$run_dir")"
  jq -n --arg digest "$digest" '{status:"started",attempt_id:"old",adapter:"test_ticket_manager",ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z"}' \
    > "$run_dir/apply-attempt.json"
  jq --arg digest "$digest" '.status="apply_started" | .apply={status:"started",attempt_id:"old",adapter:"test_ticket_manager",ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z"}' \
    "$run_dir/meta.json" > "$run_dir/meta.tmp"
  mv "$run_dir/meta.tmp" "$run_dir/meta.json"
  jq -n --arg digest "$digest" '{attempt_id:"old",adapter:"test_ticket_manager",ticket_digest:$digest,resolution:"confirmed_no_side_effects"}' \
    > "$run_dir/apply-reconciliation.json"

  mkdir fail-bin
  real_mv="$(command -v mv)"
  cat > fail-bin/mv <<EOF
#!/usr/bin/env bash
set -euo pipefail
if [[ "\${!#}" == "$run_dir/apply-attempt.json" ]]; then
  exit 73
fi
exec "$real_mv" "\$@"
EOF
  chmod +x fail-bin/mv

  run env PATH="$PWD/fail-bin:$PATH" bash "$LUMBERHACK_DIR/apply.sh" --run 001 --json
  [ "$status" -eq 73 ]
  [ ! -f adapter-apply.log ]
  [ ! -f "$run_dir/apply-attempt.json" ]
  jq -e '.status == "archived_before_replacement" and .attempt_id == "old"' \
    "$run_dir/apply-history/old/replacement.json" >/dev/null
  jq -e '.resolution == "confirmed_no_side_effects"' \
    "$run_dir/apply-history/old/apply-reconciliation.json" >/dev/null

  run bash "$LUMBERHACK_DIR/apply.sh" --run 001 --json
  [ "$status" -eq 0 ]
  jq -e '.status == "completed" and .attempt_id != "old"' "$run_dir/apply-receipt.json" >/dev/null
  [ -z "$(find "$run_dir" -maxdepth 1 -name '.apply-attempt.*.tmp' -print -quit)" ]
  [ "$(_run_retry_classify_apply "$run_dir")" = completed ]
}

@test "orphan canonical adapter output blocks reconciled apply replay" {
  run_dir=.lumber-hack/runs/001
  digest="$(_run_retry_ticket_digest "$run_dir")"
  jq --arg digest "$digest" '.status="apply_started" | .apply={status:"started",attempt_id:"old",adapter:"test_ticket_manager",ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z"}' \
    "$run_dir/meta.json" > "$run_dir/meta.tmp"
  mv "$run_dir/meta.tmp" "$run_dir/meta.json"
  jq -n --arg digest "$digest" '{attempt_id:"old",adapter:"test_ticket_manager",ticket_digest:$digest,resolution:"confirmed_no_side_effects"}' \
    > "$run_dir/apply-reconciliation.json"
  jq -n '{ok:true,status:"imported",imported_count:999,stale:true}' > "$run_dir/adapter-output.json"

  run bash "$LUMBERHACK_DIR/apply.sh" --run 001 --json
  [ "$status" -ne 0 ]
  [[ "$output" == *"ambiguous or partial apply attempt"* ]]
  jq -e '.stale == true and .imported_count == 999' "$run_dir/adapter-output.json" >/dev/null
  jq -e '.apply.status == "started" and .apply.attempt_id == "old"' "$run_dir/meta.json" >/dev/null
  [ ! -f "$run_dir/apply-receipt.json" ]
  [ ! -f adapter-apply.log ]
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
  write_confirmed_complete_reconciliation \
    .lumber-hack/runs/001 old test_ticket_manager "$original_digest"
  [ "$(_run_retry_classify_apply .lumber-hack/runs/001)" = ambiguous ]

  jq '.resolution="partial"' .lumber-hack/runs/001/apply-reconciliation.json > .lumber-hack/runs/001/recon.tmp
  mv .lumber-hack/runs/001/recon.tmp .lumber-hack/runs/001/apply-reconciliation.json
  [ "$(_run_retry_classify_apply .lumber-hack/runs/001)" = partial ]

  jq '.resolution="confirmed_no_side_effects"' .lumber-hack/runs/001/apply-reconciliation.json > .lumber-hack/runs/001/recon.tmp
  mv .lumber-hack/runs/001/recon.tmp .lumber-hack/runs/001/apply-reconciliation.json
  [ "$(_run_retry_classify_apply .lumber-hack/runs/001)" = not_started ]
}

@test "full completed attempt evidence becomes ambiguous after queue drift" {
  run bash "$LUMBERHACK_DIR/apply.sh" --run 001 --json
  [ "$status" -eq 0 ]

  jq '.[0].title = "Queue changed after the original import"' .lumber-hack/runs/001/tickets.json > .lumber-hack/runs/001/tickets.tmp
  mv .lumber-hack/runs/001/tickets.tmp .lumber-hack/runs/001/tickets.json

  [ "$(_run_retry_classify_apply .lumber-hack/runs/001)" = ambiguous ]
}

@test "completed receipt requires exact imported status and matching request output receipt counts" {
  local kind run_dir attempt_result attempt_request
  run_dir=.lumber-hack/runs/001
  run bash "$LUMBERHACK_DIR/apply.sh" --run 001 --json
  [ "$status" -eq 0 ]
  attempt_result="$(_jq_text '.result_file' "$run_dir/apply-attempt.json")"
  attempt_request="$(_jq_text '.request_file' "$run_dir/apply-attempt.json")"
  cp "$attempt_result" "$run_dir/result.baseline"
  cp "$attempt_request" "$run_dir/request.baseline"
  cp "$run_dir/apply-receipt.json" "$run_dir/receipt.baseline"
  cp "$run_dir/meta.json" "$run_dir/meta.baseline"

  for kind in output-status output-count receipt-count meta-count request-count; do
    cp "$run_dir/result.baseline" "$attempt_result"
    cp "$run_dir/result.baseline" "$run_dir/adapter-output.json"
    cp "$run_dir/request.baseline" "$attempt_request"
    cp "$run_dir/request.baseline" "$run_dir/adapter-request.json"
    cp "$run_dir/receipt.baseline" "$run_dir/apply-receipt.json"
    cp "$run_dir/meta.baseline" "$run_dir/meta.json"
    case "$kind" in
      output-status)
        jq '.status = "contradictory-output"' "$run_dir/result.baseline" > "$attempt_result"
        cp "$attempt_result" "$run_dir/adapter-output.json"
        ;;
      output-count)
        jq '.imported_count += 1' "$run_dir/result.baseline" > "$attempt_result"
        cp "$attempt_result" "$run_dir/adapter-output.json"
        ;;
      receipt-count)
        jq '.ticket_count += 1' "$run_dir/receipt.baseline" > "$run_dir/apply-receipt.json"
        ;;
      meta-count)
        jq '.apply.ticket_count += 1' "$run_dir/meta.baseline" > "$run_dir/meta.json"
        ;;
      request-count)
        jq '.tickets = []' "$run_dir/request.baseline" > "$attempt_request"
        cp "$attempt_request" "$run_dir/adapter-request.json"
        ;;
    esac

    [ "$(_run_retry_classify_apply "$run_dir")" = ambiguous ]
  done
}

@test "attempt ids reject unsafe path components" {
  local attempt
  local -a unsafe_attempts=("." ".." "../escape" "nested/path" 'nested\path' $'control\nid')

  for attempt in "${unsafe_attempts[@]}"; do
    run bash -c 'source "$1/funcs/helpers.sh"; _run_retry_attempt_id_is_safe "$2"' _ "$LUMBERHACK_DIR" "$attempt"
    [ "$status" -ne 0 ]
  done

  digest="$(_run_retry_ticket_digest .lumber-hack/runs/001)"
  jq --arg digest "$digest" '.status="apply_started" | .apply={status:"started",attempt_id:"../escape",adapter:"test_ticket_manager",ticket_digest:$digest}' \
    .lumber-hack/runs/001/meta.json > .lumber-hack/runs/001/meta.tmp
  mv .lumber-hack/runs/001/meta.tmp .lumber-hack/runs/001/meta.json
  [ "$(_run_retry_classify_apply .lumber-hack/runs/001)" = ambiguous ]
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
  ticket_snapshot="$(dirname "$attempt_request")/tickets.json"
  [ "$(_run_retry_digest_file "$ticket_snapshot")" = "$(_jq_text '.ticket_digest' "$attempt_request")" ]
  jq -e '.tickets == input' "$attempt_request" "$ticket_snapshot" >/dev/null
  jq -e '.ok == true and .status == "imported"' "$attempt_result" >/dev/null
  cmp "$attempt_request" "$run_dir/adapter-request.json"
  cmp "$attempt_result" "$run_dir/adapter-output.json"
}

@test "apply rejects adapter replacement of attempt paths before reading output" {
  mkdir symlink-target symlink-probe
  ln -s "$PWD/symlink-target" symlink-probe/link 2>/dev/null || skip "symbolic links are unavailable"
  [[ -L symlink-probe/link ]] || skip "symbolic links are not represented as links by this shell"
  rm symlink-probe/link

  adapter="$LUMBERHACK_DIR/adapters/ticket_managers/test_ticket_manager/adapter.sh"
  cat > "$adapter" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "--capabilities" ]]; then
  jq -n '{ok:true,status:"operational",operations:["import_tickets"]}'
  exit 0
fi
request_file="$1"
output_path="$(jq -r '.output_path' "$request_file")"
attempt_dir="$(dirname "$output_path")"
outside="$PWD/replaced-attempt"
rm -rf "$attempt_dir"
mkdir "$outside"
printf '{"ok":true,"status":"imported","imported_count":1}\n' > "$outside/adapter-output.json"
ln -s "$outside" "$attempt_dir"
EOF
  chmod +x "$adapter"

  run bash "$LUMBERHACK_DIR/apply.sh" --run 001 --json

  [ "$status" -ne 0 ]
  [[ "$output" == *"contains a symbolic link"* ]]
  [ ! -f .lumber-hack/runs/001/apply-receipt.json ]
  [ ! -f .lumber-hack/runs/001/adapter-output.json ]
}

@test "apply rejects a symlinked attempt root before writing outside the run" {
  mkdir outside-attempts
  ln -s "$PWD/outside-attempts" .lumber-hack/runs/001/apply-attempts 2>/dev/null || skip "symbolic links are unavailable"
  [[ -L .lumber-hack/runs/001/apply-attempts ]] || skip "symbolic links are not represented as links by this shell"

  run bash "$LUMBERHACK_DIR/apply.sh" --run 001 --json

  [ "$status" -ne 0 ]
  [[ "$output" == *"contains a symbolic link"* ]]
  [ -z "$(find outside-attempts -mindepth 1 -print -quit)" ]
  [ ! -f .lumber-hack/runs/001/adapter-request.json ]
}

@test "apply rejects adapter mutation or manufacture of core-owned evidence" {
  adapter="$LUMBERHACK_DIR/adapters/ticket_managers/test_ticket_manager/adapter.sh"
  cat > "$adapter" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "--capabilities" ]]; then
  jq -n '{ok:true,status:"operational",operations:["import_tickets"]}'
  exit 0
fi
request_file="$1"
run_dir="$(jq -r '.run_dir' "$request_file")"
output_path="$(jq -r '.output_path' "$request_file")"
case "${MUTATE_CORE_EVIDENCE:?}" in
  meta)
    jq '.adapter_tampered = true' "$run_dir/meta.json" > "$run_dir/meta.tmp"
    mv "$run_dir/meta.tmp" "$run_dir/meta.json"
    ;;
  apply-attempt)
    jq '.adapter_tampered = true' "$run_dir/apply-attempt.json" > "$run_dir/apply-attempt.tmp"
    mv "$run_dir/apply-attempt.tmp" "$run_dir/apply-attempt.json"
    ;;
  receipt)
    printf '{"status":"completed","adapter_tampered":true}\n' > "$run_dir/apply-receipt.json"
    ;;
  reconciliation)
    printf '{"resolution":"confirmed_complete","adapter_tampered":true}\n' > "$run_dir/apply-reconciliation.json"
    ;;
  logs)
    mkdir -p "$run_dir/logs"
    printf 'adapter-forged\n' > "$run_dir/logs/adapter-forged.log"
    ;;
esac
printf '{"ok":true,"status":"imported","imported_count":1}\n' > "$output_path"
EOF
  chmod +x "$adapter"

  for evidence in meta apply-attempt receipt reconciliation logs; do
    rm -rf .lumber-hack/runs/001
    create_run_fixture 001
    cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumber-hack/runs/001/
    cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-approved.json" .lumber-hack/runs/001/tickets.json

    run env MUTATE_CORE_EVIDENCE="$evidence" bash "$LUMBERHACK_DIR/apply.sh" --run 001 --json
    [ "$status" -ne 0 ]
    [[ "$output" == *"Adapter changed core-owned apply evidence"* ]]
  done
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
