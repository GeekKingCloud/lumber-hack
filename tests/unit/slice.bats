#!/usr/bin/env bats
# tests/unit/slice.bats — tests for slice.sh

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"

  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/disciplines.json" .lumber-hack/runs/001/

  source "$LUMBERHACK_DIR/funcs/llm.sh"

  _llm_call() {
    local prompt="$2"
    local discipline

    discipline=$(printf '%s' "$prompt" | awk '/^# Discipline: /{sub(/^# Discipline: /, ""); print; exit}')
    case "$discipline" in
      Architecture|Core)
        jq -nc \
          --arg discipline "$discipline" \
          --argjson slices "$(jq -c --arg discipline "$discipline" 'map(select(.discipline == $discipline))' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json")" \
          '{slices: $slices, flags: []}'
        ;;
      Frontend)
        if [[ "${SLICE_INVALID_FLAGS:-0}" == "1" ]]; then
          jq -nc \
            --argjson slices "$(jq -c 'map(select(.discipline == "Frontend"))' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json")" \
            '{
              slices: $slices,
              flags: [
                {
                  slice: "Wire Preview and Export Controls",
                  kind: "scope_risk",
                  summary: ""
                }
              ]
            }'
        else
          jq -nc \
            --argjson slices "$(jq -c 'map(select(.discipline == "Frontend"))' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json")" \
            '{
              slices: $slices,
              flags: [
                {
                  slice: "Wire Preview and Export Controls",
                  kind: "scope_risk",
                  summary: "Slice mixes preview and export workflow ownership",
                  details: "Keep preview/playback ownership separate from export/render ownership so downstream tickets stay narrow and avoid overlap."
                }
              ]
            }'
        fi
        ;;
      *)
        return 1
        ;;
    esac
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

@test "slice creates slices.json" {
  run bash "$LUMBERHACK_DIR/slice.sh" --run 001
  [ "$status" -eq 0 ]

  [[ -f ".lumber-hack/runs/001/slices.json" ]]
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
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet slice --run 001 --json
  [ "$status" -eq 0 ]

  echo "$output" | jq -e '.run_id == "001"' > /dev/null
  echo "$output" | jq -e '.slices | length == 10' > /dev/null
  echo "$output" | jq -e '.slice_flags_json != null' > /dev/null
  echo "$output" | jq -e '.slice_flags != null' > /dev/null
}

@test "slice --discipline appends to existing slices and flags" {
  cat > .lumber-hack/runs/001/slices.json <<'EOF'
[
  {
    "discipline": "DevOps",
    "slice": "Preexisting Baseline Slice",
    "context": "Keep this artifact while adding new slices."
  }
]
EOF
  cat > .lumber-hack/runs/001/slice-flags.json <<'EOF'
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

  run bash "$LUMBERHACK_DIR/slice.sh" --quiet --run 001 --discipline Architecture
  [ "$status" -eq 0 ]

  jq -e '. | length == 3' .lumber-hack/runs/001/slices.json > /dev/null
  jq -e '.[] | select(.discipline == "DevOps" and .slice == "Preexisting Baseline Slice")' .lumber-hack/runs/001/slices.json > /dev/null
  jq -e '([.[] | select(.discipline == "Architecture") | .slice] | sort) == ["Bootstrap Windows Desktop Shell","Create Edit Session Model"]' .lumber-hack/runs/001/slices.json > /dev/null
  jq -e '.[] | select(.discipline == "DevOps" and .slice == "Preexisting Baseline Slice") | .flags[0].summary == "Baseline"' .lumber-hack/runs/001/slice-flags.json > /dev/null
}

@test "slice salvages valid slices when only planning flags are malformed" {
  run env SLICE_INVALID_FLAGS=1 bash "$LUMBERHACK_DIR/slice.sh" --quiet --run 001
  [ "$status" -eq 0 ]

  jq -e '. | length == 10' .lumber-hack/runs/001/slices.json > /dev/null
  jq -e 'any(.[]; .discipline == "Frontend" and .slice == "Wire Preview and Export Controls")' .lumber-hack/runs/001/slice-flags.json > /dev/null
  jq -e 'all(.[]; all(.flags[]?; (.summary | length) > 0 and (.details | length) > 0))' .lumber-hack/runs/001/slice-flags.json > /dev/null
}

@test "slice repair passes PIPELINE_TIMEOUT_SLICE to the coding agent" {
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
