#!/usr/bin/env bats
# tests/unit/ticketer.bats — tests for ticketer.sh

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  create_mock_coding_agent >/dev/null

  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumberhack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumberhack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/disciplines.json" .lumberhack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json" .lumberhack/runs/001/
  cat > .lumberhack/runs/001/slice-flags.json <<'EOF'
[
  {"discipline":"Architecture","slice":"Bootstrap Windows Desktop Shell","flags":[]},
  {"discipline":"Architecture","slice":"Create Edit Session Model","flags":[]},
  {"discipline":"Core","slice":"Implement Media Import and Track Discovery","flags":[]},
  {"discipline":"Core","slice":"Build Timeline and Waveform Representation","flags":[]},
  {"discipline":"Core","slice":"Apply Point-Based Gain Envelopes for Preview","flags":[]},
  {"discipline":"Core","slice":"Implement Corrected Video Render Pipeline","flags":[]},
  {"discipline":"Frontend","slice":"Build Video Open Workflow","flags":[]},
  {"discipline":"Frontend","slice":"Render Track Timeline View","flags":[]},
  {"discipline":"Frontend","slice":"Add Volume Control Point Editing","flags":[]},
  {"discipline":"Frontend","slice":"Wire Preview and Export Controls","flags":[{"kind":"scope_risk","summary":"Slice mixes preview and export workflow ownership","details":"Keep preview/playback ownership separate from export/render ownership so downstream tickets stay narrow and avoid overlap."}]}
]
EOF
  export BATS_TEST_DIRNAME
}

teardown() {
  teardown_project
}

@test "ticketer creates unapproved_tickets.json and ticketer-flags.md" {
  run bash "$LUMBERHACK_DIR/ticketer.sh" --run 001
  [ "$status" -eq 0 ]

  [[ -f ".lumberhack/runs/001/unapproved_tickets.json" ]]
  [[ -f ".lumberhack/runs/001/ticketer-flags.json" ]]
  [[ -f ".lumberhack/runs/001/ticketer-flags.md" ]]
}

@test "ticketer supports command-local json output" {
  run bash "$LUMBERHACK_DIR/lumberhack.sh" ticketer --run 001 --json
  [ "$status" -eq 0 ]
  json_output=$(printf '%s\n' "$output" | sed -n '/^{/,$p')
  [ "$(printf '%s\n' "$json_output" | jq -r '.run_id')" = "001" ]
  [ "$(printf '%s\n' "$json_output" | jq -r '.next')" = "realign" ]
}

@test "ticketer reproduces sequential tickets from slices" {
  run bash "$LUMBERHACK_DIR/ticketer.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e '. | length == 10' .lumberhack/runs/001/unapproved_tickets.json > /dev/null
  jq -e '.[0].id == 1 and .[0].title == "Bootstrap Windows Desktop Shell"' .lumberhack/runs/001/unapproved_tickets.json > /dev/null
  jq -e '.[9].id == 10 and .[9].title == "Wire Preview and Export Controls"' .lumberhack/runs/001/unapproved_tickets.json > /dev/null
  jq -e '[.[].id] | . == [1,2,3,4,5,6,7,8,9,10]' .lumberhack/runs/001/unapproved_tickets.json > /dev/null
}

@test "ticketer preserves structured descriptions and discipline ownership" {
  run bash "$LUMBERHACK_DIR/ticketer.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e 'all(.[]; (.description | contains("## Project Context")) and (.description | contains("## Ticket Context")) and (.description | contains("## Acceptance Criteria")))' .lumberhack/runs/001/unapproved_tickets.json > /dev/null
  jq -e '.[0].disciplines == ["Architecture"]' .lumberhack/runs/001/unapproved_tickets.json > /dev/null
  jq -e '.[6].disciplines == ["Frontend"]' .lumberhack/runs/001/unapproved_tickets.json > /dev/null
}

@test "ticketer writes no concerns when slices do not flag any" {
  run bash "$LUMBERHACK_DIR/ticketer.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e 'length == 10' .lumberhack/runs/001/ticketer-flags.json > /dev/null
  grep -q '^# Ticketer Flags' .lumberhack/runs/001/ticketer-flags.md
  grep -q 'No missing counterparts flagged.' .lumberhack/runs/001/ticketer-flags.md
}

@test "ticketer adds deterministic timing-risk flags for runtime-heavy UI tickets" {
  run bash "$LUMBERHACK_DIR/ticketer.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e '
    any(
      .[];
      .discipline == "Frontend"
      and .slice == "Wire Preview and Export Controls"
      and any(.flags[]?; .kind == "timing_risk")
    )
  ' .lumberhack/runs/001/ticketer-flags.json > /dev/null
  grep -q '## Timing Risks' .lumberhack/runs/001/ticketer-flags.md
}

@test "ticketer does not flag import workflow UI tickets as timing risk without heavy runtime wiring" {
  run bash "$LUMBERHACK_DIR/ticketer.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e '
    all(
      .[];
      if .discipline == "Frontend" and .slice == "Build Video Open Workflow" then
        all(.flags[]?; .kind != "timing_risk")
      else
        true
      end
    )
  ' .lumberhack/runs/001/ticketer-flags.json > /dev/null
}

@test "ticketer prompt receives the parent discipline brief and only the matching slice flags" {
  captured_prompt_file="$TEST_PROJECT_DIR/ticketer-prompt.txt"

  run env \
    TICKETER_CAPTURE_PROMPT_FILE="$captured_prompt_file" \
    TICKETER_CAPTURE_PROMPT_SLICE="Wire Preview and Export Controls" \
    bash "$LUMBERHACK_DIR/ticketer.sh" --run 001
  [ "$status" -eq 0 ]

  grep -q '# Discipline Brief' "$captured_prompt_file"
  grep -q 'Own the user-visible editing workflow' "$captured_prompt_file"
  grep -q '"slice":"Wire Preview and Export Controls"' "$captured_prompt_file"
  grep -q 'Slice mixes preview and export workflow ownership' "$captured_prompt_file"
  run grep -q '"slice":"Build Video Open Workflow"' "$captured_prompt_file"
  [ "$status" -eq 1 ]
}

@test "ticketer updates meta.json" {
  run bash "$LUMBERHACK_DIR/ticketer.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e '.status == "ticketer_complete"' .lumberhack/runs/001/meta.json > /dev/null
  jq -e '.unapproved_ticket_count == 10' .lumberhack/runs/001/meta.json > /dev/null
}

@test "ticketer preserves parseable contract-violating tickets for realign" {
  run env TICKETER_RESPONSE_MODE=invalid_discipline bash "$LUMBERHACK_DIR/ticketer.sh" --run 001
  [ "$status" -eq 0 ]

  [[ -f ".lumberhack/runs/001/ticketer-contract-failures.json" ]]
  jq -e 'length == 1' .lumberhack/runs/001/ticketer-contract-failures.json > /dev/null
  jq -e '.[0].slice == "Bootstrap Windows Desktop Shell" and .[0].salvaged_to_draft == true' .lumberhack/runs/001/ticketer-contract-failures.json > /dev/null
  jq -e '.[0].disciplines == ["Platform"]' .lumberhack/runs/001/unapproved_tickets.json > /dev/null
  jq -e 'any(.[]; (.discipline == "Architecture" and .slice == "Bootstrap Windows Desktop Shell" and any(.flags[]?; .summary == "Ticketer description quality repair needed")))' .lumberhack/runs/001/ticketer-flags.json > /dev/null
  jq -e '.ticketer_contract_failure_count == 1' .lumberhack/runs/001/meta.json > /dev/null
}

@test "ticketer preserves parseable weak descriptions as quality repair-needed drafts" {
  run env TICKETER_RESPONSE_MODE=weak_description bash "$LUMBERHACK_DIR/ticketer.sh" --run 001
  [ "$status" -eq 0 ]

  [[ -f ".lumberhack/runs/001/ticketer-contract-failures.json" ]]
  jq -e 'length == 1' .lumberhack/runs/001/ticketer-contract-failures.json > /dev/null
  jq -e '.[0].slice == "Bootstrap Windows Desktop Shell"' .lumberhack/runs/001/ticketer-contract-failures.json > /dev/null
  jq -e 'any(.[]; any(.flags[]?; .summary == "Ticketer description quality repair needed"))' .lumberhack/runs/001/ticketer-flags.json > /dev/null
  jq -e '.[0].description | contains("TBD")' .lumberhack/runs/001/unapproved_tickets.json > /dev/null
}

@test "ticketer allows a uniform size and priority queue when the model returns one intentionally" {
  run env TICKETER_RESPONSE_MODE=uniform bash "$LUMBERHACK_DIR/ticketer.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e 'length == 10' .lumberhack/runs/001/ticketer-contract-failures.json > /dev/null
  jq -e 'all(.[]; .salvaged_to_draft == true)' .lumberhack/runs/001/ticketer-contract-failures.json > /dev/null
  jq -e '.ticketer_contract_failure_count == 10' .lumberhack/runs/001/meta.json > /dev/null
  jq -e 'all(.[]; .size == "M" and .priority == "P1")' .lumberhack/runs/001/unapproved_tickets.json > /dev/null
}

@test "ticketer --discipline --slice appends to existing queue and preserves prior flags" {
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" .lumberhack/runs/001/unapproved_tickets.json
  cat > .lumberhack/runs/001/ticketer-flags.json <<'EOF'
[
  {
    "discipline": "Architecture",
    "slice": "Bootstrap Windows Desktop Shell",
    "flags": [
      {
        "kind": "weak_ticket",
        "summary": "Existing checkpoint",
        "details": "Keep this marker when appending in partial runs."
      }
    ]
  }
]
EOF

  run bash "$LUMBERHACK_DIR/ticketer.sh" --quiet --run 001 --discipline Architecture --slice "Bootstrap Windows Desktop Shell"
  [ "$status" -eq 0 ]

  jq -e '. | length == 11' .lumberhack/runs/001/unapproved_tickets.json > /dev/null
  jq -e '.[] | select(.discipline == "Architecture" and .slice == "Bootstrap Windows Desktop Shell" and any(.flags[]; .summary == "Existing checkpoint"))' .lumberhack/runs/001/ticketer-flags.json > /dev/null
  jq -e '.[] | select(.discipline == "Architecture" and .slice == "Bootstrap Windows Desktop Shell" and (.flags | any(.summary == "Existing checkpoint")))' .lumberhack/runs/001/ticketer-flags.json > /dev/null
}
