#!/usr/bin/env bats
# tests/unit/assessment_helpers.bats — tests for funcs/assessment.sh helpers

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
}

teardown() {
  teardown_project
}

@test "_extract_clarifying_question_blocks parses structured question metadata" {
  response="$(cat <<'EOF'
## Clarifying Questions

1. Question: Which desktop runtime should the MVP use on Windows?
   - Why this matters: This changes the scaffold and integration boundary for later tickets.
   - Recommended default: Use Tauri for the MVP unless native constraints force Electron.
   - Scope impact: Must

## Risks & Unknowns

1. Runtime choice is still open.
EOF
)"

  run _extract_clarifying_question_blocks "$response"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'Which desktop runtime should the MVP use on Windows?\tThis changes the scaffold and integration boundary for later tickets.\tUse Tauri for the MVP unless native constraints force Electron.\tMust'* ]]
}

@test "_assessment_question_scope_guidance translates scope buckets for interactive prompts" {
  run _assessment_question_scope_guidance "Should"
  [ "$status" -eq 0 ]
  [[ "$output" == "Useful decision; press Enter if the displayed default matches your intent." ]]

  run _assessment_question_scope_guidance "Must"
  [ "$status" -eq 0 ]
  [[ "$output" == "Required decision; answer directly if you can." ]]
}

@test "_assessment_filtered_question_blocks keeps multiple material questions and drops blocks without defaults" {
  response="$(cat <<'EOF'
## Clarifying Questions

1. Question: Which checkout flow should be first?
   - Why this matters: This changes the first runnable path.
   - Recommended default: Start with staff-assisted checkout.
   - Scope impact: Must

2. Question: Which reminder channel should be first?
   - Why this matters: This changes integration dependencies.
   - Recommended default: Use email first.
   - Scope impact: Must

3. Question: Which color should the dashboard header use?
   - Why this matters: This does not affect queue shape.
   - Scope impact: Could

## Risks & Unknowns

- Reminder integration remains open.
EOF
)"

  run _assessment_filtered_question_blocks "$response"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Which checkout flow should be first?"* ]]
  [[ "$output" == *"Which reminder channel should be first?"* ]]
  [[ "$output" != *"Which color should the dashboard header use?"* ]]
  [[ "$(printf '%s\n' "$output" | grep -c .)" -eq 2 ]]
}

@test "_assessment_filtered_question_blocks keeps all defaulted material questions" {
  project_context_file="$TEST_PROJECT_DIR/project_context.md"
  cat > "$project_context_file" <<'EOF'
# Project Context

## Original Ask

Build a simple Windows desktop MVP for editing local video audio levels.

## Scan Findings

### Classification

`greenfield`

## Planning Implications

- Treat this as a local-first proof-of-concept MVP.
EOF

  response="$(cat <<'EOF'
## Clarifying Questions

1. Question: Which desktop runtime should the MVP use on Windows?
   - Why this matters: This changes the scaffold and native integration boundary.
   - Recommended default: Use Tauri unless native constraints force Electron.
   - Scope impact: Must

2. Question: What video formats are supported for import in the MVP?
   - Why this matters: This would refine codec expectations.
   - Recommended default: Support a small common set like MP4 and MOV first.
   - Scope impact: Should

3. Question: Should the MVP support other adjustments like pan, equalization, or effects?
   - Why this matters: This would broaden the editing surface beyond basic gain changes.
   - Recommended default: Keep the MVP volume-only.
   - Scope impact: Won't

## Risks & Unknowns

- Runtime choice remains open.
EOF
)"

  run _assessment_filtered_question_blocks "$response" "$project_context_file"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Which desktop runtime should the MVP use on Windows?"* ]]
  [[ "$output" == *"What video formats are supported for import in the MVP?"* ]]
  [[ "$output" == *"Should the MVP support other adjustments like pan, equalization, or effects?"* ]]
}

@test "_write_initial_assessment creates a structured development plan file" {
  response="$(cat "$BATS_TEST_DIRNAME/../fixtures/assessment_iterations/assessment/assessment-initial.md")"
  file="$TEST_PROJECT_DIR/development_plan.md"

  run _write_initial_assessment "$file" "001" "1" "3" "$response"
  [ "$status" -eq 0 ]
  grep -q '^# Development Plan' "$file"
  grep -q '^### Q1' "$file"
}

@test "_write_initial_assessment records defaulted MVP detail questions" {
  response="$(cat <<'EOF'
## Clarifying Questions

1. Question: What video formats are supported for import in the MVP?
   - Why this matters: This would refine codec expectations.
   - Recommended default: Support a small common set like MP4 and MOV first.
   - Scope impact: Should

## Risks & Unknowns

- Runtime choice has already been settled.
EOF
)"
  project_context_file="$TEST_PROJECT_DIR/project_context.md"
  cat > "$project_context_file" <<'EOF'
# Project Context

## Scan Findings

### Classification

`greenfield`

## Planning Implications

- Treat this as a local-first proof-of-concept MVP for a Windows desktop tool.
EOF
  file="$TEST_PROJECT_DIR/development_plan.md"

  run _write_initial_assessment "$file" "001" "1" "3" "$response" "$project_context_file"
  [ "$status" -eq 0 ]
  [[ "$output" == $'questions_generated\t1' ]]
  grep -q '^- \*\*Status\*\*: questions_generated$' "$file"
  grep -q '^### Q1$' "$file"
}

@test "_write_initial_assessment requires explicit validation when no questions are parsed" {
  response="$(cat <<'EOF'
## Risks & Unknowns

- The response did not provide parseable questions and did not explicitly validate.
EOF
)"
  file="$TEST_PROJECT_DIR/development_plan.md"

  run _write_initial_assessment "$file" "001" "1" "8" "$response"
  [ "$status" -eq 0 ]
  [[ "$output" == $'assessment_needs_decision\t0' ]]
  grep -q '^- \*\*Status\*\*: assessment_needs_decision$' "$file"
  run _assessment_is_delegatable "$file"
  [ "$status" -eq 1 ]
}

@test "_write_initial_assessment does not treat not validated prose as validated" {
  response="$(cat <<'EOF'
## Risks & Unknowns

- This is not validated yet because the implementation boundary is unclear.
EOF
)"
  file="$TEST_PROJECT_DIR/development_plan.md"

  run _write_initial_assessment "$file" "001" "1" "8" "$response"
  [ "$status" -eq 0 ]
  [[ "$output" == $'assessment_needs_decision\t0' ]]
  grep -q '^- \*\*Status\*\*: assessment_needs_decision$' "$file"
}

@test "_write_initial_assessment stores why and recommended default when present" {
  response="$(cat <<'EOF'
## Clarifying Questions

1. Question: Which desktop runtime should the MVP use on Windows?
   - Why this matters: This changes the scaffold and integration boundary for later tickets.
   - Recommended default: Use Tauri for the MVP unless native constraints force Electron.
   - Scope impact: Must

## Risks & Unknowns

1. Runtime choice is still open.

## Scope & Timeline

- MVP first.

## Technical Requirements

1. Need a desktop shell.

## Business Requirements

1. Ship the first runnable version quickly.
EOF
)"
  file="$TEST_PROJECT_DIR/development_plan.md"

  run _write_initial_assessment "$file" "001" "1" "3" "$response"
  [ "$status" -eq 0 ]
  grep -q '^\*\*Why This Matters\*\*: This changes the scaffold and integration boundary for later tickets\.' "$file"
  grep -q '^\*\*Recommended Default\*\*: Use Tauri for the MVP unless native constraints force Electron\.' "$file"
  grep -q '^\*\*Scope Impact\*\*: Must$' "$file"
}

@test "_assessment_is_delegatable accepts the saved validated fixture" {
  run _assessment_is_delegatable "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" 0
  [ "$status" -eq 0 ]
}

@test "_assessment_is_delegatable rejects budget-reached plans even with no unanswered questions" {
  file="$TEST_PROJECT_DIR/development_plan.md"
  cat > "$file" <<'EOF'
# Development Plan

## Metadata
- **Run ID**: 001
- **Iteration**: 8/8
- **Status**: assessment_budget_reached
- **Questions**: 1 total, 1 answered
- **Validated**: false

## Open Questions (Iteration 1)

### Q1
**Question**: Which path matters?
**Status**: answered
**Answer**: The local path.
EOF

  run _assessment_is_delegatable "$file"
  [ "$status" -eq 1 ]
}

@test "_delivery_target_write_from_plan extracts explicit delivery target fields" {
  run_dir="$TEST_PROJECT_DIR/.lumber-hack/runs/001"
  mkdir -p "$run_dir"
  cat > "$run_dir/project_context.md" <<'EOF'
# Project Context

## Original Ask

Build a video game.
EOF
  cat > "$run_dir/development_plan.md" <<'EOF'
# Development Plan

## Metadata
- **Run ID**: 001
- **Iteration**: 1/8
- **Status**: validated
- **Questions**: 0 total, 0 answered
- **Validated**: true

VALIDATED

## Delivery Target

- Product Type: game
- Target Platforms: windows
- Target Runtimes: Unreal Engine
- Execution Model: local_app
- Primary Toolchain: Unreal Engine
- Required Tools: unreal_engine
- Proof Environment: target_runtime_required
- First Runnable Workflow: launch a local Unreal prototype and move the player
- Deployment Target: local development machine
- Explicit Non-Goals: browser game, Godot implementation
- Assumptions: single-player prototype first
- Open Questions: none
EOF

  run _delivery_target_write_from_plan "$run_dir"
  [ "$status" -eq 0 ]
  jq -e '.status == "validated"' "$run_dir/delivery-target.json" > /dev/null
  jq -e '.product_type == "game"' "$run_dir/delivery-target.json" > /dev/null
  jq -e '.target_runtimes == ["Unreal Engine"]' "$run_dir/delivery-target.json" > /dev/null
  jq -e '.proof_environment == "target_runtime_required"' "$run_dir/delivery-target.json" > /dev/null
  jq -e '.first_runnable_workflow == "launch a local Unreal prototype and move the player"' "$run_dir/delivery-target.json" > /dev/null
  jq -e '.source.inferred_from_plan == false' "$run_dir/delivery-target.json" > /dev/null
  cmp "$run_dir/delivery-target.json" "$run_dir/spec/delivery-target.json"
}

@test "_delivery_target_sync_for_assessment removes stale artifact before validation" {
  run_dir="$TEST_PROJECT_DIR/.lumber-hack/runs/001"
  mkdir -p "$run_dir/spec"
  printf '{"schema_version":1,"status":"validated"}\n' > "$run_dir/delivery-target.json"
  printf '{"schema_version":1,"status":"validated"}\n' > "$run_dir/spec/delivery-target.json"
  cat > "$run_dir/development_plan.md" <<'EOF'
# Development Plan

## Metadata
- **Run ID**: 001
- **Iteration**: 1/8
- **Status**: questions_generated
- **Questions**: 1 total, 0 answered
- **Validated**: false
EOF

  run _delivery_target_sync_for_assessment "$run_dir"
  [ "$status" -eq 0 ]
  [[ ! -f "$run_dir/delivery-target.json" ]]
  [[ ! -f "$run_dir/spec/delivery-target.json" ]]
}

@test "_delivery_target_require_validated can regenerate from a legacy validated plan" {
  run_dir="$TEST_PROJECT_DIR/.lumber-hack/runs/001"
  mkdir -p "$run_dir"
  export RUN_ID=001
  export RUN_DIR="$run_dir"
  cat > "$run_dir/project_context.md" <<'EOF'
# Project Context

## Original Ask

Build a local Windows desktop tool.
EOF
  cat > "$run_dir/development_plan.md" <<'EOF'
# Development Plan

## Metadata
- **Run ID**: 001
- **Iteration**: 1/8
- **Status**: validated
- **Questions**: 0 total, 0 answered
- **Validated**: true

## Technical Requirements

- Keep the implementation local and Windows-first.
EOF

  run _delivery_target_require_validated "$run_dir"
  [ "$status" -eq 0 ]
  [[ "$output" == "$run_dir/delivery-target.json" ]]
  jq -e '.product_type == "desktop_app"' "$run_dir/delivery-target.json" > /dev/null
  jq -e '.source.inferred_from_plan == true' "$run_dir/delivery-target.json" > /dev/null
}

@test "_lookup_answer_from_json accepts Q-prefixed keys" {
  answers_file="$TEST_PROJECT_DIR/answers.json"
  cat > "$answers_file" <<'EOF'
{
  "answers": {
    "Q1": {
      "question": "Which stack should the MVP use?",
      "answer": "Use the simplest local-first stack."
    }
  }
}
EOF

  run _lookup_answer_from_json "$answers_file" "1" "Which stack should the MVP use?"
  [ "$status" -eq 0 ]
  [[ "$output" == "Use the simplest local-first stack." ]]
}

@test "_lookup_answer_from_json ignores question text mismatches unless ordinal mode is explicit" {
  answers_file="$TEST_PROJECT_DIR/answers.json"
  cat > "$answers_file" <<'EOF'
{
  "answers": {
    "1": "Use the old ordinal-only answer."
  }
}
EOF

  run _lookup_answer_from_json "$answers_file" "1" "Which stack should the MVP use?"
  [ "$status" -eq 0 ]
  [[ "$output" == "" ]]

  run _lookup_answer_from_json "$answers_file" "1" "Which stack should the MVP use?" "1"
  [ "$status" -eq 0 ]
  [[ "$output" == "Use the old ordinal-only answer." ]]
}

@test "_list_unanswered_questions includes question context and recommendation fields" {
  file="$TEST_PROJECT_DIR/development_plan.md"
  cat > "$file" <<'EOF'
# Development Plan

## Metadata
- **Run ID**: 001
- **Iteration**: 1/3
- **Status**: questions_generated
- **Questions**: 1 total, 0 answered
- **Validated**: false

## Open Questions (Iteration 1)

### Q1
**Question**: Which desktop runtime should the MVP use on Windows?
**Why This Matters**: This changes the scaffold and integration boundary for later tickets.
**Recommended Default**: Use Tauri for the MVP unless native constraints force Electron.
**Scope Impact**: Must
**Status**: unanswered
EOF

  run _list_unanswered_questions "$file"
  [ "$status" -eq 0 ]
  [[ "$output" == *$'1\tWhich desktop runtime should the MVP use on Windows?\tThis changes the scaffold and integration boundary for later tickets.\tUse Tauri for the MVP unless native constraints force Electron.\tMust'* ]]
}

@test "_list_unanswered_questions skips answered questions so resume starts at the next prompt" {
  file="$TEST_PROJECT_DIR/development_plan.md"
  cat > "$file" <<'EOF'
# Development Plan

## Metadata
- **Run ID**: 001
- **Iteration**: 1/3
- **Status**: questions_generated
- **Questions**: 2 total, 1 answered
- **Validated**: false

## Open Questions (Iteration 1)

### Q1
**Question**: Which desktop runtime should the MVP use on Windows?
**Recommended Default**: Use Tauri.
**Scope Impact**: Must
**Status**: answered
**Answer**: Use Tauri.

### Q2
**Question**: Which proof path should the first release require?
**Why This Matters**: This controls the first verification ticket.
**Recommended Default**: Require a local smoke test.
**Scope Impact**: Must
**Status**: unanswered
EOF

  run _list_unanswered_questions "$file"
  [ "$status" -eq 0 ]
  [[ "$output" == $'2\tWhich proof path should the first release require?\tThis controls the first verification ticket.\tRequire a local smoke test.\tMust' ]]
}

@test "_skip_question marks a question resolved without inventing an answer" {
  file="$TEST_PROJECT_DIR/development_plan.md"
  cat > "$file" <<'EOF'
# Development Plan

## Metadata
- **Run ID**: 001
- **Iteration**: 1/3
- **Status**: questions_generated
- **Questions**: 2 total, 0 answered
- **Validated**: false

## Open Questions (Iteration 1)

### Q1
**Question**: Which desktop runtime should the MVP use on Windows?
**Recommended Default**: Use Tauri.
**Scope Impact**: Must
**Status**: unanswered

### Q2
**Question**: Which proof path should the first release require?
**Recommended Default**: Require a local smoke test.
**Scope Impact**: Must
**Status**: unanswered
EOF

  run _skip_question "$file" "1" "User chose to defer this decision."
  [ "$status" -eq 0 ]

  awk '/^### Q1$/{flag=1; next} /^### Q2$/{flag=0} flag' "$file" |
    grep -q '^\*\*Status\*\*: skipped$'
  awk '/^### Q1$/{flag=1; next} /^### Q2$/{flag=0} flag' "$file" |
    grep -q '^\*\*Skip Reason\*\*: User chose to defer this decision\.$'
  run _list_unanswered_questions "$file"
  [ "$status" -eq 0 ]
  [[ "$output" == $'2\tWhich proof path should the first release require?\t\tRequire a local smoke test.\tMust' ]]
  _assessment_questions_json "$file" | jq -e '.[0].status == "skipped" and .[0].skip_reason == "User chose to defer this decision."' > /dev/null
}

@test "_append_iteration_review writes a structured summary instead of raw validator markdown" {
  file="$TEST_PROJECT_DIR/development_plan.md"
  cat > "$file" <<'EOF'
# Development Plan

## Metadata
- **Run ID**: 001
- **Iteration**: 1/3
- **Status**: questions_generated
- **Questions**: 1 total, 1 answered
- **Validated**: false
EOF

  run _append_iteration_review "$file" "1" "3" "questions_generated" "1" "2"
  [ "$status" -eq 0 ]
  grep -q '^## Iteration Review (1/3)$' "$file"
  grep -q '^### Outcome$' "$file"
  grep -q 'Added 2 follow-up question(s) for the next iteration\.' "$file"
  run grep -q '## Clarifying Questions' "$file"
  [ "$status" -eq 1 ]
}
