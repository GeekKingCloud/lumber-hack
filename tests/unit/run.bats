#!/usr/bin/env bats
# tests/unit/run.bats — tests for run.sh

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  MOCK_BIN_DIR=$(create_mock_coding_agent)
  _set_config_var "$CONFIG_FILE" "ADAPTER" "test_ticket_manager"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_SCAN" "30"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_ASSESS" "30"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_DELEGATE" "30"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_SLICE" "30"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_TICKETER" "90"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_REALIGN" "90"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_APPLY" "30"
  _set_config_var "$CONFIG_FILE" "PIPELINE_WRAPUP_TIMEOUT_SECONDS" "1"
}

teardown() {
  teardown_project
}

seed_ready_run() {
  create_run_fixture 001
  mkdir -p .lumberhack/runs/001/project-context
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project-context/analysis.md" .lumberhack/runs/001/project-context/analysis.md
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project-context/metadata.json" .lumberhack/runs/001/project-context/metadata.json
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumberhack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/scan_metadata.json" .lumberhack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumberhack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/disciplines-minimal.json" .lumberhack/runs/001/disciplines.json
}

@test "run --assume completes the full visible pipeline" {
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumberhack.sh" --quiet run --json --assume "Build test app"
  if [[ "$status" -ne 0 ]]; then
    find .lumberhack/runs/001/logs -maxdepth 1 -type f -print -exec tail -80 {} \; 2>/dev/null || true
  fi
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.status') == "pipeline_complete" ]]
  [[ $(echo "$output" | jq -r '.concept') == "Build test app" ]]
  [[ $(echo "$output" | jq -r '.executed_steps | join(",")') == "scan,assess,delegate,slice,ticketer,realign,apply" ]]
  [[ $(echo "$output" | jq -r '.skipped_steps | join(",")') == "" ]]
  [[ -f ".lumberhack/runs/001/project_context.md" ]]
  [[ -f ".lumberhack/runs/001/development_plan.md" ]]
  [[ -f ".lumberhack/runs/001/execution_memory.md" ]]
  [[ -f ".lumberhack/runs/001/disciplines.json" ]]
  [[ -f ".lumberhack/runs/001/slices.json" ]]
  [[ -f ".lumberhack/runs/001/slice-flags.json" ]]
  [[ -f ".lumberhack/runs/001/unapproved_tickets.json" ]]
  [[ -f ".lumberhack/runs/001/ticketer-flags.json" ]]
  [[ -f ".lumberhack/runs/001/tickets.json" ]]
  jq -e '.apply.status == "completed"' .lumberhack/runs/001/meta.json > /dev/null
  grep -q 'Requested Outcome.*Build test app' .lumberhack/runs/001/development_plan.md
}

@test "run stops after assess when human answers are still needed" {
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumberhack.sh" --quiet run --json "Build test app"
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.status') == "assessment_needs_answers" ]]
  [[ $(echo "$output" | jq -r '.executed_steps | join(",")') == "scan,assess" ]]
  [[ $(echo "$output" | jq -r '.skipped_steps | join(",")') == "delegate,slice,ticketer,realign,apply" ]]
  [[ -f ".lumberhack/runs/001/development_plan.md" ]]
  [[ ! -f ".lumberhack/runs/001/disciplines.json" ]]
}

@test "run --skip accepts comma and space separated stages after one flag" {
  seed_ready_run

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumberhack.sh" --quiet run --json --run latest --skip scan,assess delegate
  if [[ "$status" -ne 0 ]]; then
    find .lumberhack/runs/001/logs -type f -maxdepth 1 -print -exec tail -80 {} \; 2>/dev/null || true
  fi
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.status') == "pipeline_complete" ]]
  [[ $(echo "$output" | jq -r '.executed_steps | join(",")') == "slice,ticketer,realign,apply" ]]
  [[ $(echo "$output" | jq -r '.skipped_steps | join(",")') == "scan,assess,delegate" ]]
  [[ -f ".lumberhack/runs/001/slices.json" ]]
  [[ -f ".lumberhack/runs/001/unapproved_tickets.json" ]]
  [[ -f ".lumberhack/runs/001/tickets.json" ]]
  jq -e '.apply.status == "completed"' .lumberhack/runs/001/meta.json > /dev/null
}

@test "run rejects repeated --skip" {
  seed_ready_run

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumberhack.sh" run --run latest --skip scan --skip assess
  [ "$status" -eq 1 ]
  [[ "$output" == *"--skip may only be provided once"* ]]
}

@test "run validates skipped stage artifacts before continuing" {
  create_run_fixture 001
  mkdir -p .lumberhack/runs/001/project-context
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project-context/analysis.md" .lumberhack/runs/001/project-context/analysis.md
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project-context/metadata.json" .lumberhack/runs/001/project-context/metadata.json
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumberhack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/scan_metadata.json" .lumberhack/runs/001/

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumberhack.sh" run --run latest --skip scan,assess
  [ "$status" -eq 1 ]
  [[ "$output" == *"Missing development_plan.md"* ]]
  [[ "$output" == *"lumberhack assess --run 001"* ]]
}
