#!/usr/bin/env bats
# tests/unit/run.bats — tests for run.sh

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  MOCK_BIN_DIR=$(create_mock_coding_agent)
  _set_config_var "$CONFIG_FILE" "ADAPTER" "test_ticket_manager"
  _set_config_var "$CONFIG_FILE" "LUMBERHACK_LLM_TIMEOUT" "2"
  _set_config_var "$CONFIG_FILE" "LUMBERHACK_ASSESS_MAX_ROUNDS" "8"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_SCAN" "30"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_ASSESS" "30"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_DELEGATE" "30"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_SLICE" "30"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_TICKET" "90"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_REALIGN" "90"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_APPLY" "30"
  _set_config_var "$CONFIG_FILE" "PIPELINE_WRAPUP_TIMEOUT_SECONDS" "1"

  source "$LUMBERHACK_DIR/funcs/llm.sh"

  _llm_call() {
    local system_prompt="$1"
    local user_prompt="$2"

    if [[ "$user_prompt" == *"# New Answers from Agent"* ]]; then
      if [[ "${RUN_ASSESS_BUDGET_FOLLOWUP:-0}" == "1" ]]; then
        cat "$BATS_TEST_DIRNAME/../fixtures/assessment_iterations/assessment/assessment-update-1.md"
        return 0
      fi
      cat <<'EOF'
VALIDATED

## Risks & Unknowns

- No additional blocking unknowns remain for the first MVP.

## Scope & Timeline

- Keep the queue focused on the earliest runnable local workflow.

## Technical Requirements

- Preserve the settled local MVP defaults.

## Business Requirements

- Deliver the primary user journey cleanly.
EOF
      return 0
    fi

    if [[ "$system_prompt" == *"discipline-based epic briefs"* ]]; then
      cat "$BATS_TEST_DIRNAME/../fixtures/ai_responses/disciplines-minimal.json"
      return 0
    fi

    if [[ "$system_prompt" == *"dependency-ordered implementation slices"* ]]; then
      case "$user_prompt" in
        *"# Discipline: Architecture"*)
          jq -nc \
            --argjson slices "$(jq -c '[map(select(.discipline == "Architecture"))[0]]' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json")" \
            '{slices: $slices, flags: []}'
          ;;
        *"# Discipline: Core"*)
          jq -nc \
            --argjson slices "$(jq -c 'map(select(.discipline == "Core"))' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json")" \
            '{slices: $slices, flags: []}'
          ;;
        *"# Discipline: Frontend"*)
          jq -nc \
            --argjson slices "$(jq -c 'map(select(.discipline == "Frontend"))' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json")" \
            '{slices: $slices, flags: []}'
          ;;
        *)
          return 1
          ;;
      esac
      return 0
    fi

    if [[ "$user_prompt" == *"# Slice"* ]]; then
      case "$user_prompt" in
        *"Bootstrap Windows Desktop Shell"*) jq -c '{ticket: (.[] | select(.title == "Bootstrap Windows Desktop Shell")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *"Create Edit Session Model"*) jq -c '{ticket: (.[] | select(.title == "Create Edit Session Model")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *"Implement Media Import and Track Discovery"*) jq -c '{ticket: (.[] | select(.title == "Implement Media Import and Track Discovery")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *"Build Timeline and Waveform Representation"*) jq -c '{ticket: (.[] | select(.title == "Build Timeline and Waveform Representation")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *"Apply Point-Based Gain Envelopes for Preview"*) jq -c '{ticket: (.[] | select(.title == "Apply Point-Based Gain Envelopes for Preview")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *"Implement Corrected Video Render Pipeline"*) jq -c '{ticket: (.[] | select(.title == "Implement Corrected Video Render Pipeline")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *"Build Video Open Workflow"*) jq -c '{ticket: (.[] | select(.title == "Build Video Open Workflow")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *"Render Track Timeline View"*) jq -c '{ticket: (.[] | select(.title == "Render Track Timeline View")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *"Add Volume Control Point Editing"*) jq -c '{ticket: (.[] | select(.title == "Add Volume Control Point Editing")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *"Wire Preview and Export Controls"*) jq -c '{ticket: (.[] | select(.title == "Wire Preview and Export Controls")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *) return 1 ;;
      esac
      return 0
    fi

    if [[ "${RUN_ASSESS_INITIAL_NEEDS_DECISION:-0}" == "1" ]]; then
      cat <<'EOF'
## Risks & Unknowns

- The model did not validate and did not return parseable questions.
EOF
      return 0
    fi

    cat "$BATS_TEST_DIRNAME/../fixtures/assessment_iterations/assessment/assessment-initial.md"
  }
  _llm_stream() {
    _llm_call "$@"
  }
  export -f _llm_call
  export -f _llm_stream
  export -f _llm_extract_json
  export BATS_TEST_DIRNAME
  export _LLM_SH_LOADED=1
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
