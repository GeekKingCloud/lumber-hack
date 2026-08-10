#!/usr/bin/env bats
# tests/unit/prompt_context.bats — tests for prompt context builders

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumber-hack/runs/001/
}

teardown() {
  teardown_project
}

@test "_build_delegate_user_prompt includes project context and development plan" {
  run _build_delegate_user_prompt "$TEST_PROJECT_DIR/.lumber-hack/runs/001"
  [ "$status" -eq 0 ]
  [[ "$output" == *"# Project Context"* ]]
  [[ "$output" == *"# Development Plan"* ]]
  [[ "$output" == *"# Execution Memory"* ]]
  [[ "$output" == *"## Settled Decisions"* ]]
  [[ "$output" != *"# Execution Context"* ]]
}

@test "_build_assess_generation_prompt includes downstream planning guidance" {
  run _build_assess_generation_prompt "$TEST_PROJECT_DIR/.lumber-hack/runs/001" "$TEST_PROJECT_DIR/.lumber-hack/runs/001/development_plan.md" "1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"# Downstream Planning Goal"* ]]
  [[ "$output" == *"discipline delegation, slicing, and ticket writing"* ]]
  [[ "$output" == *"delivery target as a hard readiness decision"* ]]
  [[ "$output" == *"product surface, target platform, runtime, toolchain"* ]]
  [[ "$output" == *"Avoid generic timeline, staffing, scalability, CI/CD, or governance questions"* ]]
}

@test "_build_assess_generation_prompt includes future-state source context when present" {
  mkdir -p .lumber-hack/runs/001/spec
  cat > .lumber-hack/runs/001/spec/source_context.md <<'EOF'
# Future-State Source Material

- Figma mockup requires a two-pane review workflow.
EOF
  cat > .lumber-hack/runs/001/spec/research_context.md <<'EOF'
# Named-Reference Research Context

- Minecraft-like building implies block placement and survival mechanics need separate scope decisions.
EOF

  run _build_assess_generation_prompt "$TEST_PROJECT_DIR/.lumber-hack/runs/001" "$TEST_PROJECT_DIR/.lumber-hack/runs/001/development_plan.md" "1"
  [ "$status" -eq 0 ]
  [[ "$output" == *"# Future-State Source Context"* ]]
  [[ "$output" == *"two-pane review workflow"* ]]
  [[ "$output" == *"# Named-Reference Research Context"* ]]
  [[ "$output" == *"Minecraft-like building"* ]]
}

@test "_build_assess_source_context_prompt requests agent-owned source interpretation" {
  run _build_assess_source_context_prompt "$TEST_PROJECT_DIR/.lumber-hack/runs/001/spec/source_context_request.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Task kind: assess_source_context"* ]]
  [[ "$output" == *"Inspect every explicit source path"* ]]
  [[ "$output" == *"Do not inline raw binary/image content"* ]]
  [[ "$output" == *"$TEST_PROJECT_DIR/.lumber-hack/runs/001/spec/source_context_request.json"* ]]
}

@test "_build_assess_research_context_prompt requests bounded named-reference research" {
  run _build_assess_research_context_prompt "$TEST_PROJECT_DIR/.lumber-hack/runs/001/spec/research_context_request.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Task kind: assess_research_context"* ]]
  [[ "$output" == *"perform bounded research"* ]]
  [[ "$output" == *"like Uber"* ]]
  [[ "$output" == *"$TEST_PROJECT_DIR/.lumber-hack/runs/001/spec/research_context_request.json"* ]]
}

@test "_build_assess_validation_prompt de-prioritizes generic planning follow-ups" {
  cat > .lumber-hack/runs/001/answers.json <<'EOF'
{"answers":{"1":"Use FFmpeg."}}
EOF
  mkdir -p .lumber-hack/runs/001/spec
  cat > .lumber-hack/runs/001/spec/research_context.md <<'EOF'
# Named-Reference Research Context

- Uber-like dispatch implies marketplace roles may need a scope decision.
EOF

  run _build_assess_validation_prompt "$TEST_PROJECT_DIR/.lumber-hack/runs/001" "$TEST_PROJECT_DIR/.lumber-hack/runs/001/development_plan.md" "$TEST_PROJECT_DIR/.lumber-hack/runs/001/answers.json" "2" "3"
  [ "$status" -eq 0 ]
  [[ "$output" == *"# Downstream Planning Goal"* ]]
  [[ "$output" == *"# Named-Reference Research Context"* ]]
  [[ "$output" == *"materially change discipline selection, slice ordering, dependencies, implementation boundaries, the first runnable user path, output behavior, or explicit non-goals"* ]]
  [[ "$output" == *"Do not validate while the delivery target is ambiguous"* ]]
  [[ "$output" == *"Scope impact: Must"* ]]
  [[ "$output" == *"Do not ask generic timeline, staffing, scalability, CI/CD, or process questions unless they are explicitly in scope."* ]]
  [[ "$output" == *"configured readiness budget"* ]]
  [[ "$output" != *"FINAL iteration"* ]]
}

@test "downstream prompt builders include delivery target context" {
  cat > .lumber-hack/runs/001/delivery-target.json <<'EOF'
{
  "schema_version": 1,
  "status": "validated",
  "source": {"development_plan_file":"development_plan.md","project_context_file":"project_context.md","inferred_from_plan": false},
  "product_type": "game",
  "target_platforms": ["windows"],
  "target_runtimes": ["Unreal Engine"],
  "execution_model": "local_app",
  "primary_toolchain": "Unreal Engine",
  "required_tools": ["unreal_engine"],
  "proof_environment": "target_runtime_required",
  "first_runnable_workflow": "launch a local Unreal prototype",
  "deployment_target": "local development machine",
  "explicit_non_goals": ["browser game"],
  "assumptions": ["single-player prototype"],
  "open_questions": []
}
EOF

  run _build_delegate_user_prompt "$TEST_PROJECT_DIR/.lumber-hack/runs/001"
  [ "$status" -eq 0 ]
  [[ "$output" == *"# Delivery Target"* ]]
  [[ "$output" == *"Product type: game"* ]]
  [[ "$output" == *"Target runtimes: Unreal Engine"* ]]

  run _build_slice_user_prompt "$TEST_PROJECT_DIR/.lumber-hack/runs/001" "Architecture" "Architecture brief" '[]'
  [ "$status" -eq 0 ]
  [[ "$output" == *"# Delivery Target"* ]]
  [[ "$output" == *"Proof environment: target_runtime_required"* ]]
  [[ "$output" == *"First runnable workflow: launch a local Unreal prototype"* ]]

  run _build_ticket_user_prompt "$TEST_PROJECT_DIR/.lumber-hack/runs/001" "Core brief" '{"discipline":"Core","slice":"Build gameplay loop","context":"Implement first gameplay loop."}' '{"discipline":"Core","slice":"Build gameplay loop","flags":[]}' "1" '[]'
  [ "$status" -eq 0 ]
  [[ "$output" == *"# Delivery Target"* ]]
  [[ "$output" == *"Required tools: unreal_engine"* ]]
}

@test "_build_assess_assume_prompt requests JSON answers for unanswered questions only" {
  cat > .lumber-hack/runs/001/development_plan.md <<'EOF'
# Development Plan

## Metadata
- **Run ID**: 001
- **Iteration**: 1/3
- **Status**: questions_generated
- **Questions**: 2 total, 1 answered
- **Validated**: false

## Open Questions (Iteration 1)

### Q1
**Question**: Pick the desktop runtime.
**Recommended Default**: Electron
**Status**: answered
**Answer**: Electron

### Q2
**Question**: Which export format should the MVP support?
**Recommended Default**: Same as input
**Scope Impact**: Must
**Status**: unanswered
EOF

  run _build_assess_assume_prompt "$TEST_PROJECT_DIR/.lumber-hack/runs/001" "$TEST_PROJECT_DIR/.lumber-hack/runs/001/development_plan.md"
  [ "$status" -eq 0 ]
  unanswered_section="${output#*## Unanswered Questions}"
  [[ "$output" == *"Task kind: assess_assume"* ]]
  [[ "$output" == *'Return ONLY a JSON object in this shape: {"answers":{"1":"...","2":"..."}}'* ]]
  [[ "$unanswered_section" == *"### Q2"* ]]
  [[ "$unanswered_section" == *"Which export format should the MVP support?"* ]]
  [[ "$unanswered_section" != *"### Q1"* ]]
}

@test "_build_scan_agent_prompt requests execution-facing current-state context" {
  run _build_scan_agent_prompt
  [ "$status" -eq 0 ]
  [[ "$output" == *"Task kind: scan"* ]]
  [[ "$output" == *"Classify the project as"* ]]
  [[ "$output" == *"Architecture And Key Files"* ]]
  [[ "$output" == *"Verification Commands"* ]]
  [[ "$output" == *"structured \`metadata\` object"* ]]
}

@test "_build_scan_agent_prompt includes request JSON path for scan task" {
  run _build_scan_agent_prompt "$TEST_PROJECT_DIR/.lumber-hack/runs/001/scan_reports/001/request.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Task Files"* ]]
  [[ "$output" == *"$TEST_PROJECT_DIR/.lumber-hack/runs/001/scan_reports/001/request.json"* ]]
  [[ "$output" == *"Return exactly one JSON object"* ]]
}

@test "coding-agent prompts include repository AGENTS instructions" {
  run _build_scan_agent_prompt
  [ "$status" -eq 0 ]
  [[ "$output" == *"## Repository Instructions"* ]]
  [[ "$output" == *"AGENTS.md"* ]]
  [[ "$output" == *"shared instructions or another repository entry point"* ]]
}

@test "_build_slice_user_prompt includes one discipline brief and existing slices" {
  run _build_slice_user_prompt "$TEST_PROJECT_DIR/.lumber-hack/runs/001" "Architecture" "Architecture brief" '[{"discipline":"Core","slice":"Import media","context":"Earlier slice"}]'
  [ "$status" -eq 0 ]
  [[ "$output" == *"# Project Context"* ]]
  [[ "$output" == *"# Development Plan"* ]]
  [[ "$output" == *"# Execution Memory"* ]]
  [[ "$output" == *"# Discipline: Architecture"* ]]
  [[ "$output" == *"# Discipline Brief"* ]]
  [[ "$output" == *"Architecture brief"* ]]
  [[ "$output" == *"# Existing Slices"* ]]
  [[ "$output" == *'"slice":"Import media"'* ]]
}

@test "_build_ticket_user_prompt includes slice context and existing tickets" {
  run _build_ticket_user_prompt "$TEST_PROJECT_DIR/.lumber-hack/runs/001" "Frontend brief goes here" '{"discipline":"Frontend","slice":"Build Video Open Workflow","context":"Create the open-file flow."}' '{"discipline":"Frontend","slice":"Build Video Open Workflow","flags":[]}' "7" '[{"id":1,"title":"Bootstrap Windows Desktop Shell"}]'
  [ "$status" -eq 0 ]
  [[ "$output" == *"# Execution Memory"* ]]
  [[ "$output" == *"# Discipline Brief"* ]]
  [[ "$output" == *"Frontend brief goes here"* ]]
  [[ "$output" == *"# Slice Flags"* ]]
  [[ "$output" == *"# Slice"* ]]
  [[ "$output" == *'"slice":"Build Video Open Workflow"'* ]]
  [[ "$output" == *"# Starting Ticket ID"* ]]
  [[ "$output" == *"# Existing Tickets"* ]]
  [[ "$output" == *"# Ticket Size Guidance"* ]]
  [[ "$output" == *"These size bands describe ticket execution scope, not lumber-hack command runtimes."* ]]
  [[ "$output" == *"Equal sizes or priorities are valid when they are genuinely warranted."* ]]
  [[ "$output" == *"keep the ticket tightly scoped to the selected slice instead of absorbing neighboring workflow endpoints"* ]]
}

@test "_build_realign_prompt includes draft queue and deterministic findings context" {
  cat > .lumber-hack/runs/001/ticket-flags.json <<'EOF'
[{"discipline":"Architecture","slice":"Bootstrap Windows Desktop Shell","flags":[{"kind":"weak_ticket","summary":"Example concern","details":"Keep it executable."}]}]
EOF
  printf '[{"id":1,"title":"Stub"}]\n' > .lumber-hack/runs/001/unapproved_tickets.json

  run _build_realign_prompt "$TEST_PROJECT_DIR/.lumber-hack/runs/001" $'Queue findings:\nMissing tickets to add: none'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Task kind: realign"* ]]
  [[ "$output" == *"## Execution Memory"* ]]
  [[ "$output" == *"## Draft Queue"* ]]
  [[ "$output" == *"## Ticket Flags"* ]]
  [[ "$output" == *"## Deterministic Approval Findings"* ]]
  [[ "$output" == *"Missing tickets to add: none"* ]]
  [[ "$output" == *"Write the approved final queue to exactly this file: \`$TEST_PROJECT_DIR/.lumber-hack/runs/001/tickets.json\`."* ]]
  [[ "$output" == *'Do not create or edit a project-root `tickets.json`'* ]]
  [[ "$output" == *'"title":"Stub"'* ]]
  [[ "$output" == *'`type`: one of `Task`, `Feature`, `Bug`'* ]]
  [[ "$output" == *'`size`: one of `XS`, `S`, `M`, `L`, `XL`'* ]]
  [[ "$output" == *'`priority`: one of `P0`, `P1`, `P2`, `P3`'* ]]
}

@test "_write_execution_memory records proof obligations for platform-sensitive asks" {
  cat > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/project_context.md" <<'EOF'
# Project Context

## Original Ask

Build LockingGlass so a locked monitor stays pinned during Windows virtual desktop switches.

## Constraints

- Windows-first delivery.
- Use COM-backed virtual desktop integration.
EOF

  cat > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/development_plan.md" <<'EOF'
# Development Plan

## Technical Requirements

- Implement the monitor-lock behavior through Windows desktop switching.
EOF

  run _write_execution_memory "$TEST_PROJECT_DIR/.lumber-hack/runs/001" "$TEST_PROJECT_DIR/.lumber-hack/runs/001/execution_memory.md"
  [ "$status" -eq 0 ]

  grep -q '^## Proof Obligations$' "$TEST_PROJECT_DIR/.lumber-hack/runs/001/execution_memory.md"
  grep -q 'locked monitor remains visually pinned during real Windows virtual desktop switches' "$TEST_PROJECT_DIR/.lumber-hack/runs/001/execution_memory.md"
}
