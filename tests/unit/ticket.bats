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

  source "$LUMBERHACK_DIR/funcs/llm.sh"

  _llm_call() {
    case "$2" in
      *'"slice":"Bootstrap Windows Desktop Shell"'*) jq -c '{ticket: (.[] | select(.title == "Bootstrap Windows Desktop Shell")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Create Edit Session Model"'*) jq -c '{ticket: (.[] | select(.title == "Create Edit Session Model")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Implement Media Import and Track Discovery"'*) jq -c '{ticket: (.[] | select(.title == "Implement Media Import and Track Discovery")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Build Timeline and Waveform Representation"'*) jq -c '{ticket: (.[] | select(.title == "Build Timeline and Waveform Representation")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Apply Point-Based Gain Envelopes for Preview"'*) jq -c '{ticket: (.[] | select(.title == "Apply Point-Based Gain Envelopes for Preview")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Implement Corrected Video Render Pipeline"'*) jq -c '{ticket: (.[] | select(.title == "Implement Corrected Video Render Pipeline")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Build Video Open Workflow"'*) jq -c '{ticket: (.[] | select(.title == "Build Video Open Workflow")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Render Track Timeline View"'*) jq -c '{ticket: (.[] | select(.title == "Render Track Timeline View")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Add Volume Control Point Editing"'*) jq -c '{ticket: (.[] | select(.title == "Add Volume Control Point Editing")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Wire Preview and Export Controls"'*) jq -c '{ticket: (.[] | select(.title == "Wire Preview and Export Controls")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *) return 1 ;;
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

@test "ticket creates unapproved_tickets.json and ticket-flags.md" {
  run bash "$LUMBERHACK_DIR/ticket.sh" --run 001
  [ "$status" -eq 0 ]

  [[ -f ".lumber-hack/runs/001/unapproved_tickets.json" ]]
  [[ -f ".lumber-hack/runs/001/ticket-flags.json" ]]
  [[ -f ".lumber-hack/runs/001/ticket-flags.md" ]]
}

@test "ticket supports command-local json output" {
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" ticket --run 001 --json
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
  captured_prompt_file="$TEST_PROJECT_DIR/ticket-prompt.txt"
  export captured_prompt_file

  _llm_call() {
    local prompt="$2"
    if [[ "$prompt" == *'"slice":"Wire Preview and Export Controls"'* ]]; then
      printf '%s' "$prompt" > "$captured_prompt_file"
    fi

    case "$prompt" in
      *'"slice":"Bootstrap Windows Desktop Shell"'*) jq -c '{ticket: (.[] | select(.title == "Bootstrap Windows Desktop Shell")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Create Edit Session Model"'*) jq -c '{ticket: (.[] | select(.title == "Create Edit Session Model")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Implement Media Import and Track Discovery"'*) jq -c '{ticket: (.[] | select(.title == "Implement Media Import and Track Discovery")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Build Timeline and Waveform Representation"'*) jq -c '{ticket: (.[] | select(.title == "Build Timeline and Waveform Representation")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Apply Point-Based Gain Envelopes for Preview"'*) jq -c '{ticket: (.[] | select(.title == "Apply Point-Based Gain Envelopes for Preview")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Implement Corrected Video Render Pipeline"'*) jq -c '{ticket: (.[] | select(.title == "Implement Corrected Video Render Pipeline")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Build Video Open Workflow"'*) jq -c '{ticket: (.[] | select(.title == "Build Video Open Workflow")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Render Track Timeline View"'*) jq -c '{ticket: (.[] | select(.title == "Render Track Timeline View")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Add Volume Control Point Editing"'*) jq -c '{ticket: (.[] | select(.title == "Add Volume Control Point Editing")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Wire Preview and Export Controls"'*) jq -c '{ticket: (.[] | select(.title == "Wire Preview and Export Controls")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *) return 1 ;;
    esac
  }
  export -f _llm_call

  run bash "$LUMBERHACK_DIR/ticket.sh" --run 001
  [ "$status" -eq 0 ]

  grep -q '# Discipline Brief' "$captured_prompt_file"
  grep -q 'Own the user-visible editing workflow' "$captured_prompt_file"
  grep -q '"slice":"Wire Preview and Export Controls"' "$captured_prompt_file"
  grep -q 'Slice mixes preview and export workflow ownership' "$captured_prompt_file"
  run grep -q '"slice":"Build Video Open Workflow"' "$captured_prompt_file"
  [ "$status" -eq 1 ]
}

@test "ticket updates meta.json" {
  run bash "$LUMBERHACK_DIR/ticket.sh" --run 001
  [ "$status" -eq 0 ]

  jq -e '.status == "ticket_complete"' .lumber-hack/runs/001/meta.json > /dev/null
  jq -e '.unapproved_ticket_count == 10' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "ticket preserves parseable contract-violating tickets for realign" {
  _llm_call() {
    local prompt="$2"

    case "$prompt" in
      *'"slice":"Bootstrap Windows Desktop Shell"'*)
        jq -nc '
          {
            ticket: {
              id: 1,
              title: "Bootstrap Windows Desktop Shell",
              description: "## Project Context\nLocal MVP.\n\n## Ticket Context\nCreate the shell.\n\n## Acceptance Criteria\n- A shell exists.",
              disciplines: ["Platform"],
              type: "Feature",
              size: "M",
              priority: "P1",
              dependencies: []
            },
            flags: []
          }'
        ;;
      *'"slice":"Create Edit Session Model"'*) jq -c '{ticket: (.[] | select(.title == "Create Edit Session Model")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Implement Media Import and Track Discovery"'*) jq -c '{ticket: (.[] | select(.title == "Implement Media Import and Track Discovery")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Build Timeline and Waveform Representation"'*) jq -c '{ticket: (.[] | select(.title == "Build Timeline and Waveform Representation")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Apply Point-Based Gain Envelopes for Preview"'*) jq -c '{ticket: (.[] | select(.title == "Apply Point-Based Gain Envelopes for Preview")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Implement Corrected Video Render Pipeline"'*) jq -c '{ticket: (.[] | select(.title == "Implement Corrected Video Render Pipeline")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Build Video Open Workflow"'*) jq -c '{ticket: (.[] | select(.title == "Build Video Open Workflow")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Render Track Timeline View"'*) jq -c '{ticket: (.[] | select(.title == "Render Track Timeline View")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Add Volume Control Point Editing"'*) jq -c '{ticket: (.[] | select(.title == "Add Volume Control Point Editing")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *'"slice":"Wire Preview and Export Controls"'*) jq -c '{ticket: (.[] | select(.title == "Wire Preview and Export Controls")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
      *) return 1 ;;
    esac
  }
  export -f _llm_call

  run bash "$LUMBERHACK_DIR/ticket.sh" --run 001
  [ "$status" -eq 0 ]

  [[ -f ".lumber-hack/runs/001/ticket-contract-failures.json" ]]
  jq -e 'length == 1' .lumber-hack/runs/001/ticket-contract-failures.json > /dev/null
  jq -e '.[0].slice == "Bootstrap Windows Desktop Shell" and .[0].salvaged_to_draft == true' .lumber-hack/runs/001/ticket-contract-failures.json > /dev/null
  jq -e '.[0].disciplines == ["Platform"]' .lumber-hack/runs/001/unapproved_tickets.json > /dev/null
  jq -e 'any(.[]; (.discipline == "Architecture" and .slice == "Bootstrap Windows Desktop Shell" and any(.flags[]?; .summary == "Ticket description quality repair needed")))' .lumber-hack/runs/001/ticket-flags.json > /dev/null
  jq -e '.ticket_contract_failure_count == 1' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "ticket preserves parseable weak descriptions as quality repair-needed drafts" {
  _llm_call() {
    local prompt="$2"

    if [[ "$prompt" == *'"slice":"Bootstrap Windows Desktop Shell"'* ]]; then
      jq -nc --argjson id 1 '
        {
          ticket: {
            id: $id,
            title: "Bootstrap Windows Desktop Shell",
            description: "## Project Context\nTrackShift local MVP.\n\n## Ticket Context\nSet up desktop shell.\n\n## Acceptance Criteria\n- The shell is runnable.\n\n## Local Verification\n- TBD",
            disciplines: ["Architecture"],
            type: "Task",
            size: "M",
            priority: "P1",
            dependencies: []
          },
          flags: []
        }'
    else
      case "$prompt" in
        *'"slice":"Create Edit Session Model"'*) jq -c '{ticket: (.[] | select(.title == "Create Edit Session Model")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *'"slice":"Implement Media Import and Track Discovery"'*) jq -c '{ticket: (.[] | select(.title == "Implement Media Import and Track Discovery")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *'"slice":"Build Timeline and Waveform Representation"'*) jq -c '{ticket: (.[] | select(.title == "Build Timeline and Waveform Representation")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *'"slice":"Apply Point-Based Gain Envelopes for Preview"'*) jq -c '{ticket: (.[] | select(.title == "Apply Point-Based Gain Envelopes for Preview")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *'"slice":"Implement Corrected Video Render Pipeline"'*) jq -c '{ticket: (.[] | select(.title == "Implement Corrected Video Render Pipeline")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *'"slice":"Build Video Open Workflow"'*) jq -c '{ticket: (.[] | select(.title == "Build Video Open Workflow")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *'"slice":"Render Track Timeline View"'*) jq -c '{ticket: (.[] | select(.title == "Render Track Timeline View")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *'"slice":"Add Volume Control Point Editing"'*) jq -c '{ticket: (.[] | select(.title == "Add Volume Control Point Editing")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *'"slice":"Wire Preview and Export Controls"'*) jq -c '{ticket: (.[] | select(.title == "Wire Preview and Export Controls")), flags: []}' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" ;;
        *) return 1 ;;
      esac
    fi
  }
  export -f _llm_call

  run bash "$LUMBERHACK_DIR/ticket.sh" --run 001
  [ "$status" -eq 0 ]

  [[ -f ".lumber-hack/runs/001/ticket-contract-failures.json" ]]
  jq -e 'length == 1' .lumber-hack/runs/001/ticket-contract-failures.json > /dev/null
  jq -e '.[0].slice == "Bootstrap Windows Desktop Shell"' .lumber-hack/runs/001/ticket-contract-failures.json > /dev/null
  jq -e 'any(.[]; any(.flags[]?; .summary == "Ticket description quality repair needed"))' .lumber-hack/runs/001/ticket-flags.json > /dev/null
  jq -e '.[0].description | contains("TBD")' .lumber-hack/runs/001/unapproved_tickets.json > /dev/null
}

@test "ticket allows a uniform size and priority queue when the model returns one intentionally" {
  _llm_call() {
    local prompt="$2"
    local id discipline slice

    id=$(printf '%s' "$prompt" | awk '/^# Starting Ticket ID$/{getline; getline; print; exit}')
    discipline=$(printf '%s' "$prompt" | grep -o '"discipline":"[^"]*"' | head -n 1 | cut -d'"' -f4)
    slice=$(printf '%s' "$prompt" | grep -o '"slice":"[^"]*"' | head -n 1 | cut -d'"' -f4)

    jq -nc \
      --argjson id "$id" \
      --arg discipline "$discipline" \
      --arg slice "$slice" '
      {
        ticket: {
          id: $id,
          title: ("Implement " + $slice),
          description: "## Project Context\nLocal MVP.\n\n## Ticket Context\nOwn the selected slice.\n\n## Acceptance Criteria\n- The slice is implemented.\n\n## Local Verification\n- Verify the slice locally.",
          disciplines: [$discipline],
          type: "Feature",
          size: "M",
          priority: "P1",
          dependencies: []
        },
        flags: []
      }'
  }
  export -f _llm_call

  run bash "$LUMBERHACK_DIR/ticket.sh" --run 001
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
