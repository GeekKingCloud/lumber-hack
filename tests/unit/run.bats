#!/usr/bin/env bats
# tests/unit/run.bats — tests for run.sh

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
  _set_config_var "$CONFIG_FILE" "PIPELINE_WRAPUP_TIMEOUT_SECONDS" "1"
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

@test "run --assume completes the full visible pipeline" {
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet run --json --assume "Build test app"
  if [[ "$status" -ne 0 ]]; then
    find .lumber-hack/runs/001/logs -maxdepth 1 -type f -print -exec tail -80 {} \; 2>/dev/null || true
  fi
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.status') == "pipeline_complete" ]]
  [[ $(echo "$output" | jq -r '.concept') == "Build test app" ]]
  [[ $(echo "$output" | jq -r '.executed_steps | join(",")') == "scan,assess,delegate,slice,ticket,realign,apply" ]]
  [[ $(echo "$output" | jq -r '.skipped_steps | join(",")') == "" ]]
  [[ -f ".lumber-hack/runs/001/project_context.md" ]]
  [[ -f ".lumber-hack/runs/001/development_plan.md" ]]
  [[ -f ".lumber-hack/runs/001/execution_memory.md" ]]
  [[ -f ".lumber-hack/runs/001/disciplines.json" ]]
  [[ -f ".lumber-hack/runs/001/slices.json" ]]
  [[ -f ".lumber-hack/runs/001/slice-flags.json" ]]
  [[ -f ".lumber-hack/runs/001/unapproved_tickets.json" ]]
  [[ -f ".lumber-hack/runs/001/ticket-flags.json" ]]
  [[ -f ".lumber-hack/runs/001/tickets.json" ]]
  jq -e '.apply.status == "completed"' .lumber-hack/runs/001/meta.json > /dev/null
  grep -q 'Requested Outcome.*Build test app' .lumber-hack/runs/001/development_plan.md
}

@test "run stops after assess when human answers are still needed" {
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet run --json "Build test app"
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.status') == "assessment_needs_answers" ]]
  [[ $(echo "$output" | jq -r '.executed_steps | join(",")') == "scan,assess" ]]
  [[ $(echo "$output" | jq -r '.skipped_steps | join(",")') == "delegate,slice,ticket,realign,apply" ]]
  [[ -f ".lumber-hack/runs/001/development_plan.md" ]]
  [[ ! -f ".lumber-hack/runs/001/disciplines.json" ]]
}

@test "run non-interactive without a concept errors before scan creates a run" {
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet run --json
  [ "$status" -eq 1 ]

  [[ "$output" == *"run needs a concept for assessment in non-interactive mode"* ]]
  [[ -z "$(find .lumber-hack/runs -mindepth 1 -maxdepth 1 -type d 2>/dev/null)" ]]
}

@test "run json output escapes free-form concepts" {
  concept='Build "quoted" app \ path'

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet run --json "$concept"
  [ "$status" -eq 0 ]

  printf '%s\n' "$output" | jq -e --arg concept "$concept" '.concept == $concept' > /dev/null
}

@test "run passes scan and assess source paths to the right stages" {
  mkdir -p docs designs
  printf '# Current Architecture\n\nUse local files.\n' > docs/current.md
  printf '# Target UX\n\nUse a review queue.\n' > designs/target.md

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet run --json --scan-from docs --assess-from designs "Build sourced app"
  if [[ "$status" -ne 0 ]]; then
    find .lumber-hack/runs/001/logs -maxdepth 1 -type f -print -exec tail -80 {} \; 2>/dev/null || true
  fi
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.status') == "assessment_needs_answers" ]]
  jq -e 'length == 1' .lumber-hack/runs/001/project-context/references.json > /dev/null
  jq -e 'map(select(.summary == "Test future-state material")) | length == 1' .lumber-hack/runs/001/spec/references.json > /dev/null
  jq -e 'map(select(.summary == "Test research source")) | length == 1' .lumber-hack/runs/001/spec/references.json > /dev/null
  grep -q "Future-State Source Material" .lumber-hack/runs/001/spec/source_context.md
}

@test "run rejects scan sources when scan will not execute" {
  seed_ready_run

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" run --run latest --scan-from docs "Build test app"
  [ "$status" -eq 1 ]
  [[ "$output" == *"--scan-from can only be used when run will execute scan"* ]]
}

@test "run rejects assess sources when assess is skipped" {
  seed_ready_run

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" run --run latest --skip scan,assess --assess-from designs
  [ "$status" -eq 1 ]
  [[ "$output" == *"--assess-from can only be used when run will execute assess"* ]]
}

@test "run stops after assess when the assessment budget is reached" {
  _set_config_var "$CONFIG_FILE" "LUMBERHACK_ASSESS_MAX_ROUNDS" "1"

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" RUN_ASSESS_BUDGET_FOLLOWUP=1 bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet run --json --assume "Build test app"
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.status') == "assessment_budget_reached" ]]
  [[ $(echo "$output" | jq -r '.executed_steps | join(",")') == "scan,assess" ]]
  [[ $(echo "$output" | jq -r '.skipped_steps | join(",")') == "delegate,slice,ticket,realign,apply" ]]
  [[ ! -f ".lumber-hack/runs/001/disciplines.json" ]]
  jq -e '.status == "assessment_budget_reached"' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "run stops cleanly when assessment needs a decision" {
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" RUN_ASSESS_INITIAL_NEEDS_DECISION=1 bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet run --json "Build unclear app"
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.status') == "assessment_needs_decision" ]]
  [[ $(echo "$output" | jq -r '.executed_steps | join(",")') == "scan,assess" ]]
  [[ $(echo "$output" | jq -r '.skipped_steps | join(",")') == "delegate,slice,ticket,realign,apply" ]]
  [[ ! -f ".lumber-hack/runs/001/disciplines.json" ]]
}

@test "run --skip accepts comma and space separated stages after one flag" {
  seed_ready_run

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet run --json --run latest --skip scan,assess delegate
  if [[ "$status" -ne 0 ]]; then
    find .lumber-hack/runs/001/logs -type f -maxdepth 1 -print -exec tail -80 {} \; 2>/dev/null || true
  fi
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.status') == "pipeline_complete" ]]
  [[ $(echo "$output" | jq -r '.executed_steps | join(",")') == "slice,ticket,realign,apply" ]]
  [[ $(echo "$output" | jq -r '.skipped_steps | join(",")') == "scan,assess,delegate" ]]
  [[ -f ".lumber-hack/runs/001/slices.json" ]]
  [[ -f ".lumber-hack/runs/001/unapproved_tickets.json" ]]
  [[ -f ".lumber-hack/runs/001/tickets.json" ]]
  jq -e '.apply.status == "completed"' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "run --skip accepts ticket as the canonical ticket-generation stage name" {
  seed_ready_run
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slice-flags.json" .lumber-hack/runs/001/

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" run --run latest --skip scan,assess,delegate,slice,ticket --json
  [ "$status" -eq 1 ]
  [[ "$output" == *"Missing unapproved_tickets.json"* ]]
  [[ "$output" == *"Run: lumberhack ticket"* ]]
  [[ "$output" != *"Unknown stage for --skip: ticket"* ]]
}

@test "run rejects repeated --skip" {
  seed_ready_run

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" run --run latest --skip scan --skip assess
  [ "$status" -eq 1 ]
  [[ "$output" == *"--skip may only be provided once"* ]]
}

@test "run validates skipped stage artifacts before continuing" {
  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/001/

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" run --run latest --skip scan,assess
  [ "$status" -eq 1 ]
  [[ "$output" == *"Missing development_plan.md"* ]]
  [[ "$output" == *"lumberhack assess --run 001"* ]]
}

@test "run --run latest resumes from existing validated artifacts without regenerating assessment" {
  seed_ready_run
  original_plan_checksum=$(sha256sum .lumber-hack/runs/001/development_plan.md | awk '{print $1}')

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet run --json --run latest
  if [[ "$status" -ne 0 ]]; then
    find .lumber-hack/runs/001/logs -type f -maxdepth 1 -print -exec tail -80 {} \; 2>/dev/null || true
  fi
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.status') == "pipeline_complete" ]]
  [[ $(echo "$output" | jq -r '.executed_steps | join(",")') == "slice,ticket,realign,apply" ]]
  [[ $(echo "$output" | jq -r '.skipped_steps | join(",")') == "scan,assess,delegate" ]]
  [[ "$(sha256sum .lumber-hack/runs/001/development_plan.md | awk '{print $1}')" == "$original_plan_checksum" ]]
}

@test "run --run latest resumes partial slicing without duplicating covered disciplines" {
  seed_ready_run
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/disciplines.json" .lumber-hack/runs/001/disciplines.json
  cat > .lumber-hack/runs/001/slices.json <<'EOF'
[
  {
    "discipline": "Architecture",
    "slice": "Bootstrap Windows Desktop Shell",
    "context": "Existing architecture slice coverage should be reused on resume."
  }
]
EOF
  cat > .lumber-hack/runs/001/slice-flags.json <<'EOF'
[
  {
    "discipline": "Architecture",
    "slice": "Bootstrap Windows Desktop Shell",
    "flags": []
  }
]
EOF
  printf '# Slice Flags\n' > .lumber-hack/runs/001/slice-flags.md

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet run --json --run latest
  if [[ "$status" -ne 0 ]]; then
    find .lumber-hack/runs/001/logs -type f -maxdepth 1 -print -exec tail -80 {} \; 2>/dev/null || true
  fi
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.executed_steps | join(",")') == "slice,ticket,realign,apply" ]]
  jq -e '[.[] | select(.discipline == "Architecture")] | length == 1' .lumber-hack/runs/001/slices.json > /dev/null
}
