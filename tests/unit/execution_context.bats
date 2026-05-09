#!/usr/bin/env bats
# tests/unit/execution_context.bats — tests for execution_memory helpers

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  create_run_fixture 001
  export RUN_ID=001
  export RUN_DIR="$TEST_PROJECT_DIR/.lumberhack/runs/001"
}

teardown() {
  teardown_project
}

@test "_execution_memory_queue_rationale summarizes the queue without dumping later slices" {
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" "$RUN_DIR/development_plan.md"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/disciplines.json" "$RUN_DIR/disciplines.json"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json" "$RUN_DIR/slices.json"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/unapproved_tickets.json" "$RUN_DIR/unapproved_tickets.json"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-approved.json" "$RUN_DIR/tickets.json"

  queue_rationale="$(_execution_memory_queue_rationale "$RUN_DIR")"

  [[ "$queue_rationale" == *"Sequence work in this discipline order: Architecture -> Core -> Frontend"* ]]
  [[ "$queue_rationale" == *"Current queue snapshot: disciplines=3, slices=10"* ]]
  [[ "$queue_rationale" == *"Bootstrap Windows Desktop Shell"* ]]
  [[ "$queue_rationale" == *"Build Timeline and Waveform Representation"* ]]
  [[ "$queue_rationale" != *"Build Video Open Workflow"* ]]
}

@test "_execution_memory_proof_obligations falls back cleanly when no platform-sensitive work is present" {
  cat > "$RUN_DIR/project_context.md" <<'EOF'
# Project Context

## Original Ask

Build a small local note-taking app.
EOF

  cat > "$RUN_DIR/development_plan.md" <<'EOF'
# Development Plan

## Technical Requirements

- Render a local text editor and save notes to disk.
EOF

  run _execution_memory_proof_obligations "$RUN_DIR"
  [ "$status" -eq 0 ]
  [ "$output" = "- No additional proof obligations recorded yet." ]
}

@test "_execution_memory_proof_obligations highlights target-runtime proof for platform-sensitive work" {
  cat > "$RUN_DIR/project_context.md" <<'EOF'
# Project Context

## Original Ask

Build a Windows utility with a system tray icon and USB device integration.
EOF

  cat > "$RUN_DIR/development_plan.md" <<'EOF'
# Development Plan

## Technical Requirements

- Add a tray icon and background autostart behavior.
- Listen for USB device events on the target runtime.
EOF

  run _execution_memory_proof_obligations "$RUN_DIR"
  [ "$status" -eq 0 ]
  [[ "$output" == *"platform-dependent behavior must be proven on the real target runtime"* ]]
  [[ "$output" == *"Queue shell, packaging, tray, autostart, or UI work behind the first live proof path"* ]]
}

@test "_execution_memory_timing_risk_signals trims timeout history and includes queue flags" {
  _execution_memory_timeout_results_json() {
    cat <<'EOF'
[
  {"run_id":"001","id":"1","attempt":1,"title":"Preview sync pipeline"},
  {"run_id":"002","id":"2","attempt":1,"title":"Export status controls"},
  {"run_id":"003","id":"3","attempt":2,"title":"Playback scrubber"},
  {"run_id":"004","id":"4","attempt":1,"title":"Transport runtime split"},
  {"run_id":"005","id":"5","attempt":3,"title":"Late queue item should be trimmed"}
]
EOF
  }

  cat > "$RUN_DIR/ticketer-flags.json" <<'EOF'
[
  {
    "discipline": "Frontend",
    "slice": "Wire Preview and Export Controls",
    "flags": [
      {
        "kind": "timing_risk",
        "summary": "Preview and export are mixed",
        "details": "Split the UI shell from process orchestration."
      }
    ]
  }
]
EOF

  timing_risks="$(_execution_memory_timing_risk_signals "$RUN_DIR")"

  [[ "$timing_risks" == *"run 001 ticket #1"* ]]
  [[ "$timing_risks" == *"run 004 ticket #4"* ]]
  [[ "$timing_risks" != *"run 005 ticket #5"* ]]
  [[ "$timing_risks" == *"Current queue timing risk: Preview and export are mixed"* ]]
}

@test "_ensure_execution_memory writes stable markdown from minimal run artifacts" {
  tmp_meta="$(mktemp)"
  jq '.concept = "Build a local Windows media app."' "$RUN_DIR/meta.json" > "$tmp_meta"
  mv "$tmp_meta" "$RUN_DIR/meta.json"

  cat > "$RUN_DIR/project_context.md" <<'EOF'
# Project Context

## Original Ask

Build a local Windows media app.

## Current State Notes

- Prototype shell exists locally.

## Constraints

- Non-goals / out of scope: cloud sync and collaboration.
EOF

  cat > "$RUN_DIR/development_plan.md" <<'EOF'
# Development Plan

## Technical Requirements

- Open local media and preview edits.

## Open Questions (Iteration 1)

### Q1
**Question**: Which preview format should the MVP support?
**Answer**: MP4 preview only for the first pass.
EOF

  _ensure_execution_memory "$RUN_DIR"

  grep -q '^# Execution Memory$' "$RUN_DIR/execution_memory.md"
  grep -q '^## Settled Decisions$' "$RUN_DIR/execution_memory.md"
  grep -q 'Requested outcome: Build a local Windows media app\.' "$RUN_DIR/execution_memory.md"
  grep -q 'Which preview format should the MVP support? -> MP4 preview only for the first pass\.' "$RUN_DIR/execution_memory.md"
  grep -q '^## Explicit Non-Goals$' "$RUN_DIR/execution_memory.md"
  grep -q 'cloud sync and collaboration' "$RUN_DIR/execution_memory.md"
}
