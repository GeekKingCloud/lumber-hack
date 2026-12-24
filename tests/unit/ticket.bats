#!/usr/bin/env bats
# tests/unit/ticket.bats — tests for ticket generation

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"

  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/disciplines.json" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json" .lumber-hack/runs/001/
  cat > .lumber-hack/runs/001/slice-flags.json <<'EOF'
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
  seed_linked_slice_graph .lumber-hack/runs/001

  _set_config_var "$CONFIG_FILE" "CODING_AGENT" "test_coding_agent"
  # Keep deterministic mock-agent tests off the Windows/MSYS watchdog path;
  # watchdog behavior is covered separately in pipeline.bats and coding_agent.bats.
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_TICKET" "0"
}

teardown() {
  teardown_project
}

@test "ticket creates unapproved_tickets.json and ticket-flags.md" {
  run bash "$LUMBERHACK_DIR/ticket.sh" --run 001
  [ "$status" -eq 0 ]

  [[ -f ".lumber-hack/runs/001/unapproved_tickets.json" ]]
  [[ -f ".lumber-hack/runs/001/ticket-sources.json" ]]
  [[ -f ".lumber-hack/runs/001/ticket-flags.json" ]]
  [[ -f ".lumber-hack/runs/001/ticket-flags.md" ]]
  jq -e 'length == 10 and .[0] == {"id":1,"slice_id":"slice-1","discipline":"Architecture","slice":"Bootstrap Windows Desktop Shell"}' .lumber-hack/runs/001/ticket-sources.json > /dev/null
}

@test "ticket supports command-local json output" {
  run bash "$LUMBERHACK_DIR/ticket.sh" --run 001 --json
  [ "$status" -eq 0 ]
  json_output=$(printf '%s\n' "$output" | sed -n '/^{/,$p')
  [ "$(printf '%s\n' "$json_output" | jq -r '.run_id')" = "001" ]
  [ "$(printf '%s\n' "$json_output" | jq -r '.next')" = "realign" ]
}

@test "ticket reproduces sequential tickets from slices" {
  run bash "$LUMBERHACK_DIR/ticket.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e '. | length == 10' .lumber-hack/runs/001/unapproved_tickets.json > /dev/null
  jq -e '.[0].id == 1 and .[0].title == "Bootstrap Windows Desktop Shell"' .lumber-hack/runs/001/unapproved_tickets.json > /dev/null
  jq -e '.[9].id == 10 and .[9].title == "Wire Preview and Export Controls"' .lumber-hack/runs/001/unapproved_tickets.json > /dev/null
  jq -e '[.[].id] | . == [1,2,3,4,5,6,7,8,9,10]' .lumber-hack/runs/001/unapproved_tickets.json > /dev/null
  jq -e '[.[].dependencies] == [[],[1],[2],[3],[4],[5],[3],[4,7],[5,8],[6,9]]' .lumber-hack/runs/001/unapproved_tickets.json > /dev/null
  jq -e '[.[].slice_id] == ["slice-1","slice-2","slice-3","slice-4","slice-5","slice-6","slice-7","slice-8","slice-9","slice-10"]' .lumber-hack/runs/001/ticket-sources.json > /dev/null
}

@test "ticket preserves structured descriptions and discipline ownership" {
  run bash "$LUMBERHACK_DIR/ticket.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e 'all(.[]; (.description | contains("## Project Context")) and (.description | contains("## Ticket Context")) and (.description | contains("## Acceptance Criteria")))' .lumber-hack/runs/001/unapproved_tickets.json > /dev/null
  jq -e '.[0].disciplines == ["Architecture"]' .lumber-hack/runs/001/unapproved_tickets.json > /dev/null
  jq -e '.[6].disciplines == ["Frontend"]' .lumber-hack/runs/001/unapproved_tickets.json > /dev/null
}

@test "ticket writes no concerns when slices do not flag any" {
  run bash "$LUMBERHACK_DIR/ticket.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e 'length == 10' .lumber-hack/runs/001/ticket-flags.json > /dev/null
  grep -q '^# Ticket Flags' .lumber-hack/runs/001/ticket-flags.md
  grep -q 'No missing counterparts flagged.' .lumber-hack/runs/001/ticket-flags.md
}

@test "ticket adds deterministic timing-risk flags for runtime-heavy UI tickets" {
  run bash "$LUMBERHACK_DIR/ticket.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e '
    any(
      .[];
      .discipline == "Frontend"
      and .slice == "Wire Preview and Export Controls"
      and any(.flags[]?; .kind == "timing_risk")
    )
  ' .lumber-hack/runs/001/ticket-flags.json > /dev/null
  grep -q '## Timing Risks' .lumber-hack/runs/001/ticket-flags.md
}

@test "ticket does not flag import workflow UI tickets as timing risk without heavy runtime wiring" {
  run bash "$LUMBERHACK_DIR/ticket.sh" --run 001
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
  ' .lumber-hack/runs/001/ticket-flags.json > /dev/null
}

@test "ticket prompt receives the parent discipline brief and only the matching slice flags" {
  run bash "$LUMBERHACK_DIR/ticket.sh" --run 001
  [ "$status" -eq 0 ]

  request_file=$(find .lumber-hack/runs/001/agent-tasks/ticket -name request.json -print \
    | while IFS= read -r file; do
        if jq -e '.slice.slice == "Wire Preview and Export Controls"' "$file" >/dev/null 2>&1; then
          printf '%s\n' "$file"
          break
        fi
      done)

  [[ -n "$request_file" ]]
  jq -e --slurpfile drafts .lumber-hack/runs/001/unapproved_tickets.json '
    (.existing_tickets | length) > 0 and all(.existing_tickets[];
      . as $prior | ($drafts[0][] | select(.id == $prior.id)) as $full |
      ($prior.description | startswith("## Ticket Context")) and
      ($full.description | startswith("## Project Context") and endswith($prior.description)) and
      ($prior.description | contains("## Acceptance Criteria") and contains("## Local Verification")) and
      (($prior | del(.description)) == ($full | del(.description))))
  ' "$request_file" > /dev/null
  jq -e '.discipline_context | contains("Own the user-visible editing workflow")' "$request_file" > /dev/null
  jq -e '.slices_file == (.run_dir + "/slices.json")' "$request_file" > /dev/null
  slices_file=$(jq -r '.slices_file' "$request_file")
  [[ -f "$slices_file" ]]
  jq -e 'length == 10 and any(.[]; .slice == "Build Video Open Workflow") and any(.[]; .slice == "Wire Preview and Export Controls")' "$slices_file" > /dev/null
  jq -e '.slice.slice == "Wire Preview and Export Controls"' "$request_file" > /dev/null
  jq -e 'any(.slice_flags.flags[]?; .summary == "Slice mixes preview and export workflow ownership")' "$request_file" > /dev/null
  jq -e '.slice.slice != "Build Video Open Workflow"' "$request_file" > /dev/null

  early_request_file=$(find .lumber-hack/runs/001/agent-tasks/ticket -name request.json -print \
    | while IFS= read -r file; do
        if jq -e '.slice.slice == "Bootstrap Windows Desktop Shell"' "$file" >/dev/null 2>&1; then
          printf '%s\n' "$file"
          break
        fi
      done)

  [[ -n "$early_request_file" ]]
  jq -e '.existing_tickets == []' "$early_request_file" > /dev/null
  early_slices_file=$(jq -r '.slices_file' "$early_request_file")
  jq -e 'any(.[]; .slice == "Wire Preview and Export Controls")' "$early_slices_file" > /dev/null
}

@test "ticket writes acceptance slices as distinct proof work without product implementation" {
  run_dir=.lumber-hack/runs/001
  jq '.[9].slice_role="acceptance" | .[9].acceptance_for=["slice-1","slice-2","slice-3","slice-4","slice-5","slice-6","slice-7","slice-8","slice-9"]' \
    "$run_dir/slices.json" > "$run_dir/slices.tmp" && mv "$run_dir/slices.tmp" "$run_dir/slices.json"
  jq --slurpfile slices "$run_dir/slices.json" '.slices=$slices[0]' \
    "$run_dir/slice-graph.json" > "$run_dir/slice-graph.tmp" && mv "$run_dir/slice-graph.tmp" "$run_dir/slice-graph.json"
  jq '.[0:9]' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" > "$run_dir/unapproved_tickets.json"
  jq '[.[0:9] | to_entries[] | {
        id:(.key + 1),
        discipline:.value.discipline,
        slice:.value.slice,
        slice_id:.value.slice_id
      }]' "$run_dir/slices.json" > "$run_dir/ticket-sources.json"
  printf '[]\n' > "$run_dir/ticket-flags.json"

  run bash "$LUMBERHACK_DIR/ticket.sh" --quiet --run 001 \
    --discipline Frontend --slice "Wire Preview and Export Controls"
  [ "$status" -eq 0 ]
  jq -e '.[9].dependencies == [6,9]' "$run_dir/unapproved_tickets.json" > /dev/null
  jq -e '.[9].description | contains("Add no product implementation")' "$run_dir/unapproved_tickets.json" > /dev/null
  request_file=$(find "$run_dir/agent-tasks/ticket" -name request.json -print | sort | tail -n 1)
  jq -e '.slice.slice_role == "acceptance" and (.slice.acceptance_for | length) == 9' "$request_file" > /dev/null
}

@test "ticket retries invalid overlap references and preserves a calibrated fallback handoff" {
  run env TICKET_OVERLAP_SCENARIO=1 bash "$LUMBERHACK_DIR/ticket.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e 'length == 10' .lumber-hack/runs/001/unapproved_tickets.json > /dev/null
  jq -e '
    .[]
    | select(.id == 10)
    | .size == "S"
      and .priority == "P2"
      and .dependencies == [6, 9]
      and (.description | contains("Run `npm test` as the acceptable cheap regression rerun."))
  ' .lumber-hack/runs/001/unapproved_tickets.json > /dev/null
  jq -e '
    .[]
    | select(.slice == "Wire Preview and Export Controls")
    | any(
        .flags[]?;
        .kind == "overlap"
        and .ticket_ids == [7]
        and (.details | contains("acceptable cheap regression rerun"))
      )
  ' .lumber-hack/runs/001/ticket-flags.json > /dev/null
  ! jq -e 'any(.[]; any(.flags[]?; (.ticket_ids // []) | index(999)))' \
    .lumber-hack/runs/001/ticket-flags.json > /dev/null

  retry_request_file=$(find .lumber-hack/runs/001/agent-tasks/ticket -name request.json -print \
    | while IFS= read -r file; do
        if jq -e '
          .slice.slice == "Wire Preview and Export Controls"
          and (.retry_feedback | contains("invalid IDs: 999"))
        ' "$file" >/dev/null 2>&1; then
          printf '%s\n' "$file"
          break
        fi
      done)
  [[ -n "$retry_request_file" ]]
  jq -e '.required_dependency_ids == [6, 9]' "$retry_request_file" > /dev/null
}

@test "ticket updates meta.json" {
  run bash "$LUMBERHACK_DIR/ticket.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e '.status == "ticket_complete"' .lumber-hack/runs/001/meta.json > /dev/null
  jq -e '.unapproved_ticket_count == 10' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "ticket preserves parseable contract-violating tickets for realign" {
  run env TICKET_WEAK_DISCIPLINE=1 bash "$LUMBERHACK_DIR/ticket.sh" --run 001
  [ "$status" -eq 0 ]

  [[ -f ".lumber-hack/runs/001/ticket-contract-failures.json" ]]
  jq -e 'length == 1' .lumber-hack/runs/001/ticket-contract-failures.json > /dev/null
  jq -e '.[0].slice == "Bootstrap Windows Desktop Shell" and .[0].salvaged_to_draft == true' .lumber-hack/runs/001/ticket-contract-failures.json > /dev/null
  jq -e '.[0].disciplines == ["Platform"]' .lumber-hack/runs/001/unapproved_tickets.json > /dev/null
  jq -e 'any(.[]; (.discipline == "Architecture" and .slice == "Bootstrap Windows Desktop Shell" and any(.flags[]?; .summary == "Ticket description quality repair needed")))' .lumber-hack/runs/001/ticket-flags.json > /dev/null
  jq -e '.ticket_contract_failure_count == 1' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "ticket preserves parseable weak descriptions as quality repair-needed drafts" {
  run env TICKET_WEAK_DESCRIPTION=1 bash "$LUMBERHACK_DIR/ticket.sh" --run 001
  [ "$status" -eq 0 ]

  [[ -f ".lumber-hack/runs/001/ticket-contract-failures.json" ]]
  jq -e 'length == 1' .lumber-hack/runs/001/ticket-contract-failures.json > /dev/null
  jq -e '.[0].slice == "Bootstrap Windows Desktop Shell"' .lumber-hack/runs/001/ticket-contract-failures.json > /dev/null
  jq -e 'any(.[]; any(.flags[]?; .summary == "Ticket description quality repair needed"))' .lumber-hack/runs/001/ticket-flags.json > /dev/null
  jq -e '.[0].description | contains("TBD")' .lumber-hack/runs/001/unapproved_tickets.json > /dev/null
}

@test "ticket allows a uniform size and priority queue when the agent returns one intentionally" {
  run env TICKET_UNIFORM_QUEUE=1 bash "$LUMBERHACK_DIR/ticket.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e 'length == 10' .lumber-hack/runs/001/ticket-contract-failures.json > /dev/null
  jq -e 'all(.[]; .salvaged_to_draft == true)' .lumber-hack/runs/001/ticket-contract-failures.json > /dev/null
  jq -e '.ticket_contract_failure_count == 10' .lumber-hack/runs/001/meta.json > /dev/null
  jq -e 'all(.[]; .size == "M" and .priority == "P1")' .lumber-hack/runs/001/unapproved_tickets.json > /dev/null
}

@test "ticket --discipline --slice appends to existing queue and preserves prior flags" {
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" .lumber-hack/runs/001/unapproved_tickets.json
  cat > .lumber-hack/runs/001/ticket-flags.json <<'EOF'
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

  run bash "$LUMBERHACK_DIR/ticket.sh" --quiet --run 001 --discipline Architecture --slice "Bootstrap Windows Desktop Shell"
  [ "$status" -eq 0 ]

  jq -e '. | length == 11' .lumber-hack/runs/001/unapproved_tickets.json > /dev/null
  jq -e '.[] | select(.discipline == "Architecture" and .slice == "Bootstrap Windows Desktop Shell" and any(.flags[]; .summary == "Existing checkpoint"))' .lumber-hack/runs/001/ticket-flags.json > /dev/null
  jq -e '.[] | select(.discipline == "Architecture" and .slice == "Bootstrap Windows Desktop Shell" and (.flags | any(.summary == "Existing checkpoint")))' .lumber-hack/runs/001/ticket-flags.json > /dev/null
}

@test "ticket request builder handles large existing draft queues" {
  {
    printf '['
    for i in {1..12}; do
      [[ "$i" -gt 1 ]] && printf ','
      printf '{"id":%s,"title":"Existing Ticket %s","description":"' "$i" "$i"
      printf '%*s' 6000 '' | tr ' ' A
      printf '","disciplines":["Architecture"],"size":"S","priority":"P2","dependencies":[]}'
    done
    printf ']'
  } > .lumber-hack/runs/001/unapproved_tickets.json
  cat > .lumber-hack/runs/001/ticket-sources.json <<'EOF'
[
  {"id":6,"slice_id":"slice-6","discipline":"Core","slice":"Implement Corrected Video Render Pipeline"},
  {"id":9,"slice_id":"slice-9","discipline":"Frontend","slice":"Add Volume Control Point Editing"}
]
EOF

  run bash "$LUMBERHACK_DIR/ticket.sh" --quiet --run 001 --discipline Frontend --slice "Wire Preview and Export Controls"
  [ "$status" -eq 0 ]

  jq -e 'length == 13 and .[12].id == 13' .lumber-hack/runs/001/unapproved_tickets.json > /dev/null
  request_file=$(find .lumber-hack/runs/001/agent-tasks/ticket -name request.json -print \
    | while IFS= read -r file; do
        if jq -e '.slice.slice == "Wire Preview and Export Controls"' "$file" >/dev/null 2>&1; then
          printf '%s\n' "$file"
          break
        fi
      done)

  [[ -n "$request_file" ]]
  jq -e '.existing_tickets | length == 12' "$request_file" > /dev/null
  jq -e '.required_dependency_ids == [6,9]' "$request_file" > /dev/null
  jq -e '.slices_file == (.run_dir + "/slices.json")' "$request_file" > /dev/null
}
