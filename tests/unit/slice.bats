#!/usr/bin/env bats
# tests/unit/slice.bats — tests for slice.sh

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  source "$LUMBERHACK_DIR/funcs/helpers.sh"

  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/disciplines.json" .lumber-hack/runs/001/

  _set_config_var "$CONFIG_FILE" "CODING_AGENT" "test_coding_agent"
}

teardown() {
  teardown_project
}

@test "slice creates slices.json" {
  run bash "$LUMBERHACK_DIR/slice.sh" --run 001
  [ "$status" -eq 0 ]

  [[ -f ".lumber-hack/runs/001/slices.json" ]]
  [[ -f ".lumber-hack/runs/001/slice-candidates.json" ]]
  [[ -f ".lumber-hack/runs/001/slice-candidate-flags.json" ]]
  [[ -f ".lumber-hack/runs/001/slice-candidate-state.json" ]]
  [[ -f ".lumber-hack/runs/001/slice-graph-execution-memory.md" ]]
  [[ -f ".lumber-hack/runs/001/slice-graph.json" ]]
  [[ -f ".lumber-hack/runs/001/slice-flags.json" ]]
  [[ -f ".lumber-hack/runs/001/slice-flags.md" ]]
  [[ -s ".lumber-hack/runs/001/slices.json" ]]
}

@test "slice emits valid compact slice objects" {
  run bash "$LUMBERHACK_DIR/slice.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e '. | length > 0' .lumber-hack/runs/001/slices.json > /dev/null
  jq -e '.[0].discipline' .lumber-hack/runs/001/slices.json > /dev/null
  jq -e '.[0].slice' .lumber-hack/runs/001/slices.json > /dev/null
  jq -e '.[0].context' .lumber-hack/runs/001/slices.json > /dev/null
  jq -e 'all(.[]; has("estimated_tickets") | not)' .lumber-hack/runs/001/slices.json > /dev/null
  jq -e 'all(.[]; has("priority") | not)' .lumber-hack/runs/001/slices.json > /dev/null
  jq -e '
    [.[].slice_id] == ["slice-1","slice-2","slice-3","slice-4","slice-5","slice-6","slice-7","slice-8","slice-9","slice-10"]
    and [.[].candidate_ordinal] == [0,1,2,3,4,5,6,7,8,9]
    and all(.[]; .slice_role == "implementation" and .acceptance_for == [])
  ' .lumber-hack/runs/001/slices.json > /dev/null
  jq -e '.schema_version == 2 and .status == "linked" and .slices == $slices[0] and .flags == $flags[0]' \
    --slurpfile slices .lumber-hack/runs/001/slices.json \
    --slurpfile flags .lumber-hack/runs/001/slice-flags.json \
    .lumber-hack/runs/001/slice-graph.json > /dev/null
}

@test "slice preserves workflow-first ordering" {
  run bash "$LUMBERHACK_DIR/slice.sh" --run 001
  [ "$status" -eq 0 ]

  actual=$(jq -r '.[].slice' .lumber-hack/runs/001/slices.json | tr -d '\r')
  expected="Bootstrap Windows Desktop Shell
Create Edit Session Model
Implement Media Import and Track Discovery
Build Timeline and Waveform Representation
Apply Point-Based Gain Envelopes for Preview
Implement Corrected Video Render Pipeline
Build Video Open Workflow
Render Track Timeline View
Add Volume Control Point Editing
Wire Preview and Export Controls"
  [ "$actual" = "$expected" ]
}

@test "slice updates meta.json" {
  run bash "$LUMBERHACK_DIR/slice.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e '.status == "slice_complete"' .lumber-hack/runs/001/meta.json > /dev/null
  jq -e '.slice_count == 10' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "slice writes upstream scope warnings for mixed workflow slices" {
  run bash "$LUMBERHACK_DIR/slice.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e 'map(select(.discipline == "Frontend" and .slice == "Wire Preview and Export Controls")) | length == 1' .lumber-hack/runs/001/slice-flags.json > /dev/null
  jq -e 'map(select(.discipline == "Frontend" and .slice == "Wire Preview and Export Controls"))[0].flags | length >= 1' .lumber-hack/runs/001/slice-flags.json > /dev/null
  grep -q '^# Slice Flags' .lumber-hack/runs/001/slice-flags.md
  grep -q 'preview and export workflow ownership' .lumber-hack/runs/001/slice-flags.md
  grep -q 'Wire Preview and Export Controls' .lumber-hack/runs/001/slice-flags.md
}

@test "slice adds timing-risk flags for mixed workflow UI slices" {
  run bash "$LUMBERHACK_DIR/slice.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e '
    any(
      .[];
      .discipline == "Frontend"
      and .slice == "Wire Preview and Export Controls"
      and any(.flags[]?; .kind == "timing_risk")
    )
  ' .lumber-hack/runs/001/slice-flags.json > /dev/null
  grep -q '## Timing Risks' .lumber-hack/runs/001/slice-flags.md
}

@test "slice supports --json output" {
  run bash "$LUMBERHACK_DIR/slice.sh" --quiet --run 001 --json
  [ "$status" -eq 0 ]

  echo "$output" | jq -e '.run_id == "001"' > /dev/null
  echo "$output" | jq -e '.slices | length == 10' > /dev/null
  echo "$output" | jq -e '.slice_flags_json != null' > /dev/null
  echo "$output" | jq -e '.slice_flags != null' > /dev/null
}

@test "slice --discipline appends candidates without publishing a mixed graph" {
  cat > .lumber-hack/runs/001/slice-candidates.json <<'EOF'
[
  {
    "discipline": "DevOps",
    "slice": "Preexisting Baseline Slice",
    "context": "Keep this artifact while adding new slices."
  }
]
EOF
  cat > .lumber-hack/runs/001/slice-candidate-flags.json <<'EOF'
[
  {
    "discipline": "DevOps",
    "slice": "Preexisting Baseline Slice",
    "flags": [
      {
        "kind": "scope_risk",
        "summary": "Baseline",
        "details": "Existing artifact should remain after partial slicing."
      }
    ]
  }
]
EOF
  jq -n \
    --slurpfile slices .lumber-hack/runs/001/slice-candidates.json \
    --slurpfile flags .lumber-hack/runs/001/slice-candidate-flags.json \
    '{schema_version:1,slices:$slices[0],flags:$flags[0]}' \
    > .lumber-hack/runs/001/slice-candidate-state.json

  run bash "$LUMBERHACK_DIR/slice.sh" --quiet --run 001 --discipline Architecture
  [ "$status" -eq 0 ]

  jq -e '. | length == 3' .lumber-hack/runs/001/slice-candidates.json > /dev/null
  jq -e '.[] | select(.discipline == "DevOps" and .slice == "Preexisting Baseline Slice")' .lumber-hack/runs/001/slice-candidates.json > /dev/null
  jq -e '([.[] | select(.discipline == "Architecture") | .slice] | sort) == ["Bootstrap Windows Desktop Shell","Create Edit Session Model"]' .lumber-hack/runs/001/slice-candidates.json > /dev/null
  jq -e '.[] | select(.discipline == "DevOps" and .slice == "Preexisting Baseline Slice") | .flags[0].summary == "Baseline"' .lumber-hack/runs/001/slice-candidate-flags.json > /dev/null
  [[ ! -e .lumber-hack/runs/001/slice-graph.json ]]
}

@test "slice candidate state restores interrupted projection writes" {
  run bash "$LUMBERHACK_DIR/slice.sh" --quiet --run 001
  [ "$status" -eq 0 ]

  printf '{\n' > .lumber-hack/runs/001/slice-candidates.json
  printf '[]\n' > .lumber-hack/runs/001/slice-candidate-flags.json

  run bash "$LUMBERHACK_DIR/slice.sh" --quiet --run 001 --finalize
  [ "$status" -eq 0 ]
  jq -e '.schema_version == 1 and (.slices | length) == 10 and (.flags | length) == 10' \
    .lumber-hack/runs/001/slice-candidate-state.json > /dev/null
  jq -e 'length == 10' .lumber-hack/runs/001/slice-candidates.json > /dev/null
  jq -e 'length == 10' .lumber-hack/runs/001/slice-candidate-flags.json > /dev/null
  _slices_graph_artifacts_valid .lumber-hack/runs/001
}

@test "slice dependency linking retries invalid output with contract feedback" {
  attempt_file="$BATS_TEST_TMPDIR/slice-dependency-attempts"

  run env \
    SLICE_DEPENDENCY_MODE=invalid_once \
    SLICE_DEPENDENCY_ATTEMPT_FILE="$attempt_file" \
    bash "$LUMBERHACK_DIR/slice.sh" --quiet --run 001

  [ "$status" -eq 0 ]
  [ "$(cat "$attempt_file")" -eq 2 ]
  jq -e '.retry_feedback | contains("must return an object with slices and flags arrays")' \
    .lumber-hack/runs/001/agent-tasks/slice-dependencies/002/request.json > /dev/null
  _slices_graph_artifacts_valid .lumber-hack/runs/001
}

@test "slice dependency linking fails closed after bounded invalid output" {
  attempt_file="$BATS_TEST_TMPDIR/slice-dependency-attempts"

  run env \
    SLICE_DEPENDENCY_MODE=invalid_always \
    SLICE_DEPENDENCY_ATTEMPT_FILE="$attempt_file" \
    bash "$LUMBERHACK_DIR/slice.sh" --quiet --run 001

  [ "$status" -ne 0 ]
  [ "$(cat "$attempt_file")" -eq 2 ]
  [[ "$output" == *"Slice dependency linking failed"* ]]
  [[ ! -e .lumber-hack/runs/001/slice-graph.json ]]
  [[ ! -e .lumber-hack/runs/001/slices.json ]]
  [[ -f .lumber-hack/runs/001/slice-candidate-state.json ]]
}

@test "acceptance slices publish integrated ownership and ticket prerequisites" {
  run env SLICE_DEPENDENCY_MODE=acceptance \
    bash "$LUMBERHACK_DIR/slice.sh" --quiet --run 001
  [ "$status" -eq 0 ]
  jq -e '
    .[9].slice_role == "acceptance"
    and .[9].acceptance_for == ["slice-6", "slice-9"]
    and .[9].depends_on_slices == ["slice-6", "slice-9"]
  ' .lumber-hack/runs/001/slices.json > /dev/null

  jq '.[0:9]' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/unapproved_tickets.json" \
    > .lumber-hack/runs/001/unapproved_tickets.json
  jq '.[0:9]' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/ticket-sources.json" \
    > .lumber-hack/runs/001/ticket-sources.json
  run bash "$LUMBERHACK_DIR/ticket.sh" --quiet --run 001 \
    --discipline Frontend --slice "Wire Preview and Export Controls"
  [ "$status" -eq 0 ]
  jq -e '.[9].dependencies == [6, 9]' .lumber-hack/runs/001/unapproved_tickets.json > /dev/null
  jq -e '.[9].slice_id == "slice-10" and .[9].id == 10' \
    .lumber-hack/runs/001/ticket-sources.json > /dev/null
}

@test "slice salvages valid slices when only planning flags are malformed" {
  run env SLICE_INVALID_FLAGS=1 bash "$LUMBERHACK_DIR/slice.sh" --quiet --run 001
  [ "$status" -eq 0 ]

  jq -e '. | length == 10' .lumber-hack/runs/001/slices.json > /dev/null
  jq -e 'any(.[]; .discipline == "Frontend" and .slice == "Wire Preview and Export Controls")' .lumber-hack/runs/001/slice-flags.json > /dev/null
  jq -e 'all(.[]; all(.flags[]?; (.summary | length) > 0 and (.details | length) > 0))' .lumber-hack/runs/001/slice-flags.json > /dev/null
}

@test "slice passes PIPELINE_TIMEOUT_SLICE to the coding agent" {
  MOCK_BIN_DIR=$(create_mock_coding_agent)
  timeout_duration_log="$TEST_PROJECT_DIR/slice-timeout-duration.log"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_SLICE" "65"

  run env \
    SLICE_INVALID_FLAGS=1 \
    PATH="$MOCK_BIN_DIR:$PATH" \
    TIMEOUT_DURATION_LOG="$timeout_duration_log" \
    bash "$LUMBERHACK_DIR/slice.sh" --run 001
  [ "$status" -eq 0 ]
  [[ "$(cat "$timeout_duration_log")" == "65s" ]]
}
