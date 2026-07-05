#!/usr/bin/env bats
# tests/unit/retry.bats — retry/continue command tests

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  MOCK_BIN_DIR=$(create_mock_coding_agent)
  _set_config_var "$CONFIG_FILE" "ADAPTER" "test_ticket_manager"
  _set_config_var "$CONFIG_FILE" "LUMBERHACK_ASSESS_MAX_ROUNDS" "8"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_SCAN" "30"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_ASSESS" "30"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_DELEGATE" "30"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_SLICE" "30"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_TICKET" "90"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_REALIGN" "90"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_APPLY" "30"
  export DELEGATE_MINIMAL=1
}

teardown() {
  teardown_project
}

seed_ready_run() {
  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/disciplines-minimal.json" .lumber-hack/runs/001/disciplines.json
}

@test "retry defaults to the latest run and resumes the pipeline" {
  seed_ready_run

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet retry --json
  [ "$status" -eq 0 ]

  [[ "$(printf '%s\n' "$output" | jq -r '.run_id')" == "001" ]]
  [[ "$(printf '%s\n' "$output" | jq -r '.status')" == "pipeline_complete" ]]
  [[ "$(printf '%s\n' "$output" | jq -r '.executed_steps | join(",")')" == "slice,ticket,realign,apply" ]]
}

@test "continue is an alias for retry" {
  seed_ready_run

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet continue 1 --json
  [ "$status" -eq 0 ]

  [[ "$(printf '%s\n' "$output" | jq -r '.run_id')" == "001" ]]
  [[ "$(printf '%s\n' "$output" | jq -r '.status')" == "pipeline_complete" ]]
}

@test "continue assume defaults to latest and resumes unanswered assessment" {
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet run --json "Build test app"
  [ "$status" -eq 0 ]
  [[ "$(printf '%s\n' "$output" | jq -r '.status')" == "assessment_needs_answers" ]]

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet continue --assume --json
  [ "$status" -eq 0 ]

  [[ "$(printf '%s\n' "$output" | jq -r '.run_id')" == "001" ]]
  [[ "$(printf '%s\n' "$output" | jq -r '.status')" == "pipeline_complete" ]]
  grep -q '^VALIDATED$' .lumber-hack/runs/001/agent-tasks/assess-validation/001/output.md
}

@test "retry preflights cancel so stale locks do not block continue" {
  seed_ready_run
  mkdir -p .lumber-hack/.lock/command .lumber-hack/runs/001/.lock
  printf 'pid=999999 command=run started=2026-04-28T00:00:00Z cwd=%s\n' "$TEST_PROJECT_DIR" > .lumber-hack/.lock/command/owner
  printf 'pid=999998 started=2026-04-28T00:00:00Z cwd=%s\n' "$TEST_PROJECT_DIR" > .lumber-hack/runs/001/.lock/owner

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet continue --json
  [ "$status" -eq 0 ]

  [[ "$(printf '%s\n' "$output" | jq -r '.status')" == "pipeline_complete" ]]
  [[ -f ".lumber-hack/runs/001/retry-cancel.json" ]]
  jq -e '.stale_count == 2 and .cancelled_count == 0' .lumber-hack/runs/001/retry-cancel.json > /dev/null
  [[ ! -f ".lumber-hack/.lock/command/owner" ]]
}

@test "retry rejects the removed run flag" {
  seed_ready_run

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" retry --run latest
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown option for retry: --run"* ]]
  [[ "$output" == *"lumberhack retry latest"* ]]
}

@test "retry --fix runs check repair before resuming" {
  seed_ready_run

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet retry --fix --json
  [ "$status" -eq 0 ]

  [[ -f ".lumber-hack/runs/001/retry-check-fix.json" ]]
  jq -e '.fix.fix_file | endswith("/fix.md")' .lumber-hack/runs/001/retry-check-fix.json > /dev/null
}

@test "retry auto-runs check repair for clear metadata corruption" {
  seed_ready_run
  rm .lumber-hack/runs/001/meta.json

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet retry --json
  [ "$status" -eq 0 ]

  [[ -f ".lumber-hack/runs/001/retry-check-fix.json" ]]
  jq -e '.status == "missing_meta"' .lumber-hack/runs/001/retry-check-fix.json > /dev/null
  [[ "$(printf '%s\n' "$output" | jq -r '.run_id')" == "001" ]]
}
