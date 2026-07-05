#!/usr/bin/env bats
# tests/unit/assess.bats — tests for assess.sh

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"

  # Create required input files from fixtures
  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/001/

  _coding_agent_run() {
    if [[ -n "${CODING_AGENT_RUN_TIMEOUT_LOG:-}" ]]; then
      printf '%s\n' "${4:-}" > "$CODING_AGENT_RUN_TIMEOUT_LOG"
    fi
    if [[ -n "${CODING_AGENT_RUN_STAGE_LOG:-}" ]]; then
      printf '%s\n' "${5:-}" > "$CODING_AGENT_RUN_STAGE_LOG"
    fi
    if [[ "$3" == *"Task kind: assess_generation"* ]]; then
      if [[ "${ASSESS_INITIAL_NEEDS_DECISION:-0}" == "1" ]]; then
        cat <<'EOF'
## Risks & Unknowns

- The coding agent did not validate and did not return parseable questions.
EOF
        return 0
      fi
      cat "$BATS_TEST_DIRNAME/../fixtures/assessment_iterations/assessment/assessment-initial.md"
      return 0
    fi
    if [[ "$3" == *"Task kind: assess_validation"* ]]; then
      local request_file
      local run_dir
      local validation_count_file
      local validation_count=0
      local validation_followups="${ASSESS_VALIDATION_FOLLOWUPS_BEFORE_VALIDATED:-1}"
      request_file=$(printf '%s\n' "$3" | sed -n 's/^- Request JSON: `\(.*\)`$/\1/p' | head -n 1)
      run_dir="$RUN_DIR"
      if [[ -n "$request_file" && -f "$request_file" ]]; then
        run_dir=$(jq -r '.run_dir' "$request_file")
      fi
      validation_count_file="${run_dir}/.assessment-validation-count"
      if [[ -f "$validation_count_file" ]]; then
        validation_count=$(cat "$validation_count_file")
      fi
      validation_count=$((validation_count + 1))
      printf '%s' "$validation_count" > "$validation_count_file"
      if [[ "${ASSESS_VALIDATION_NOT_VALIDATED_PROSE:-0}" == "1" ]]; then
        cat <<'EOF'
## Risks & Unknowns

- This is not validated yet because the first runnable workflow is unclear.
EOF
        return 0
      fi
      if [[ "$validation_count" -le "$validation_followups" ]]; then
        cat "$BATS_TEST_DIRNAME/../fixtures/assessment_iterations/assessment/assessment-update-1.md"
      else
        cat <<'EOF'
VALIDATED

## Risks & Unknowns

- No additional blocking unknowns remain for the first MVP.

## Scope & Timeline

- The queue can stay focused on the local first-run workflow.

## Technical Requirements

- Keep the implementation local, Windows-first, and FFmpeg-backed.

## Business Requirements

- Deliver a simple workflow for opening, editing, previewing, and exporting a corrected video.
EOF
      fi
      return 0
    fi
    if [[ "$3" == *"Task kind: assess_source_context"* ]]; then
      request_file=$(printf '%s\n' "$3" | sed -n 's/^- Request JSON: `\(.*\)`$/\1/p' | head -n 1)
      refs_json='[]'
      if [[ -n "$request_file" && -f "$request_file" ]]; then
        refs_json=$(jq '[.source_paths[]? | {label:"Test future-state source", kind:"document", summary:"Test future-state material", source_path:.}]' "$request_file")
      fi
      jq -n --argjson refs "$refs_json" '{
        ok: true,
        summary_markdown: "# Future-State Source Material\n\n- Test future-state material for assessment.",
        references: $refs
      }'
      return 0
    fi
    if [[ "$3" == *"Task kind: assess_research_context"* ]]; then
      if [[ "${CODING_AGENT_RESEARCH_INVALID_JSON:-0}" == "1" ]]; then
        printf '%s\n' "not-json"
        return 0
      fi
      if [[ -n "${CODING_AGENT_RESEARCH_COUNT_FILE:-}" ]]; then
        research_count=0
        [[ -f "$CODING_AGENT_RESEARCH_COUNT_FILE" ]] && research_count=$(cat "$CODING_AGENT_RESEARCH_COUNT_FILE")
        research_count=$((research_count + 1))
        printf '%s' "$research_count" > "$CODING_AGENT_RESEARCH_COUNT_FILE"
      fi
      jq -n '{
        ok: true,
        summary_markdown: "# Named-Reference Research Context\n\n- Test research context for assessment.",
        references: [{"source_path":"https://example.test/research","summary":"Test research source"}]
      }'
      return 0
    fi
    printf '%s\n' "$3" | awk '
      /^### Q[0-9]+$/ {
        q=$0
        sub(/^### Q/, "", q)
        print q
      }
    ' | jq -Rn '
      reduce inputs as $q (
        {answers: {}};
        if $q == "" then
          .
        else
          .answers[$q] = ("Assumed answer for question " + $q)
        end
      )
    '
  }
  _coding_agent_require_available() {
    return 0
  }
  _coding_agent_prompt_header() {
    printf 'Task kind: %s\n\n' "$1"
  }
  export -f _coding_agent_run
  export -f _coding_agent_require_available
  export -f _coding_agent_prompt_header
  export BATS_TEST_DIRNAME
  export _CODING_AGENT_SH_LOADED=1
}

teardown() {
  teardown_project
}

@test "assess creates development_plan.md file" {
  run bash "$LUMBERHACK_DIR/assess.sh" --quiet "Build test app"
  [ "$status" -eq 1 ]

  [[ -f ".lumber-hack/runs/001/development_plan.md" ]]
  [[ -s ".lumber-hack/runs/001/development_plan.md" ]]
  [[ ! -f ".lumber-hack/runs/001/assessment-questions.md" ]]
  [[ ! -f ".lumber-hack/runs/001/assessment-answers.json" ]]
}

@test "assess includes questions in output" {
  run bash "$LUMBERHACK_DIR/assess.sh" --quiet "Build test app"
  [ "$status" -eq 1 ]

  grep -q "^### Q1" .lumber-hack/runs/001/development_plan.md
  grep -q "desktop runtime path" .lumber-hack/runs/001/development_plan.md
  grep -q "Requested Outcome.*Build test app" .lumber-hack/runs/001/development_plan.md
}

@test "assess writes named-reference research context before initial questions" {
  run bash "$LUMBERHACK_DIR/assess.sh" --quiet "Build a game like Minecraft"
  [ "$status" -eq 1 ]

  [[ -f ".lumber-hack/runs/001/spec/research_context_request.json" ]]
  [[ -f ".lumber-hack/runs/001/spec/research_context.json" ]]
  [[ -f ".lumber-hack/runs/001/spec/research_context.md" ]]
  grep -q "Named-Reference Research Context" ".lumber-hack/runs/001/spec/research_context.md"
  jq -e '.task == "assess_research_context" and .concept == "Build a game like Minecraft"' ".lumber-hack/runs/001/spec/research_context_request.json" > /dev/null
  jq -e 'map(select(.source_path == "https://example.test/research")) | length == 1' ".lumber-hack/runs/001/spec/references.json" > /dev/null
}

@test "assess fails clearly when named-reference research returns invalid JSON" {
  run env CODING_AGENT_RESEARCH_INVALID_JSON=1 bash "$LUMBERHACK_DIR/assess.sh" --quiet "Build a game like Minecraft"
  [ "$status" -eq 1 ]

  [[ -f ".lumber-hack/runs/001/spec/research_context.json" ]]
  jq -e '.ok == false and .error == "Assessment research context task returned invalid output JSON."' \
    ".lumber-hack/runs/001/spec/research_context.json" > /dev/null
  [[ "$output" == *"Assessment research failed: Assessment research context task returned invalid output JSON."* ]]
  [[ ! -f ".lumber-hack/runs/001/spec/research_context.md" ]]
}

@test "assess updates meta.json" {
  run bash "$LUMBERHACK_DIR/assess.sh" --quiet "Build test app"
  [ "$status" -eq 1 ]

  [[ -f ".lumber-hack/runs/001/meta.json" ]]
  jq -e '.status' .lumber-hack/runs/001/meta.json > /dev/null
  jq -e '.concept == "Build test app"' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "assess works with --json flag" {
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet assess --json "Build test app"
  [ "$status" -eq 1 ]

  echo "$output" | jq -e '.run_id' > /dev/null
  echo "$output" | jq -e '.questions_unanswered != null' > /dev/null
  echo "$output" | jq -e '.round_budget == 8 and (has("max_iterations") | not)' > /dev/null
}

@test "assess human output does not imply a fixed interview round count" {
  run bash "$LUMBERHACK_DIR/assess.sh" "Build test app"
  [ "$status" -eq 1 ]

  [[ "$output" == *"Generating assessment (interview round 1)"* ]]
  [[ "$output" == *"Interview round: 1"* ]]
  [[ "$output" != *"round 1/8"* ]]
  [[ "$output" != *"Round: 1/8"* ]]
}

@test "assess exits nonzero when initial output needs a decision" {
  run env ASSESS_INITIAL_NEEDS_DECISION=1 bash "$LUMBERHACK_DIR/assess.sh" --quiet "Build unclear app"
  [ "$status" -eq 1 ]

  grep -q '^- \*\*Status\*\*: assessment_needs_decision$' .lumber-hack/runs/001/development_plan.md
  jq -e '.status == "assessment_needs_decision"' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "assess --answer records answers and appends follow-up questions" {
  run bash "$LUMBERHACK_DIR/assess.sh" --quiet "Build test app"
  [ "$status" -eq 1 ]

  cp "$BATS_TEST_DIRNAME/../fixtures/assessment_iterations/assessment/assessment-input-1.json" \
     .lumber-hack/runs/001/answers.json

  run bash "$LUMBERHACK_DIR/assess.sh" --quiet --answer
  [ "$status" -eq 1 ]

  [[ ! -f ".lumber-hack/runs/001/assessment-answers.json" ]]
  [[ ! -f ".lumber-hack/runs/001/assessment-update-1.md" ]]
  grep -q "^\*\*Answer\*\*:" .lumber-hack/runs/001/development_plan.md
  grep -q "## Open Questions (Iteration 2)" .lumber-hack/runs/001/development_plan.md
  grep -q '^### Outcome$' .lumber-hack/runs/001/development_plan.md
  run grep -q '## Clarifying Questions1\.' .lumber-hack/runs/001/development_plan.md
  [ "$status" -eq 1 ]
  jq -e '.iteration == 2' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "assess --answer applies partial answers without validating unanswered questions" {
  run bash "$LUMBERHACK_DIR/assess.sh" --quiet "Build test app"
  [ "$status" -eq 1 ]

  cat > .lumber-hack/runs/001/answers.json <<'JSON'
{
  "answers": {
    "1": {
      "question": "Which desktop runtime path should the MVP optimize first for the TrackShift editing flow?",
      "answer": "Use the simplest Windows desktop runtime first."
    }
  }
}
JSON

  run bash "$LUMBERHACK_DIR/assess.sh" --quiet --answer
  [ "$status" -eq 1 ]

  [[ "$output" == *"unanswered questions remain"* ]]
  grep -q '^\*\*Answer\*\*: Use the simplest Windows desktop runtime first\.$' .lumber-hack/runs/001/development_plan.md
  grep -q '^### Q2$' .lumber-hack/runs/001/development_plan.md
  awk '/^### Q2$/{flag=1; next} /^### Q3$/{flag=0} flag' .lumber-hack/runs/001/development_plan.md |
    grep -q '^\*\*Status\*\*: unanswered$'
  [[ ! -d ".lumber-hack/runs/001/agent-tasks/assess-validation" ]]
  jq -e '.status == "questions_generated"' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "assess --answer rejects stale complete answers for a different question set" {
  run bash "$LUMBERHACK_DIR/assess.sh" --quiet "Build test app"
  [ "$status" -eq 1 ]

  cat > .lumber-hack/runs/001/answers.json <<'JSON'
{
  "answers": {
    "1": {
      "question": "Which native mobile platform should ship first?",
      "answer": "Ship iOS first."
    },
    "2": {
      "question": "Which hosted database should store accounts?",
      "answer": "Use Postgres."
    },
    "3": {
      "question": "Which cloud notification provider should send reminders?",
      "answer": "Use email."
    }
  }
}
JSON

  run bash "$LUMBERHACK_DIR/assess.sh" --quiet --answer
  [ "$status" -eq 1 ]

  [[ "$output" == *"unanswered questions remain"* ]]
  [[ ! -d ".lumber-hack/runs/001/agent-tasks/assess-validation" ]]
  grep -q '^\*\*Status\*\*: unanswered$' .lumber-hack/runs/001/development_plan.md
}

@test "assess --answer rejects malformed answers before validation" {
  run bash "$LUMBERHACK_DIR/assess.sh" --quiet "Build test app"
  [ "$status" -eq 1 ]

  printf '{not-json\n' > .lumber-hack/runs/001/answers.json

  run bash "$LUMBERHACK_DIR/assess.sh" --quiet --answer
  [ "$status" -eq 1 ]

  [[ "$output" == *"answers.json is not valid assessment answer JSON"* ]]
  [[ ! -d ".lumber-hack/runs/001/agent-tasks/assess-validation" ]]
}

@test "assess --assume auto-answers follow-up questions until the plan validates" {
  research_count_file="$TEST_PROJECT_DIR/research-count"

  run env CODING_AGENT_RESEARCH_COUNT_FILE="$research_count_file" bash "$LUMBERHACK_DIR/assess.sh" --quiet --assume
  [ "$status" -eq 0 ]

  [[ -f ".lumber-hack/runs/001/development_plan.md" ]]
  [[ "$(cat "$research_count_file")" -ge 3 ]]
  grep -q '^\*\*Answer\*\*: Assumed answer for question 1$' .lumber-hack/runs/001/development_plan.md
  grep -q '^\*\*Answer\*\*: Assumed answer for question 2$' .lumber-hack/runs/001/development_plan.md
  grep -q '^\*\*Answer\*\*: Assumed answer for question 3$' .lumber-hack/runs/001/development_plan.md
  grep -q '^## Iteration Review (1/8)$' .lumber-hack/runs/001/development_plan.md
  grep -q '^## Iteration Review (2/8)$' .lumber-hack/runs/001/development_plan.md
  jq -e '.iteration == 2' .lumber-hack/runs/001/meta.json > /dev/null
  jq -e '.status == "validated"' .lumber-hack/runs/001/meta.json > /dev/null
  [[ -f ".lumber-hack/runs/001/delivery-target.json" ]]
  [[ -f ".lumber-hack/runs/001/spec/delivery-target.json" ]]
  jq -e '.status == "validated"' .lumber-hack/runs/001/delivery-target.json > /dev/null
  jq -e '.proof_environment == "target_runtime_required"' .lumber-hack/runs/001/delivery-target.json > /dev/null
}

@test "assess --assume can continue past three rounds until validation" {
  _set_config_var "$CONFIG_FILE" "LUMBERHACK_ASSESS_MAX_ROUNDS" "5"

  run env ASSESS_VALIDATION_FOLLOWUPS_BEFORE_VALIDATED=3 bash "$LUMBERHACK_DIR/assess.sh" --quiet --assume
  [ "$status" -eq 0 ]

  grep -q '^## Iteration Review (3/5)$' .lumber-hack/runs/001/development_plan.md
  grep -q '^## Iteration Review (4/5)$' .lumber-hack/runs/001/development_plan.md
  jq -e '.iteration == 4' .lumber-hack/runs/001/meta.json > /dev/null
  jq -e '.status == "validated"' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "assess --assume stops at assessment budget without becoming delegatable" {
  _set_config_var "$CONFIG_FILE" "LUMBERHACK_ASSESS_MAX_ROUNDS" "2"

  run env ASSESS_VALIDATION_FOLLOWUPS_BEFORE_VALIDATED=99 bash "$LUMBERHACK_DIR/assess.sh" --quiet --assume
  [ "$status" -eq 1 ]

  grep -q '^- \*\*Status\*\*: assessment_budget_reached$' .lumber-hack/runs/001/development_plan.md
  grep -q '^## Open Questions (Assessment Budget Reached)$' .lumber-hack/runs/001/development_plan.md
  jq -e '.status == "assessment_budget_reached"' .lumber-hack/runs/001/meta.json > /dev/null
  [[ ! -f ".lumber-hack/runs/001/delivery-target.json" ]]
  [[ ! -f ".lumber-hack/runs/001/spec/delivery-target.json" ]]
  run bash -lc "source '$LUMBERHACK_DIR/funcs/helpers.sh'; _assessment_is_delegatable '$TEST_PROJECT_DIR/.lumber-hack/runs/001/development_plan.md'"
  [ "$status" -eq 1 ]
}

@test "assess --assume does not validate on not validated prose" {
  run env ASSESS_VALIDATION_NOT_VALIDATED_PROSE=1 bash "$LUMBERHACK_DIR/assess.sh" --quiet --assume
  [ "$status" -eq 1 ]

  grep -q '^- \*\*Status\*\*: assessment_needs_decision$' .lumber-hack/runs/001/development_plan.md
  jq -e '.status == "assessment_needs_decision"' .lumber-hack/runs/001/meta.json > /dev/null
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

  [[ "$(cat "$timeout_log")" == "321" ]]
  [[ "$(cat "$stage_log")" == "assess" ]]
}

@test "assess supports --run latest" {
  create_run_fixture 002
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/002/

  run bash "$LUMBERHACK_DIR/assess.sh" --quiet --run latest "Build latest app"
  [ "$status" -eq 1 ]

  [[ -f ".lumber-hack/runs/002/development_plan.md" ]]
  [[ ! -f ".lumber-hack/runs/001/development_plan.md" ]]
}

@test "assess supports --run 001" {
  create_run_fixture 002
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/002/

  run bash "$LUMBERHACK_DIR/assess.sh" --quiet --run 001 "Build selected app"
  [ "$status" -eq 1 ]

  [[ -f ".lumber-hack/runs/001/development_plan.md" ]]
  [[ ! -f ".lumber-hack/runs/002/development_plan.md" ]]
}

@test "assess --from accepts repeated files and folders and writes spec bundle" {
  mkdir -p design
  printf '# Target UX\n\nUse a two-pane review screen.\n' > design/ux.md
  printf '# Target Schema\n\nKeep clips and notes linked.\n' > design/schema.md

  run bash "$LUMBERHACK_DIR/assess.sh" --quiet --from design/ux.md --from design "Build test app"
  [ "$status" -eq 1 ]

  [[ -f ".lumber-hack/runs/001/spec/spec.md" ]]
  [[ -f ".lumber-hack/runs/001/spec/development_plan.md" ]]
  [[ -f ".lumber-hack/runs/001/spec/questions.json" ]]
  [[ -f ".lumber-hack/runs/001/spec/source_context.md" ]]
  [[ -f ".lumber-hack/runs/001/spec/references.json" ]]
  [[ -d ".lumber-hack/runs/001/spec/references" ]]
  jq -e 'map(select(.summary == "Test future-state material")) | length == 2' ".lumber-hack/runs/001/spec/references.json" > /dev/null
  jq -e 'map(select(.summary == "Test research source")) | length == 1' ".lumber-hack/runs/001/spec/references.json" > /dev/null
  jq -e 'length > 0' ".lumber-hack/runs/001/spec/questions.json" > /dev/null
  grep -q "Future-State Source Material" ".lumber-hack/runs/001/spec/source_context.md"
}

@test "assess --from rejects missing source paths clearly" {
  run bash "$LUMBERHACK_DIR/assess.sh" --quiet --from missing/design.md "Build test app"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: Missing context source: missing/design.md"* ]]
}
