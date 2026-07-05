#!/usr/bin/env bats
# tests/unit/pipeline.bats — tests for funcs/pipeline.sh helpers

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  create_run_fixture 001
  _use_run 001
}

seed_assessment_inputs() {
  printf '# Project Context\n' > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/project_context.md"
  cat > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/development_plan.md" <<'EOF'
# Development Plan

## Metadata
- **Run ID**: 001
- **Iteration**: 1/8
- **Status**: validated
- **Questions**: 0 total, 0 answered
- **Validated**: true
EOF
}

seed_slice_inputs() {
  seed_assessment_inputs
  printf '[]\n' > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/disciplines.json"
}

seed_ticket_inputs() {
  seed_slice_inputs
  printf '[]\n' > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/slices.json"
  printf '[]\n' > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/slice-flags.json"
}

seed_realign_inputs() {
  seed_ticket_inputs
  printf '[]\n' > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/unapproved_tickets.json"
  printf '[]\n' > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/ticket-flags.json"
  printf '# Ticket Flags\n' > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/ticket-flags.md"
}

teardown() {
  teardown_project
  rm -f "$LUMBERHACK_DIR/pipeline_stage_test_fail.sh" \
        "$LUMBERHACK_DIR/pipeline_stage_test_ok.sh" \
        "$LUMBERHACK_DIR/pipeline_stage_test_timeout.sh"
}

@test "_pipeline_require_assess_inputs fails when project_context is missing" {
  _release_run_lock
  run bash -c '
    source "$1/funcs/helpers.sh"
    cd "$2"
    _load_config "$2"
    _use_run 001
    _pipeline_require_assess_inputs
  ' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Missing project_context.md"* ]]
}

@test "_pipeline_require_slice_inputs succeeds when disciplines.json exists" {
  seed_slice_inputs

  run _pipeline_require_slice_inputs
  [ "$status" -eq 0 ]
  [[ -f "$TEST_PROJECT_DIR/.lumber-hack/runs/001/delivery-target.json" ]]
  jq -e '.status == "validated"' "$TEST_PROJECT_DIR/.lumber-hack/runs/001/delivery-target.json" > /dev/null
}

@test "_pipeline_require_delegate_inputs rejects malformed delivery target artifacts" {
  seed_assessment_inputs
  printf '{}\n' > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/delivery-target.json"

  run _pipeline_require_delegate_inputs
  [ "$status" -eq 1 ]
  [[ "$output" == *"Missing or invalid delivery-target.json"* ]]
  [[ "$output" == *"Run: lumberhack assess --run 001"* ]]
}

@test "downstream stage prerequisites reject budget-reached assessments" {
  seed_realign_inputs
  printf '[]\n' > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/tickets.json"
  cat > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/development_plan.md" <<'EOF'
# Development Plan

## Metadata
- **Run ID**: 001
- **Iteration**: 8/8
- **Status**: assessment_budget_reached
- **Questions**: 1 total, 1 answered
- **Validated**: false

## Open Questions (Assessment Budget Reached)

### Q1
**Question**: Which path matters?
**Status**: answered
**Answer**: The local path.
EOF

  run _pipeline_require_delegate_inputs
  [ "$status" -eq 1 ]
  [[ "$output" == *"Assessment is not ready"* ]]

  run _pipeline_require_slice_inputs
  [ "$status" -eq 1 ]
  [[ "$output" == *"Assessment is not ready"* ]]

  run _pipeline_require_ticket_inputs
  [ "$status" -eq 1 ]
  [[ "$output" == *"Assessment is not ready"* ]]

  run _pipeline_require_realign_inputs
  [ "$status" -eq 1 ]
  [[ "$output" == *"Assessment is not ready"* ]]

  run _pipeline_require_apply_inputs
  [ "$status" -eq 1 ]
  [[ "$output" == *"Assessment is not ready"* ]]
}

@test "_pipeline_require_ticket_inputs succeeds when slices.json exists" {
  seed_ticket_inputs

  run _pipeline_require_ticket_inputs
  [ "$status" -eq 0 ]
}

@test "_pipeline_require_realign_inputs succeeds when draft queue artifacts exist" {
  seed_realign_inputs

  run _pipeline_require_realign_inputs
  [ "$status" -eq 0 ]
}

@test "_pipeline_stage_cmd returns the underlying stage status and writes logs" {
  cat > "$LUMBERHACK_DIR/pipeline_stage_test_ok.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "stage executed"
EOF
  chmod +x "$LUMBERHACK_DIR/pipeline_stage_test_ok.sh"

  run _pipeline_stage_cmd "pipeline_stage_test_ok"
  [ "$status" -eq 0 ]
  [[ -f "$TEST_PROJECT_DIR/.lumber-hack/runs/001/logs/pipeline_stage_test_ok.log" ]]
  run cat "$TEST_PROJECT_DIR/.lumber-hack/runs/001/logs/pipeline_stage_test_ok.log"
  [[ "$output" == *"[stage=pipeline_stage_test_ok]"* ]]
  [[ "$output" == *"pipeline_stage_test_ok.sh"* ]]
}

@test "_pipeline_stage_progress_message names long-running stages clearly" {
  [[ "$(_pipeline_stage_progress_message assess)" == "Assessing run 001..." ]]
  [[ "$(_pipeline_stage_progress_message ticket)" == "Drafting tickets for run 001..." ]]
  [[ "$(_pipeline_stage_progress_message custom_stage)" == "Running custom_stage for run 001..." ]]
}

@test "_pipeline_stage_cmd propagates failing stage status for downstream gating" {
  cat > "$LUMBERHACK_DIR/pipeline_stage_test_fail.sh" <<'EOF'
#!/usr/bin/env bash
echo "stage failed"
exit 4
EOF
  chmod +x "$LUMBERHACK_DIR/pipeline_stage_test_fail.sh"

  run _pipeline_stage_cmd "pipeline_stage_test_fail"
  [ "$status" -eq 4 ]
  [[ -f "$TEST_PROJECT_DIR/.lumber-hack/runs/001/logs/pipeline_stage_test_fail.log" ]]
  run cat "$TEST_PROJECT_DIR/.lumber-hack/runs/001/logs/pipeline_stage_test_fail.log"
  [[ "$output" == *"finished with status 4"* ]]
}

@test "_pipeline_stage_cmd enforces stage-specific timeouts" {
  cat > "$LUMBERHACK_DIR/pipeline_stage_test_timeout.sh" <<'EOF'
#!/usr/bin/env bash
sleep 2
EOF
  chmod +x "$LUMBERHACK_DIR/pipeline_stage_test_timeout.sh"
  _release_run_lock

  run bash -c '
    export PIPELINE_TIMEOUT_PIPELINE_STAGE_TEST_TIMEOUT="1"
    cd "$2"
    source "$1/funcs/helpers.sh"
    _use_run 001
    _pipeline_stage_cmd "pipeline_stage_test_timeout" > /dev/null 2>&1
  ' _ "$LUMBERHACK_DIR" "$TEST_PROJECT_DIR"
  [[ "$status" -eq 124 ]]
  run cat "$TEST_PROJECT_DIR/.lumber-hack/runs/001/logs/pipeline_stage_test_timeout.log"
  [[ "$output" == *"[watchdog-timeout=1s]"* ]]
}

@test "_pipeline_stage_timeout_seconds uses dedicated pipeline defaults instead of TIMEOUT_* guidance" {
  export TIMEOUT_XL=9999
  export TIMEOUT_L=9999
  export TIMEOUT_M=9999
  export PIPELINE_TIMEOUT_SCAN=""
  export PIPELINE_TIMEOUT_ASSESS=""
  export PIPELINE_TIMEOUT_TICKET=""
  export PIPELINE_TIMEOUT_GENERAL=""

  [[ "$(_pipeline_stage_timeout_seconds scan)" == "1800" ]]
  [[ "$(_pipeline_stage_timeout_seconds assess)" == "900" ]]
  [[ "$(_pipeline_stage_timeout_seconds ticket)" == "900" ]]
  [[ "$(_pipeline_stage_timeout_seconds ticket)" == "900" ]]
  [[ "$(_pipeline_stage_timeout_seconds unknown_stage)" == "900" ]]
}

@test "_pipeline_stage_command_timeout_seconds adds wrap-up time only for managed coding-agent stages" {
  export PIPELINE_TIMEOUT_SCAN=11
  export PIPELINE_TIMEOUT_DELEGATE=17
  export PIPELINE_WRAPUP_TIMEOUT_SECONDS=5

  [[ "$(_pipeline_stage_command_timeout_seconds scan)" == "16" ]]
  [[ "$(_pipeline_stage_command_timeout_seconds delegate)" == "17" ]]
}

@test "_pipeline_require_slice_inputs rejects malformed disciplines.json" {
  seed_slice_inputs
  printf '{}\n' > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/disciplines.json"

  run _pipeline_require_slice_inputs
  [ "$status" -eq 1 ]
  [[ "$output" == *"Invalid disciplines.json"* ]]
  [[ "$output" == *"expected JSON array"* ]]
  [[ "$output" == *"Run: lumberhack delegate"* ]]
}

@test "_pipeline_require_ticket_inputs rejects malformed slices.json" {
  seed_ticket_inputs
  printf '{}\n' > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/slices.json"

  run _pipeline_require_ticket_inputs
  [ "$status" -eq 1 ]
  [[ "$output" == *"Invalid slices.json"* ]]
  [[ "$output" == *"Run: lumberhack slice"* ]]
}

@test "_pipeline_require_ticket_inputs rejects malformed slice-flags.json" {
  seed_ticket_inputs
  printf '{}\n' > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/slice-flags.json"

  run _pipeline_require_ticket_inputs
  [ "$status" -eq 1 ]
  [[ "$output" == *"Invalid slice-flags.json"* ]]
  [[ "$output" == *"Run: lumberhack slice"* ]]
}

@test "_pipeline_require_realign_inputs rejects malformed draft queues" {
  seed_realign_inputs
  printf '{}\n' > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/unapproved_tickets.json"

  run _pipeline_require_realign_inputs
  [ "$status" -eq 1 ]
  [[ "$output" == *"Invalid unapproved_tickets.json"* ]]
  [[ "$output" == *"Run: lumberhack ticket"* ]]
}

@test "_pipeline_require_realign_inputs rejects final tickets without draft queue" {
  seed_realign_inputs
  rm -f "$TEST_PROJECT_DIR/.lumber-hack/runs/001/unapproved_tickets.json"
  printf '[]\n' > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/tickets.json"

  run _pipeline_require_realign_inputs
  [ "$status" -eq 1 ]
  [[ "$output" == *"Missing unapproved_tickets.json"* ]]
  [[ "$output" == *"Run: lumberhack ticket"* ]]
}

@test "_pipeline_require_realign_inputs fails when ticket flags companion artifacts are missing" {
  seed_realign_inputs
  rm -f "$TEST_PROJECT_DIR/.lumber-hack/runs/001/ticket-flags.json"
  rm -f "$TEST_PROJECT_DIR/.lumber-hack/runs/001/ticket-flags.md"

  run _pipeline_require_realign_inputs
  [ "$status" -eq 1 ]
  [[ "$output" == *"Missing ticket-flags.md (or ticket-flags.json)"* ]]
  [[ "$output" == *"Run: lumberhack ticket"* ]]
}

@test "_pipeline_require_apply_inputs rejects malformed tickets.json" {
  seed_assessment_inputs
  printf '{}\n' > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/tickets.json"

  run _pipeline_require_apply_inputs
  [ "$status" -eq 1 ]
  [[ "$output" == *"Invalid tickets.json"* ]]
  [[ "$output" == *"expected JSON array"* ]]
  [[ "$output" == *"Run: lumberhack realign"* ]]
}
