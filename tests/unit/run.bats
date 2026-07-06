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
  jq '.status = "delegation_complete" | .discipline_count = 1' .lumber-hack/runs/001/meta.json > .lumber-hack/runs/001/meta.tmp
  mv .lumber-hack/runs/001/meta.tmp .lumber-hack/runs/001/meta.json
}

seed_ticket_complete_run() {
  seed_ready_run
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slice-flags.json" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slice-flags.md" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/unapproved_tickets.json" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/ticket-flags.json" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/ticket-flags.md" .lumber-hack/runs/001/
  jq -n --slurpfile slices .lumber-hack/runs/001/slices.json \
    '$slices[0] | to_entries | map({id:(.key + 1), discipline:.value.discipline, slice:.value.slice})' \
    > .lumber-hack/runs/001/ticket-sources.json
  jq '.status = "ticket_complete" | .ticket_count = 10' .lumber-hack/runs/001/meta.json > .lumber-hack/runs/001/meta.tmp
  mv .lumber-hack/runs/001/meta.tmp .lumber-hack/runs/001/meta.json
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

@test "resume latest applies saved assessment answers without planning past unanswered questions" {
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet run --json "Build test app"
  [ "$status" -eq 0 ]
  [[ $(echo "$output" | jq -r '.status') == "assessment_needs_answers" ]]

  cat > .lumber-hack/runs/001/answers.json <<'JSON'
{
  "answers": {
    "1": {
      "question": "Which desktop runtime path should the MVP optimize first for the TrackShift editing flow?",
      "answer": "Use the simplest Windows-local desktop runtime first."
    }
  }
}
JSON

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet resume --json latest
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.status') == "assessment_needs_answers" ]]
  [[ $(echo "$output" | jq -r '.executed_steps | join(",")') == "assess" ]]
  [[ $(echo "$output" | jq -r '.skipped_steps | join(",")') == "scan,delegate,slice,ticket,realign,apply" ]]
  grep -q '^\*\*Answer\*\*: Use the simplest Windows-local desktop runtime first\.$' .lumber-hack/runs/001/development_plan.md
  awk '/^### Q2$/{flag=1; next} /^### Q3$/{flag=0} flag' .lumber-hack/runs/001/development_plan.md |
    grep -q '^\*\*Status\*\*: unanswered$'
  [[ ! -f ".lumber-hack/runs/001/disciplines.json" ]]
}

@test "resume latest fails loudly when saved assessment answers are malformed" {
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet run --json "Build test app"
  [ "$status" -eq 0 ]
  [[ $(echo "$output" | jq -r '.status') == "assessment_needs_answers" ]]

  printf '{not-json\n' > .lumber-hack/runs/001/answers.json

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet resume --json latest
  [ "$status" -eq 1 ]
  [[ "$output" == *"answers.json is not valid assessment answer JSON"* ]]
  [[ ! -f ".lumber-hack/runs/001/disciplines.json" ]]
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

@test "resume latest resumes a scan-complete run with assessment source material" {
  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/001/
  jq '.status = "scan_complete" | .concept = "Build sourced app"' .lumber-hack/runs/001/meta.json > .lumber-hack/runs/001/meta.tmp
  mv .lumber-hack/runs/001/meta.tmp .lumber-hack/runs/001/meta.json
  mkdir -p designs
  printf '# Target UX\n\nUse a source-driven review queue.\n' > designs/target.md

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet resume --json latest --assess-from designs
  if [[ "$status" -ne 0 ]]; then
    find .lumber-hack/runs/001/logs -maxdepth 1 -type f -print -exec tail -80 {} \; 2>/dev/null || true
  fi
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.status') == "assessment_needs_answers" ]]
  jq -e '.assessment.source_material.status == "complete" and .assessment.source_material.count == 1' .lumber-hack/runs/001/meta.json > /dev/null
  grep -q "Future-State Source Material" .lumber-hack/runs/001/spec/source_context.md
  jq -e 'map(select(.summary == "Test future-state material")) | length == 1' .lumber-hack/runs/001/spec/references.json > /dev/null
}

@test "run rejects scan sources when scan will not execute" {
  seed_ready_run

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" resume latest --scan-from docs
  [ "$status" -eq 1 ]
  [[ "$output" == *"--scan-from can only be used when run will execute scan"* ]]
}

@test "run rejects assess sources when assess is skipped" {
  seed_ready_run

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" resume latest --skip scan,assess --assess-from designs
  [ "$status" -eq 1 ]
  [[ "$output" == *"--assess-from can only be used when run will execute assess"* ]]
}

@test "run rejects the removed run flag" {
  seed_ready_run

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" run --run latest
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown option for run: --run"* ]]
  [[ "$output" == *"lumberhack resume latest"* ]]
}

@test "run latest positional selector is rejected with resume guidance" {
  seed_ready_run

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet run --json latest
  [ "$status" -eq 1 ]

  [[ "$output" == *"Run ids are resumed with lumberhack resume [latest|RUN_ID]"* ]]
  [[ "$output" == *"Use lumberhack run to start a fresh run."* ]]
}

@test "run numeric positional selector is rejected with resume guidance" {
  seed_ready_run

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet run --json 1
  [ "$status" -eq 1 ]

  [[ "$output" == *"Run ids are resumed with lumberhack resume [latest|RUN_ID]"* ]]
  [[ "$output" == *"Use lumberhack run to start a fresh run."* ]]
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

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet resume --json latest --skip scan,assess delegate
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

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" resume latest --skip scan,assess,delegate,slice,ticket --json
  [ "$status" -eq 1 ]
  [[ "$output" == *"Missing unapproved_tickets.json"* ]]
  [[ "$output" == *"Run: lumberhack ticket"* ]]
  [[ "$output" != *"Unknown stage for --skip: ticket"* ]]
}

@test "run rejects repeated --skip" {
  seed_ready_run

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" resume latest --skip scan --skip assess
  [ "$status" -eq 1 ]
  [[ "$output" == *"--skip may only be provided once"* ]]
}

@test "run validates skipped stage artifacts before continuing" {
  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/001/

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" resume latest --skip scan,assess
  [ "$status" -eq 1 ]
  [[ "$output" == *"Missing development_plan.md"* ]]
  [[ "$output" == *"lumberhack assess --run 001"* ]]
}

@test "resume latest resumes from existing validated artifacts without regenerating assessment" {
  seed_ready_run
  original_plan_checksum=$(sha256sum .lumber-hack/runs/001/development_plan.md | awk '{print $1}')

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet resume --json latest
  if [[ "$status" -ne 0 ]]; then
    find .lumber-hack/runs/001/logs -type f -maxdepth 1 -print -exec tail -80 {} \; 2>/dev/null || true
  fi
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.status') == "pipeline_complete" ]]
  [[ $(echo "$output" | jq -r '.executed_steps | join(",")') == "slice,ticket,realign,apply" ]]
  [[ $(echo "$output" | jq -r '.skipped_steps | join(",")') == "scan,assess,delegate" ]]
  [[ "$(sha256sum .lumber-hack/runs/001/development_plan.md | awk '{print $1}')" == "$original_plan_checksum" ]]
}

@test "resume latest reruns delegate when disciplines exist without completion metadata" {
  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumber-hack/runs/001/
  cat > .lumber-hack/runs/001/disciplines.json <<'JSON'
[
  {
    "discipline": "Architecture",
    "context": "Stale valid delegate output that was not marked complete."
  }
]
JSON
  jq '.status = "validated" | .discipline_count = 1' .lumber-hack/runs/001/meta.json > .lumber-hack/runs/001/meta.tmp
  mv .lumber-hack/runs/001/meta.tmp .lumber-hack/runs/001/meta.json

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet resume --json latest
  if [[ "$status" -ne 0 ]]; then
    find .lumber-hack/runs/001/logs -type f -maxdepth 1 -print -exec tail -80 {} \; 2>/dev/null || true
  fi
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.executed_steps | join(",")') == "delegate,slice,ticket,realign,apply" ]]
  [[ $(echo "$output" | jq -r '.skipped_steps | join(",")') == "scan,assess" ]]
  jq -e '.status == "adapter_apply_complete" and .discipline_count == 1' .lumber-hack/runs/001/meta.json > /dev/null
  ! grep -q 'Stale valid delegate output' .lumber-hack/runs/001/disciplines.json
}

@test "resume latest reruns realign when final tickets exist without completion metadata" {
  seed_ticket_complete_run
  cat > .lumber-hack/runs/001/tickets.json <<'JSON'
[
  {
    "id": 99,
    "title": "Stale Final Ticket",
    "description": "## Project Context\nStale artifact.\n\n## Ticket Context\nThis ticket should be replaced because realign never completed.\n\n## Acceptance Criteria\n- This stale artifact is not reused.\n\n## Local Verification\n- Confirm the stale artifact is gone.",
    "disciplines": ["Architecture"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": []
  }
]
JSON

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet resume --json latest
  if [[ "$status" -ne 0 ]]; then
    find .lumber-hack/runs/001/logs -type f -maxdepth 1 -print -exec tail -80 {} \; 2>/dev/null || true
  fi
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.executed_steps | join(",")') == "realign,apply" ]]
  [[ $(echo "$output" | jq -r '.skipped_steps | join(",")') == "scan,assess,delegate,slice,ticket" ]]
  jq -e '.status == "adapter_apply_complete"' .lumber-hack/runs/001/meta.json > /dev/null
  ! grep -q 'Stale Final Ticket' .lumber-hack/runs/001/tickets.json
}

@test "resume latest reruns apply when final tickets exist without apply metadata" {
  seed_ticket_complete_run
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-approved.json" .lumber-hack/runs/001/tickets.json
  jq '.status = "realign_complete" | .realign = {status:"completed"} | del(.apply)' .lumber-hack/runs/001/meta.json > .lumber-hack/runs/001/meta.tmp
  mv .lumber-hack/runs/001/meta.tmp .lumber-hack/runs/001/meta.json

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet resume --json latest
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.executed_steps | join(",")') == "apply" ]]
  [[ $(echo "$output" | jq -r '.skipped_steps | join(",")') == "scan,assess,delegate,slice,ticket,realign" ]]
  jq -e '.status == "adapter_apply_complete" and .apply.status == "completed"' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "resume latest resumes partial slicing without duplicating covered disciplines" {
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

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet resume --json latest
  if [[ "$status" -ne 0 ]]; then
    find .lumber-hack/runs/001/logs -type f -maxdepth 1 -print -exec tail -80 {} \; 2>/dev/null || true
  fi
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.executed_steps | join(",")') == "slice,ticket,realign,apply" ]]
  jq -e '[.[] | select(.discipline == "Architecture")] | length == 1' .lumber-hack/runs/001/slices.json > /dev/null
}
