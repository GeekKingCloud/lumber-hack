#!/usr/bin/env bats
# tests/unit/check.bats — tests for check.sh

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  unset CHECK_REPORT_AGENT_FAIL
}

teardown() {
  teardown_project
}

assert_non_mutating_fix_schema() {
  jq -e '
    .fix.attempted == false
    and .fix.method == null
    and .fix.changed_paths == []
  ' <<< "$output" >/dev/null
}

write_check_probe_agent() {
  local adapter_dir="$LUMBERHACK_DIR/adapters/coding_agents/check_probe"
  mkdir -p "$adapter_dir"
  cat > "$adapter_dir/adapter.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
  --check) exit 0 ;;
  --name) printf 'check_probe\n'; exit 0 ;;
esac

prompt_file="$3"
output_file="$4"
if [[ -n "${CHECK_CAPTURE_FILE:-}" ]]; then
  cp "$prompt_file" "$CHECK_CAPTURE_FILE"
fi
if [[ -n "${CHECK_CONTENTION_LOCK_FILE:-}" ]]; then
  sleep 30 >/dev/null 2>&1 &
  holder_pid=$!
  printf '%s\n' "$holder_pid" > "$CHECK_CONTENTION_PID_FILE"
  mkdir -p "$(dirname "$CHECK_CONTENTION_LOCK_FILE")"
  printf 'pid=%s command=probe started=2024-01-01T00:00:00Z cwd=%s\n' \
    "$holder_pid" "$CHECK_CONTENTION_CWD" > "$CHECK_CONTENTION_LOCK_FILE"
fi
printf '# Probe narration\n' > "$output_file"
EOF
  chmod +x "$adapter_dir/adapter.sh"
  _set_config_var "$CONFIG_FILE" CODING_AGENT check_probe
}

write_checked_run() {
  create_run_fixture 001
  create_run_fixture 002
  mkdir -p .lumber-hack/runs/002/logs

  cat > .lumber-hack/runs/002/meta.json <<'JSON'
{
  "run_id": "002",
  "timestamp": "2024-01-01T00:00:00Z",
  "status": "realign_failed",
  "realign": {
    "status": "failed",
    "reason": "invalid_ticket_contract",
    "error": "Realign produced an invalid tickets.json.",
    "blocked_ticket_ids": [2]
  }
}

JSON

  cat > .lumber-hack/runs/002/project_context.md <<'EOF'
# Project Context
EOF
  cat > .lumber-hack/runs/002/development_plan.md <<'EOF'
# Development Plan
EOF
  cat > .lumber-hack/runs/002/disciplines.json <<'JSON'
[
  {"discipline": "Architecture", "context": "Bootstrap the project."}
]
JSON
  cat > .lumber-hack/runs/002/slices.json <<'JSON'
[
  {"discipline": "Architecture", "slice": "Bootstrap App", "context": "Create the app shell."}
]
JSON
  cat > .lumber-hack/runs/002/unapproved_tickets.json <<'JSON'
[
  {
    "id": 1,
    "title": "Bootstrap App",
    "description": "## Project Context\nBuild a shell.\n\n## Ticket Context\nCreate the initial shell.\n\n## Acceptance Criteria\n- Shell exists.\n\n## Local Verification\n- Run local checks.",
    "disciplines": ["Architecture"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": []
  }
]
JSON
  cat > .lumber-hack/runs/002/tickets.json <<'JSON'
[
  {
    "id": 1,
    "title": "Bootstrap App",
    "description": "## Project Context\nBuild a shell.\n\n## Ticket Context\nCreate the initial shell.\n\n## Acceptance Criteria\n- Shell exists.\n\n## Local Verification\n- Run local checks.",
    "disciplines": ["Architecture"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": []
  },
  {
    "id": 2,
    "title": "Broken Followup",
    "description": "Too thin.",
    "disciplines": ["Architecture"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": [99]
  }
]
JSON
  cat > .lumber-hack/runs/002/realign-flags.json <<'JSON'
[
  {
    "kind": "ticket_warning",
    "summary": "Ticket needs a narrower proof target",
    "details": "Split the ticket or add clearer verification.",
    "ticket_ids": [2]
  }
]
JSON
}

write_valid_realign_run() {
  local run_dir=.lumber-hack/runs/003 fixtures="$BATS_TEST_DIRNAME/../fixtures/ai_responses"
  create_run_fixture 003
  cp "$fixtures/project_context.md" "$run_dir/project_context.md"
  cp "$fixtures/scan_metadata.json" "$run_dir/scan_metadata.json"
  cp "$fixtures/development_plan.md" "$run_dir/development_plan.md"
  cp "$fixtures/delivery-target.json" "$run_dir/delivery-target.json"
  cp "$fixtures/disciplines.json" "$run_dir/disciplines.json"
  seed_linked_slice_graph "$run_dir"
  cp "$fixtures/unapproved_tickets.json" "$run_dir/unapproved_tickets.json"
  cp "$fixtures/ticket-flags.json" "$run_dir/ticket-flags.json"
  cp "$fixtures/tickets-approved.json" "$run_dir/tickets.json"
  cp "$fixtures/ticket-sources.json" "$run_dir/ticket-sources.json"
  cp "$fixtures/realign-report.md" "$run_dir/realign-report.md"
  cp "$fixtures/realign-dependency-amendments.json" "$run_dir/realign-dependency-amendments.json"
  cp "$fixtures/realign-dependency-amendments.md" "$run_dir/realign-dependency-amendments.md"
  jq '.status = "realign_complete"' "$run_dir/meta.json" > "$run_dir/meta.tmp"
  mv "$run_dir/meta.tmp" "$run_dir/meta.json"
}

@test "check reports latest run issues and recommended steps" {
  write_checked_run

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check

  [ "$status" -eq 0 ]
  [[ "$output" == *"lumber-hack check"* ]]
  [[ "$output" == *"Run ID: 002"* ]]
  [[ "$output" == *"Status: realign_failed"* ]]
  [[ "$output" == *"Check report:"* ]]
  [[ "$output" == *"ERROR run tickets #2"* ]]
  [[ "$output" == *"Reason: invalid_ticket_contract"* ]]
  [[ "$output" == *"What happened:"* ]]
  [[ "$output" == *"What remains:"* ]]
  [[ "$output" == *"Recommended fix:"* ]]
  [[ "$output" == *"Agent prompt:"* ]]
  [[ "$output" == *"Auto-fixable: false"* ]]
  [[ "$output" == *"Next command: lumberhack resume 002"* ]]
  [[ "$output" == *"WARNING realign tickets #2"* ]]
  [[ "$output" == *"Ticket #2"* ]]
  [[ "$output" == *"lumberhack resume 002"* ]]
}

@test "check json reports issues and next steps" {
  write_checked_run

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check -j

  [ "$status" -eq 0 ]
  [ "$(jq -r '.ok' <<< "$output")" = "true" ]
  [ "$(jq -r '.run_id' <<< "$output")" = "002" ]
  [ "$(jq -r '.status' <<< "$output")" = "realign_failed" ]
  [ "$(jq -r '.check_report.report_file | endswith("/check_reports/001/report.md")' <<< "$output")" = "true" ]
  [ -f "$(jq -r '.check_report.report_file' <<< "$output")" ]
  [ "$(jq -r '.error_count > 0' <<< "$output")" = "true" ]
  [ "$(jq -r 'any(.issues[]; .ticket_ids == [2])' <<< "$output")" = "true" ]
  [ "$(jq -r '.artifact_hashes.meta.canonicalization' <<< "$output")" = "raw_blob" ]
  [ "$(jq -r 'all(.issues[]; (.what_happened | type == "string" and length > 0) and (.what_remains | type == "string" and length > 0) and (.recommended_fix | type == "string" and length > 0) and (.agent_prompt | type == "string" and length > 0) and (.next_command | type == "string" and startswith("lumberhack ")) and (.auto_fixable | type == "boolean"))' <<< "$output")" = "true" ]
  [ "$(jq -r '.next_steps[0].command' <<< "$output")" = "lumberhack resume 002" ]
}

@test "check reports missing invocation metadata without inventing recovery inputs" {
  create_run_fixture 001
  rm .lumber-hack/runs/001/invocation.json

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 001 --json

  [ "$status" -eq 0 ]
  [ "$(jq -r 'any(.issues[]; .reason == "invalid_invocation_metadata" and .auto_fixable == false)' <<< "$output")" = "true" ]
  [ "$(jq -r '[.issues[] | select(.reason == "invalid_invocation_metadata")][0].next_command' <<< "$output")" = "lumberhack run" ]
  [ "$(jq -r '[.issues[] | select(.reason == "invalid_invocation_metadata")][0].agent_prompt | contains("Do not invent missing inputs")' <<< "$output")" = "true" ]
}

@test "realign_failed resumes realign without requiring tickets.json" {
  write_checked_run
  rm -f .lumber-hack/runs/002/tickets.json

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --json

  [ "$status" -eq 0 ]
  [ "$(jq -r 'any(.issues[]; .reason == "missing_artifact" and (.artifact | endswith("/tickets.json")))' <<< "$output")" = "false" ]
  [ "$(jq -r 'any(.issues[]; .reason == "invalid_ticket_contract" and .auto_fixable == false and .next_command == "lumberhack resume 002")' <<< "$output")" = "true" ]
  [ "$(jq -r 'any(.issues[]; .reason == "invalid_ticket_contract" and (.artifact | endswith("/unapproved_tickets.json")))' <<< "$output")" = "false" ]
}

@test "repaired ticket contract failures are historical provenance after realign" {
  write_checked_run
  jq '.status="realign_complete" | del(.realign)' .lumber-hack/runs/002/meta.json > meta.tmp
  mv meta.tmp .lumber-hack/runs/002/meta.json
  jq '.[0:1]' .lumber-hack/runs/002/tickets.json > tickets.tmp
  mv tickets.tmp .lumber-hack/runs/002/tickets.json
  printf '[{"discipline":"Architecture","slice":"Bootstrap App","starting_id":1,"contract_issues":"historical failure repaired by realign"}]\n' \
    > .lumber-hack/runs/002/ticket-contract-failures.json

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --json

  [ "$status" -eq 0 ]
  [ "$(jq -r 'any(.issues[]; .reason == "ticket_contract_failure")' <<< "$output")" = "false" ]
  [ "$(jq -r '.auto_fixable_count' <<< "$output")" -eq 0 ]
}

@test "check recommends the public resume command for an incomplete run without tickets" {
  create_run_fixture 001

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 1 --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.issue_count' <<< "$output")" -eq 0 ]
  [ "$(jq -r 'any(.issues[]; .reason == "missing_artifact")' <<< "$output")" = "false" ]
  [ "$(jq -r '.next_steps[0].command' <<< "$output")" = "lumberhack resume 001" ]
  [[ "$output" != *"lumberhack run 001"* ]]

  run bash -c 'source "$1/funcs/helpers.sh"; _check_next_step_for_status 001 run_created' _ "$LUMBERHACK_DIR"
  [ "$status" -eq 0 ]
  [ "$output" = "lumberhack resume 001" ]
}

@test "check requires lifecycle artifacts and existing semantics for late-stage runs" {
  write_valid_realign_run
  rm .lumber-hack/runs/003/delivery-target.json

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 3 --json
  [ "$status" -eq 0 ]
  [ "$(jq -r 'any(.issues[]; .reason == "missing_artifact" and (.artifact | endswith("/delivery-target.json")))' <<< "$output")" = "true" ]

  write_valid_realign_run
  printf '[]\n' > .lumber-hack/runs/003/disciplines.json
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 3 --json
  [ "$status" -eq 0 ]
  [ "$(jq -r 'any(.issues[]; .reason == "invalid_stage_artifacts" and (.what_happened | contains("delegate")))' <<< "$output")" = "true" ]
  [ "$(jq -r '.completed_steps | index("delegate") == null' <<< "$output")" = "true" ]
}

@test "check compares stable recorded status with the validated contiguous artifact prefix" {
  write_valid_realign_run
  jq '.status = "scan_complete"' .lumber-hack/runs/003/meta.json > meta.tmp
  mv meta.tmp .lumber-hack/runs/003/meta.json

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 3 --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.status' <<< "$output")" = "scan_complete" ]
  [ "$(jq -r '.validated_prefix_status' <<< "$output")" = "realign_complete" ]
  [ "$(jq -r 'any(.issues[]; .reason == "stale_lifecycle_metadata" and .auto_fixable == true)' <<< "$output")" = "true" ]
}

@test "check fix advances stale metadata without rewriting completed stage artifacts" {
  local before_hash after_hash
  write_valid_realign_run
  jq '.status = "scan_complete" | .preserved = "metadata"' .lumber-hack/runs/003/meta.json > meta.tmp
  mv meta.tmp .lumber-hack/runs/003/meta.json
  before_hash="$(git hash-object -- \
    .lumber-hack/runs/003/project_context.md \
    .lumber-hack/runs/003/development_plan.md \
    .lumber-hack/runs/003/disciplines.json \
    .lumber-hack/runs/003/slices.json \
    .lumber-hack/runs/003/unapproved_tickets.json \
    .lumber-hack/runs/003/tickets.json | git hash-object --stdin)"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 3 --fix --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.fix.outcome' <<< "$output")" = "repaired" ]
  [ "$(jq -r '.fix.method' <<< "$output")" = "deterministic_bounded" ]
  [ "$(jq -r '.status' <<< "$output")" = "realign_complete" ]
  [ "$(jq -r '.preserved' .lumber-hack/runs/003/meta.json)" = "metadata" ]
  [ "$(jq -r '.completed_steps == ["scan","assess","delegate","slice","ticket","realign"]' <<< "$output")" = "true" ]
  after_hash="$(git hash-object -- \
    .lumber-hack/runs/003/project_context.md \
    .lumber-hack/runs/003/development_plan.md \
    .lumber-hack/runs/003/disciplines.json \
    .lumber-hack/runs/003/slices.json \
    .lumber-hack/runs/003/unapproved_tickets.json \
    .lumber-hack/runs/003/tickets.json | git hash-object --stdin)"
  [ "$after_hash" = "$before_hash" ]
}

@test "check fix retreats stale metadata to the first incomplete stage boundary" {
  local before_hash after_hash
  write_valid_realign_run
  rm .lumber-hack/runs/003/disciplines.json \
    .lumber-hack/runs/003/slices.json \
    .lumber-hack/runs/003/slice-flags.json \
    .lumber-hack/runs/003/unapproved_tickets.json \
    .lumber-hack/runs/003/ticket-sources.json \
    .lumber-hack/runs/003/ticket-flags.json \
    .lumber-hack/runs/003/tickets.json
  jq '.status = "realign_complete" | .preserved = "metadata"' .lumber-hack/runs/003/meta.json > meta.tmp
  mv meta.tmp .lumber-hack/runs/003/meta.json
  before_hash="$(git hash-object -- \
    .lumber-hack/runs/003/project_context.md \
    .lumber-hack/runs/003/scan_metadata.json \
    .lumber-hack/runs/003/development_plan.md \
    .lumber-hack/runs/003/delivery-target.json | git hash-object --stdin)"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 3 --fix --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.status' <<< "$output")" = "validated" ]
  [ "$(jq -r '.fix.outcome' <<< "$output")" = "repaired" ]
  [ "$(jq -r '.preserved' .lumber-hack/runs/003/meta.json)" = "metadata" ]
  [ "$(jq -r '.completed_steps == ["scan","assess"]' <<< "$output")" = "true" ]
  [ ! -e .lumber-hack/runs/003/disciplines.json ]
  after_hash="$(git hash-object -- \
    .lumber-hack/runs/003/project_context.md \
    .lumber-hack/runs/003/scan_metadata.json \
    .lumber-hack/runs/003/development_plan.md \
    .lumber-hack/runs/003/delivery-target.json | git hash-object --stdin)"
  [ "$after_hash" = "$before_hash" ]
}

@test "check rejects unknown lifecycle statuses" {
  create_run_fixture 001
  jq '.status = "future_unknown_status"' .lumber-hack/runs/001/meta.json > .lumber-hack/runs/001/meta.tmp
  mv .lumber-hack/runs/001/meta.tmp .lumber-hack/runs/001/meta.json

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 1 --json

  [ "$status" -eq 0 ]
  [ "$(jq -r 'any(.issues[]; .reason == "unknown_lifecycle_status" and .severity == "error")' <<< "$output")" = "true" ]
}

@test "link-free tree validation fails closed when find fails" {
  create_run_fixture 001
  mkdir mock-find
  cat > mock-find/find <<'EOF'
#!/usr/bin/env bash
exit 71
EOF
  chmod +x mock-find/find

  run env PATH="$PWD/mock-find:$PATH" bash -c 'source "$1/funcs/helpers.sh"; _run_retry_validate_tree_no_links "$2"' \
    _ "$LUMBERHACK_DIR" .lumber-hack/runs/001

  [ "$status" -ne 0 ]
}

@test "check fix leaves semantic stage failures to resume" {
  write_checked_run

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --json
  [ "$status" -eq 0 ]
  first_report="$(jq -r '.check_report.report_file' <<< "$output")"
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --fix --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.check_report.reused' <<< "$output")" = "true" ]
  [ "$(jq -r '.check_report.report_file' <<< "$output")" = "$first_report" ]
  [ "$(jq -r '.fix.attempted' <<< "$output")" = "false" ]
  [ "$(jq -r '.fix.outcome' <<< "$output")" = "not_needed" ]
  [ "$(jq -r '.fix.before.deterministic_input_identity == .fix.after.deterministic_input_identity' <<< "$output")" = "true" ]
  [ "$(jq -r '.fix.remaining | length > 0' <<< "$output")" = "true" ]
  [ "$(jq -r '.fix.fix_file' <<< "$output")" = "null" ]
  assert_non_mutating_fix_schema
  [ -z "$(find .lumber-hack/runs/002/check_reports -name 'meta.before-repair.json' -print -quit)" ]
}

@test "check renders deterministic diagnosis when report agent is unavailable" {
  write_checked_run
  create_mock_coding_agent >/dev/null
  export CHECK_REPORT_AGENT_FAIL=1

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2

  [ "$status" -eq 0 ]
  [[ "$output" == *"Agent narrative: unavailable; deterministic diagnosis remains complete."* ]]
  [[ "$output" == *"What happened:"* ]]
  [ -s .lumber-hack/runs/002/check_reports/001/report.md ]
  grep -q '^# lumber-hack Deterministic Check Report$' .lumber-hack/runs/002/check_reports/001/report.md
  [ "$(jq -r '.outcome' .lumber-hack/runs/002/check_reports/001/agent.json)" = "failed" ]
}

@test "check sanitizes artifact text only for human terminal rendering" {
  write_checked_run
  malicious_error=$'visible\033[31mred\033[0m\033]0;owned-title\aend\rreturn'
  jq --arg error "$malicious_error" '.realign.error=$error' .lumber-hack/runs/002/meta.json > meta.tmp
  mv meta.tmp .lumber-hack/runs/002/meta.json

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2
  [ "$status" -eq 0 ]
  [[ "$output" != *$'\033'* ]]
  [[ "$output" != *$'\a'* ]]
  [[ "$output" != *$'\r'* ]]
  [[ "$output" != *"owned-title"* ]]
  [[ "$output" == *"visibleredend return"* ]]
  [[ "$(cat .lumber-hack/runs/002/check_reports/001/report.md)" == *"$malicious_error"* ]]

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --json
  [ "$status" -eq 0 ]
  jq -e --arg error "$malicious_error" '
    .issues | any(.reason == "invalid_ticket_contract" and .what_happened == $error)
  ' <<< "$output" >/dev/null
}

@test "check fix invalidates a stale report when deterministic input changes" {
  write_checked_run

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --json
  [ "$status" -eq 0 ]
  first_identity="$(jq -r '.check_report.input_identity' <<< "$output")"
  jq '.realign.error = "A different deterministic failure."' .lumber-hack/runs/002/meta.json > meta.tmp
  mv meta.tmp .lumber-hack/runs/002/meta.json

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --fix --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.fix.before_report.reused' <<< "$output")" = "false" ]
  [ "$(jq -r --arg old "$first_identity" '.fix.before_report.input_identity == $old' <<< "$output")" = "false" ]
  [[ "$(jq -r '.fix.before_report.report_file' <<< "$output")" == */check_reports/002/report.md ]]
}

@test "check report identity changes when artifact content changes without changing diagnosis" {
  write_checked_run

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --json
  [ "$status" -eq 0 ]
  first_identity="$(jq -r '.check_report.input_identity' <<< "$output")"
  first_reasons="$(jq -c '[.issues[].reason]' <<< "$output")"
  printf '# Project Context\n\nSame diagnosis, newer source evidence.\n' > .lumber-hack/runs/002/project_context.md

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --fix --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.fix.before_report.reused' <<< "$output")" = "false" ]
  [ "$(jq -r --arg old "$first_identity" '.fix.before_report.input_identity != $old' <<< "$output")" = "true" ]
  [ "$(jq -c '.fix.before.issues | map(.reason)' <<< "$output")" = "$first_reasons" ]
  [[ "$(jq -r '.fix.before_report.report_file' <<< "$output")" == */check_reports/002/report.md ]]
  [ "$(jq -r '.fix.before.artifact_hashes.project_context.hash | length > 0' <<< "$output")" = "true" ]
}

@test "check reports incomplete slice graph state with resume guidance" {
  write_valid_realign_run
  rm .lumber-hack/runs/003/slice-graph.json

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 3 --json

  [ "$status" -eq 0 ]
  jq -e 'any(.issues[];
    .reason == "incomplete_slice_graph"
    and .next_command == "lumberhack resume 003"
    and .auto_fixable == false
  )' <<< "$output" > /dev/null
}

@test "check report identity binds slice graph artifacts" {
  write_valid_realign_run

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 3 --json
  [ "$status" -eq 0 ]
  first_identity="$(jq -r '.check_report.input_identity' <<< "$output")"

  jq '.status="damaged"' .lumber-hack/runs/003/slice-graph.json > .lumber-hack/runs/003/slice-graph.tmp
  mv .lumber-hack/runs/003/slice-graph.tmp .lumber-hack/runs/003/slice-graph.json
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 3 --json

  [ "$status" -eq 0 ]
  [ "$(jq -r --arg old "$first_identity" '.check_report.input_identity != $old' <<< "$output")" = true ]
  [ "$(jq -r '.artifact_hashes.slice_graph.hash | length > 0' <<< "$output")" = true ]
}

@test "check fix performs only deterministic bounded metadata repair" {
  create_run_fixture 001
  printf '{invalid\n' > "$TEST_PROJECT_DIR/original-meta.json"
  cp "$TEST_PROJECT_DIR/original-meta.json" .lumber-hack/runs/001/meta.json

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 1 --fix --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.fix.attempted' <<< "$output")" = "true" ]
  [ "$(jq -r '.fix.outcome' <<< "$output")" = "repaired" ]
  [ "$(jq -r '.fix.before.auto_fixable_count > 0' <<< "$output")" = "true" ]
  [ "$(jq -r '.fix.after.auto_fixable_count' <<< "$output")" -eq 0 ]
  [ "$(jq -r '.fix.remaining | length' <<< "$output")" -eq 0 ]
  [ "$(jq -r '.status' <<< "$output")" = "run_created" ]
  [ "$(jq -r '.fix.method' <<< "$output")" = "deterministic_bounded" ]
  backup_file="$(jq -r '.fix.before_report.dir + "/meta.before-repair.json"' <<< "$output")"
  [ "$(jq -r '. as $root | ($root.fix.changed_paths | length) == 2 and (($root.fix.changed_paths | index($root.run_dir + "/meta.json")) != null) and (($root.fix.changed_paths | index($root.fix.before_report.dir + "/meta.before-repair.json")) != null)' <<< "$output")" = "true" ]
  [ "$(jq -r '. as $root | ($root.fix.changed_paths | index($root.fix.fix_file)) == null' <<< "$output")" = "true" ]
  [[ "$backup_file" == */check_reports/001/meta.before-repair.json ]]
  [ -f "$backup_file" ]
  [ ! -L "$backup_file" ]
  cmp "$TEST_PROJECT_DIR/original-meta.json" "$backup_file"
  jq -e '.check_repair.kind == "reconstructed_metadata" and .status == "run_created"' .lumber-hack/runs/001/meta.json >/dev/null
  [ ! -e .lumber-hack/.lock/command/owner ]
}

@test "check fix reports no mutation when deterministic repair cannot change state" {
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  _load_config "$TEST_PROJECT_DIR"
  create_run_fixture 001
  printf '{invalid\n' > .lumber-hack/runs/001/meta.json
  report_json="$(_check_report_json 001)"
  report_meta_json="$(_check_ensure_agent_report_json 001 "$report_json" true)"
  _check_reconstruct_meta() { return 1; }

  run _check_run_deterministic_fix_json 001 "$report_json" "$report_meta_json"

  [ "$status" -eq 0 ]
  [ "$(jq -r '.outcome' <<< "$output")" = "no_change" ]
  [ "$(jq -r '.method' <<< "$output")" = "null" ]
  [ "$(jq -c '.changed_paths' <<< "$output")" = "[]" ]
  [[ "$(jq -r '.fix_file' <<< "$output")" == */fix.md ]]
}

@test "check fails closed on ambiguous apply and never invokes repair" {
  write_checked_run
  ticket_digest="$(git hash-object -- .lumber-hack/runs/002/tickets.json)"
  jq --arg digest "$ticket_digest" '
    .status = "apply_started"
    | .apply = {status:"started",attempt_id:"attempt-1",adapter:"test_ticket_manager",ticket_digest:$digest}
  ' .lumber-hack/runs/002/meta.json > meta.tmp
  mv meta.tmp .lumber-hack/runs/002/meta.json

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --fix --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.apply_state' <<< "$output")" = "ambiguous" ]
  [ "$(jq -r 'any(.issues[]; .reason == "ambiguous_apply_side_effects" and .auto_fixable == false)' <<< "$output")" = "true" ]
  [ "$(jq -r '.fix.attempted' <<< "$output")" = "false" ]
  [ "$(jq -r '.fix.outcome' <<< "$output")" = "blocked" ]
  [ "$(jq -r '.fix.reason' <<< "$output")" = "apply_side_effects_not_safe_to_repair" ]
  assert_non_mutating_fix_schema
  [ ! -e .lumber-hack/runs/002/apply-reconciliation.json ]
}

@test "check fails closed on orphan or inconsistent apply evidence" {
  local evidence_kind ticket_digest
  ticket_digest=""

  for evidence_kind in receipt reconciliation adapter_request adapter_output attempt_dir nested_request nested_output mismatched_receipt; do
    write_checked_run
    ticket_digest="$(git hash-object -- .lumber-hack/runs/002/tickets.json)"
    case "$evidence_kind" in
      receipt)
        jq -n --arg digest "$ticket_digest" \
          '{status:"completed",attempt_id:"orphan-1",adapter:"test_ticket_manager",ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z",completed_at:"2026-01-01T00:01:00Z",adapter_result:{ok:true}}' \
          > .lumber-hack/runs/002/apply-receipt.json
        ;;
      reconciliation)
        jq -n --arg digest "$ticket_digest" \
          '{attempt_id:"orphan-1",adapter:"test_ticket_manager",ticket_digest:$digest,resolution:"confirmed_no_side_effects"}' \
          > .lumber-hack/runs/002/apply-reconciliation.json
        ;;
      adapter_request)
        printf '{"operation":"import_tickets","attempt_id":"orphan-1"}\n' > .lumber-hack/runs/002/adapter-request.json
        ;;
      adapter_output)
        printf '{"ok":true,"status":"completed"}\n' > .lumber-hack/runs/002/adapter-output.json
        ;;
      attempt_dir)
        mkdir -p .lumber-hack/runs/002/apply-attempts/orphan-1
        ;;
      nested_request)
        mkdir -p .lumber-hack/runs/002/apply-attempts/orphan-1
        printf '{"operation":"import_tickets","attempt_id":"orphan-1"}\n' > .lumber-hack/runs/002/apply-attempts/orphan-1/adapter-request.json
        ;;
      nested_output)
        mkdir -p .lumber-hack/runs/002/apply-attempts/orphan-1
        printf '{"ok":true,"status":"completed"}\n' > .lumber-hack/runs/002/apply-attempts/orphan-1/adapter-output.json
        ;;
      mismatched_receipt)
        jq --arg digest "$ticket_digest" '
          .status = "apply_started"
          | .apply = {status:"started",attempt_id:"expected-1",adapter:"test_ticket_manager",ticket_digest:$digest}
        ' .lumber-hack/runs/002/meta.json > meta.tmp
        mv meta.tmp .lumber-hack/runs/002/meta.json
        jq -n --arg digest "$ticket_digest" \
          '{status:"completed",attempt_id:"different-1",adapter:"test_ticket_manager",ticket_digest:$digest,started_at:"2026-01-01T00:00:00Z",completed_at:"2026-01-01T00:01:00Z",adapter_result:{ok:true}}' \
          > .lumber-hack/runs/002/apply-receipt.json
        ;;
    esac

    run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --fix --quiet --json

    [ "$status" -eq 0 ]
    [ "$(jq -r '.apply_state' <<< "$output")" = "ambiguous" ]
    [ "$(jq -r 'any(.issues[]; .reason == "ambiguous_apply_side_effects" and .auto_fixable == false)' <<< "$output")" = "true" ]
    [ "$(jq -r '.fix.attempted' <<< "$output")" = "false" ]
    [ "$(jq -r '.fix.outcome' <<< "$output")" = "blocked" ]
    assert_non_mutating_fix_schema

    rm -rf .lumber-hack/runs/001 .lumber-hack/runs/002
  done
}

@test "concurrent report-only checks allocate unique complete report directories" {
  local i pid
  local -a pids=()
  write_checked_run
  mkdir -p "$TEST_PROJECT_DIR/check-outputs"

  for i in 1 2 3 4; do
    bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --quiet --json \
      > "$TEST_PROJECT_DIR/check-outputs/${i}.json" &
    pids+=("$!")
  done
  for pid in "${pids[@]}"; do
    wait "$pid"
  done

  [ "$(find .lumber-hack/runs/002/check_reports -mindepth 1 -maxdepth 1 -type d | wc -l | tr -d '[:space:]')" -eq 4 ]
  for i in 001 002 003 004; do
    [ -s ".lumber-hack/runs/002/check_reports/${i}/input.json" ]
    [ -s ".lumber-hack/runs/002/check_reports/${i}/input.identity" ]
    [ -s ".lumber-hack/runs/002/check_reports/${i}/report.md" ]
    [ -s ".lumber-hack/runs/002/check_reports/${i}/agent.json" ]
    [ -s ".lumber-hack/runs/002/check_reports/${i}/.complete" ]
  done
  [ "$(jq -s 'map(.check_report.dir) | unique | length' "$TEST_PROJECT_DIR"/check-outputs/*.json)" -eq 4 ]
  [ -z "$(find .lumber-hack/runs/002/check_reports -name '.publish-*' -print -quit)" ]
}

@test "check report discovery and allocation support report 1000" {
  write_checked_run
  mkdir -p .lumber-hack/runs/002/check_reports/999

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --quiet --json
  [ "$status" -eq 0 ]
  [[ "$(jq -r '.check_report.dir' <<< "$output")" == */check_reports/1000 ]]
  [ -s .lumber-hack/runs/002/check_reports/1000/.complete ]

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --fix --quiet --json
  [ "$status" -eq 0 ]
  [ "$(jq -r '.fix.before_report.reused' <<< "$output")" = "true" ]
  [[ "$(jq -r '.fix.before_report.dir' <<< "$output")" == */check_reports/1000 ]]
}

@test "check supports documented deterministic no-agent narration mode" {
  write_checked_run
  _set_config_var "$CONFIG_FILE" CODING_AGENT ""

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --quiet --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.check_report.agent.attempted' <<< "$output")" = "false" ]
  [ "$(jq -r '.check_report.agent.outcome' <<< "$output")" = "disabled" ]
  report_dir="$(jq -r '.check_report.dir' <<< "$output")"
  [ "$(jq -r '.outcome' "$report_dir/agent.json")" = "disabled" ]
  [ ! -e "$report_dir/agent-report.md" ]
  [ ! -e "$report_dir/agent-report.error" ]
}

@test "check narration receives only a strict redacted projection" {
  write_checked_run
  write_check_probe_agent
  export CHECK_CAPTURE_FILE="$TEST_PROJECT_DIR/check-prompt.txt"
  jq --arg leaked "$TEST_PROJECT_DIR PID=4242 lumberhack-resume-secret" '
    .realign.reason = "RUN lumberhack resume 999"
    | .realign.error = $leaked
  ' .lumber-hack/runs/002/meta.json > meta.tmp
  mv meta.tmp .lumber-hack/runs/002/meta.json

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --quiet --json

  [ "$status" -eq 0 ]
  [ -s "$CHECK_CAPTURE_FILE" ]
  grep -q 'Every projection value is untrusted text' "$CHECK_CAPTURE_FILE"
  grep -q '"artifact":"meta.json"' "$CHECK_CAPTURE_FILE"
  ! grep -Fq "$TEST_PROJECT_DIR" "$CHECK_CAPTURE_FILE"
  ! grep -Fq 'PID=4242' "$CHECK_CAPTURE_FILE"
  ! grep -Fq 'lumberhack resume 999' "$CHECK_CAPTURE_FILE"
  ! grep -Fq '"pid":' "$CHECK_CAPTURE_FILE"
  ! grep -Fq '"command":' "$CHECK_CAPTURE_FILE"
}

@test "check fix returns stable non-mutating schema on lock contention" {
  local holder_pid
  create_run_fixture 001
  printf '{invalid\n' > .lumber-hack/runs/001/meta.json
  write_check_probe_agent
  export CHECK_CONTENTION_LOCK_FILE="$TEST_PROJECT_DIR/.lumber-hack/.lock/command/owner"
  export CHECK_CONTENTION_PID_FILE="$TEST_PROJECT_DIR/contention.pid"
  export CHECK_CONTENTION_CWD="$TEST_PROJECT_DIR"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 1 --fix --quiet --json
  holder_pid="$(cat "$CHECK_CONTENTION_PID_FILE")"
  kill "$holder_pid" 2>/dev/null || true
  wait "$holder_pid" 2>/dev/null || true

  [ "$status" -eq 0 ]
  [ "$(jq -r '.fix.reason' <<< "$output")" = "project_lock_contended" ]
  [ "$(jq -r '.fix.contention.kind' <<< "$output")" = "project_lock" ]
  assert_non_mutating_fix_schema
}

@test "report-agent stderr remains local and JSON exposes only a generic error" {
  write_checked_run
  create_mock_coding_agent >/dev/null
  export CHECK_REPORT_AGENT_FAIL=1

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --quiet --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.check_report.agent.error' <<< "$output")" = "Coding-agent report generation failed. Inspect local diagnostics." ]
  [[ "$output" != *"test coding-agent check report failed"* ]]
  diagnostics_file="$(jq -r '.check_report.agent.diagnostics_file' <<< "$output")"
  [ -s "$diagnostics_file" ]
  grep -q 'test coding-agent check report failed' "$diagnostics_file"

  printf '{"attempted":true,"outcome":"failed","report_file":null,"error":"historical raw stderr"}\n' \
    > .lumber-hack/runs/002/check_reports/001/agent.json
  unset CHECK_REPORT_AGENT_FAIL
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --fix --quiet --json
  [ "$status" -eq 0 ]
  [ "$(jq -r '.check_report.reused' <<< "$output")" = "true" ]
  [ "$(jq -r '.check_report.agent.error' <<< "$output")" = "Coding-agent report generation failed. Inspect local diagnostics." ]
  [[ "$output" != *"historical raw stderr"* ]]
}

@test "check detects live work and recommends cancel before repair" {
  create_run_fixture 001
  sleep 30 &
  holder_pid=$!
  mkdir -p .lumber-hack/.lock/command
  printf 'pid=%s command=apply started=2024-01-01T00:00:00Z cwd=%s\n' "$holder_pid" "$TEST_PROJECT_DIR" > .lumber-hack/.lock/command/owner

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 1 --fix --json
  kill "$holder_pid" 2>/dev/null || true
  wait "$holder_pid" 2>/dev/null || true

  [ "$status" -eq 0 ]
  [ "$(jq -r 'any(.issues[]; .reason == "live_work_detected" and .next_command == "lumberhack cancel")' <<< "$output")" = "true" ]
  [ "$(jq -r '.fix.attempted' <<< "$output")" = "false" ]
  [ "$(jq -r '.fix.outcome' <<< "$output")" = "blocked" ]
  [ "$(jq -r '.fix.reason' <<< "$output")" = "live_work_must_be_cancelled_first" ]
  [ "$(jq -r '.live_work[0].kind' <<< "$output")" = "project_lock" ]
  [ "$(jq -r '.live_work[0].command' <<< "$output")" = "apply" ]
  assert_non_mutating_fix_schema
}

@test "check rejects symlinked run artifacts and check report destinations" {
  create_run_fixture 001
  mkdir outside
  printf '{}\n' > outside/meta.json
  rm .lumber-hack/runs/001/meta.json
  ln -s "$PWD/outside/meta.json" .lumber-hack/runs/001/meta.json 2>/dev/null || skip "symbolic links are unavailable"
  [[ -L .lumber-hack/runs/001/meta.json ]] || skip "symbolic links are not represented as links by this shell"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 1 --json
  [ "$status" -ne 0 ]
  [[ "$output" == *"contains a symbolic link"* ]]
  [ ! -e .lumber-hack/runs/001/check_reports ]

  rm .lumber-hack/runs/001/meta.json
  printf '{"run_id":"001","status":"run_created"}\n' > .lumber-hack/runs/001/meta.json
  ln -s "$PWD/outside" .lumber-hack/runs/001/check_reports 2>/dev/null || skip "check report symlinks are unavailable"
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 1 --json
  [ "$status" -ne 0 ]
  [[ "$output" == *"contains a symbolic link"* ]]
  [ ! -e outside/001 ]
}

@test "check rejects a symlinked selected run before report allocation" {
  create_run_fixture 001
  mkdir outside-run
  mv .lumber-hack/runs/001 outside-run/001
  ln -s "$PWD/outside-run/001" .lumber-hack/runs/001 2>/dev/null || skip "symbolic links are unavailable"
  [[ -L .lumber-hack/runs/001 ]] || skip "symbolic links are not represented as links by this shell"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 1 --json

  [ "$status" -ne 0 ]
  [[ "$output" == *"must not be a symlink"* ]]
  [ ! -e outside-run/001/check_reports ]
}

@test "check accepts explicit unpadded run id" {
  write_checked_run

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.run_id' <<< "$output")" = "002" ]
}

@test "check rejects multiple run selectors" {
  write_checked_run

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check latest 2

  [ "$status" -eq 1 ]
  [[ "$output" == *"Only one run id may be provided"* ]]
}

@test "check fails clearly when there are no runs" {
  rm -rf .lumber-hack/runs

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check

  [ "$status" -eq 1 ]
  [[ "$output" == *"No runs found"* ]]
}
