#!/usr/bin/env bats
# tests/unit/assess.bats — tests for assess.sh

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"

  # Create required input files from fixtures
  create_run_fixture 001
  seed_scan_artifacts 001
  create_mock_coding_agent

  export BATS_TEST_DIRNAME
}

teardown() {
  teardown_project
}

@test "assess creates development_plan.md file" {
  run bash "$LUMBERHACK_DIR/assess.sh" --quiet "Build test app"
  [ "$status" -eq 1 ]

  [[ -f ".lumberhack/runs/001/development_plan.md" ]]
  [[ -s ".lumberhack/runs/001/development_plan.md" ]]
  [[ ! -f ".lumberhack/runs/001/assessment-questions.md" ]]
  [[ ! -f ".lumberhack/runs/001/assessment-answers.json" ]]
}

@test "assess includes questions in output" {
  run bash "$LUMBERHACK_DIR/assess.sh" --quiet "Build test app"
  [ "$status" -eq 1 ]

  grep -q "^### Q1" .lumberhack/runs/001/development_plan.md
  grep -q "desktop runtime path" .lumberhack/runs/001/development_plan.md
  grep -q "Requested Outcome.*Build test app" .lumberhack/runs/001/development_plan.md
}

@test "assess updates meta.json" {
  run bash "$LUMBERHACK_DIR/assess.sh" --quiet "Build test app"
  [ "$status" -eq 1 ]

  [[ -f ".lumberhack/runs/001/meta.json" ]]
  jq -e '.status' .lumberhack/runs/001/meta.json > /dev/null
  jq -e '.concept == "Build test app"' .lumberhack/runs/001/meta.json > /dev/null
}

@test "assess works with --json flag" {
  run bash "$LUMBERHACK_DIR/lumberhack.sh" --quiet assess --json "Build test app"
  [ "$status" -eq 1 ]

  echo "$output" | jq -e '.run_id' > /dev/null
  echo "$output" | jq -e '.questions_unanswered != null' > /dev/null
}

@test "assess --answer records answers and appends follow-up questions" {
  run bash "$LUMBERHACK_DIR/assess.sh" --quiet "Build test app"
  [ "$status" -eq 1 ]

  cp "$BATS_TEST_DIRNAME/../fixtures/assessment_iterations/assessment/assessment-input-1.json" \
     .lumberhack/runs/001/answers.json

  run bash "$LUMBERHACK_DIR/assess.sh" --quiet --answer
  [ "$status" -eq 1 ]

  [[ ! -f ".lumberhack/runs/001/assessment-answers.json" ]]
  [[ ! -f ".lumberhack/runs/001/assessment-update-1.md" ]]
  grep -q "^\*\*Answer\*\*:" .lumberhack/runs/001/development_plan.md
  grep -q "## Open Questions (Iteration 2)" .lumberhack/runs/001/development_plan.md
  grep -q '^### Outcome$' .lumberhack/runs/001/development_plan.md
  run grep -q '## Clarifying Questions1\.' .lumberhack/runs/001/development_plan.md
  [ "$status" -eq 1 ]
  jq -e '.iteration == 2' .lumberhack/runs/001/meta.json > /dev/null
}

@test "assess --assume auto-answers follow-up questions until the plan validates" {
  run bash "$LUMBERHACK_DIR/assess.sh" --quiet --assume
  [ "$status" -eq 0 ]

  [[ -f ".lumberhack/runs/001/development_plan.md" ]]
  grep -q '^\*\*Answer\*\*: Assumed answer for question 1$' .lumberhack/runs/001/development_plan.md
  grep -q '^\*\*Answer\*\*: Assumed answer for question 2$' .lumberhack/runs/001/development_plan.md
  grep -q '^\*\*Answer\*\*: Assumed answer for question 3$' .lumberhack/runs/001/development_plan.md
  grep -q '^## Iteration Review (1/3)$' .lumberhack/runs/001/development_plan.md
  grep -q '^## Iteration Review (2/3)$' .lumberhack/runs/001/development_plan.md
  jq -e '.iteration == 2' .lumberhack/runs/001/meta.json > /dev/null
  jq -e '.status == "validated"' .lumberhack/runs/001/meta.json > /dev/null
}

@test "assess --assume passes the assess stage timeout to the coding agent" {
  timeout_log="$TEST_PROJECT_DIR/assess-timeout.log"
  stage_log="$TEST_PROJECT_DIR/assess-stage.log"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_ASSESS" "321"

  run env \
    CODING_AGENT_RUN_TIMEOUT_LOG="$timeout_log" \
    CODING_AGENT_RUN_STAGE_LOG="$stage_log" \
    bash "$LUMBERHACK_DIR/assess.sh" --quiet --assume
  [ "$status" -eq 0 ]

  [[ "$(sort -u "$timeout_log")" == "321" ]]
  [[ "$(sort -u "$stage_log")" == "assess" ]]
}

@test "assess supports --run latest" {
  create_run_fixture 002
  seed_scan_artifacts 002

  run bash "$LUMBERHACK_DIR/assess.sh" --quiet --run latest "Build latest app"
  [ "$status" -eq 1 ]

  [[ -f ".lumberhack/runs/002/development_plan.md" ]]
  [[ ! -f ".lumberhack/runs/001/development_plan.md" ]]
}

@test "assess supports --run 001" {
  create_run_fixture 002
  seed_scan_artifacts 002

  run bash "$LUMBERHACK_DIR/assess.sh" --quiet --run 001 "Build selected app"
  [ "$status" -eq 1 ]

  [[ -f ".lumberhack/runs/001/development_plan.md" ]]
  [[ ! -f ".lumberhack/runs/002/development_plan.md" ]]
}
