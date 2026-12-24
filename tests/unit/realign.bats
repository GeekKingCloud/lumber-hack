#!/usr/bin/env bats
# tests/unit/realign.bats — tests for realign patching

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  MOCK_BIN_DIR=$(create_mock_coding_agent)
  # Keep deterministic mock-agent tests off the Windows/MSYS watchdog path;
  # watchdog behavior is covered separately in pipeline.bats and coding_agent.bats.
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_REALIGN" "0"

  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/disciplines.json" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json" .lumber-hack/runs/001/
  seed_linked_slice_graph .lumber-hack/runs/001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-pre-realign.json" .lumber-hack/runs/001/unapproved_tickets.json
  cat > .lumber-hack/runs/001/ticket-flags.md <<'EOF'
# Ticket Flags

## Coverage Warnings

- Ticket found no internal concerns while generating tickets.
EOF
}

teardown() {
  teardown_project
}

json_output() {
  printf '%s\n' "$output" | sed -n '/^{/,$p'
}

@test "realign updates tickets.json with the coding agent and records history in meta.json" {
  run env REALIGN_PATCH=1 PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/realign.sh" --run 001 --json
  [ "$status" -eq 0 ]

  [[ $(json_output | jq -r '.status') == "realign_complete" ]]
  [[ $(json_output | jq -r '.change_mode') == "patched" ]]
  jq -e '.status == "realign_complete"' .lumber-hack/runs/001/meta.json > /dev/null
  jq -e '.ticket_count == 11' .lumber-hack/runs/001/meta.json > /dev/null
  jq -e '.realign.status == "completed"' .lumber-hack/runs/001/meta.json > /dev/null
  jq -e '.realign.change_mode == "patched"' .lumber-hack/runs/001/meta.json > /dev/null
  jq -e '.[] | select(.title == "Implement Corrected Video Render Pipeline")' .lumber-hack/runs/001/tickets.json > /dev/null
  jq -e 'type == "array" and length > 0 and all(.[]; (.amendment_id | test("^realign:[1-9][0-9]*$")) and (.reason | length > 0) and .justification_source == "realign-report.md")' \
    .lumber-hack/runs/001/realign-dependency-amendments.json > /dev/null
  [[ -s .lumber-hack/runs/001/realign-dependency-amendments.md ]]
  [[ -s .lumber-hack/runs/001/realign-report.md ]]
  run _tickets_queue_contract_issues "$(cat .lumber-hack/runs/001/tickets.json)"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "realign amendment audit keeps stable title identity and captures proof ownership" {
  draft="$TEST_PROJECT_DIR/draft-audit.json"
  final="$TEST_PROJECT_DIR/final-audit.json"
  report="$TEST_PROJECT_DIR/report.md"
  jq '[.[0]]' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" > "$draft"
  jq '[.[0] | .description |= sub("## Ticket Context\\n"; "## Ticket Context\\nClarified context.\\n\\n") | .description |= sub("Start the app locally"; "Start the app in a real Windows desktop session")]' \
    "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" > "$final"
  printf 'Ticket 1 proof was narrowed to the real Windows desktop session.\n' > "$report"

  run _realign_dependency_amendments_json "$draft" "$final" "$report"
  [ "$status" -eq 0 ]
  jq -e 'length == 1 and .[0].kind == "proof_ownership_amended" and .[0].justification_source == "realign-report.md" and (.[0].justification | contains("Ticket 1 proof was narrowed"))' <<< "$output" > /dev/null
}

@test "realign amendment audit rejects duplicate stable identities" {
  duplicate="$TEST_PROJECT_DIR/duplicate-audit.json"
  jq '[.[0], .[0] | .id = (if .id == 1 then 2 else .id end)]' \
    "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" > "$duplicate"
  run _realign_dependency_amendments_json "$duplicate" "$duplicate"
  [ "$status" -ne 0 ]
}

@test "realign amendment audit rejects blank justification for a change" {
  draft="$TEST_PROJECT_DIR/draft-blank-audit.json"
  final="$TEST_PROJECT_DIR/final-blank-audit.json"
  report="$TEST_PROJECT_DIR/blank-report.md"
  jq '[.[0]]' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" > "$draft"
  jq '[.[0] | .description |= sub("Start the app locally"; "Start the app in a real Windows desktop session")]' \
    "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" > "$final"
  printf '  \n\t\n' > "$report"

  run _realign_dependency_amendments_json "$draft" "$final" "$report"
  [ "$status" -ne 0 ]
}

@test "realign resolves flagged redundant proof while preserving unique checks and cheap regressions" {
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-proof-overlap.json" \
    .lumber-hack/runs/001/unapproved_tickets.json
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/ticket-flags-proof-overlap.json" \
    .lumber-hack/runs/001/ticket-flags.json
  approved_file="$TEST_PROJECT_DIR/tickets-proof-owned.json"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-proof-owned.json" "$approved_file"

  prompt="$(_build_realign_prompt "$TEST_PROJECT_DIR/.lumber-hack/runs/001")"
  [[ "$prompt" == *"Treat supplied \`overlap\` ticket flags as mandatory review inputs"* ]]
  [[ "$prompt" == *"Tickets 1, 2, and 4 repeat the same browser proof"* ]]
  [[ "$prompt" == *'"ticket_ids": [1, 2]'* ]]

  run env REALIGN_PATCH=1 REALIGN_PROOF_OVERLAP_REPORT=1 REALIGN_APPROVED_FILE="$approved_file" \
    PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" \
    bash "$LUMBERHACK_DIR/realign.sh" --run 001 --json
  [ "$status" -eq 0 ]

  [[ "$(jq 'length' .lumber-hack/runs/001/tickets.json)" == "3" ]]
  ! jq -e '.[] | select(.title == "Run the Full Browser Acceptance Matrix")' \
    .lumber-hack/runs/001/tickets.json > /dev/null
  [[ "$(jq '[.[] | .description | contains("Run `npm test`.")] | all' .lumber-hack/runs/001/tickets.json)" == "true" ]]
  jq -e '.[0].description | contains("browser layout checks at wide and narrow viewport sizes")' \
    .lumber-hack/runs/001/tickets.json > /dev/null
  jq -e '.[1].description | contains("browser interaction checks with pointer and keyboard input")' \
    .lumber-hack/runs/001/tickets.json > /dev/null
  jq -e '.[2].description | contains("Target Runtime: device")' \
    .lumber-hack/runs/001/tickets.json > /dev/null
  jq -e '.realign.summary | contains("tickets #1 and #2 remain the primary owners")' \
    .lumber-hack/runs/001/meta.json > /dev/null
}

@test "realign retains justified re-proof across behavior layers runtimes packaging and migration" {
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-proof-reproof.json" \
    .lumber-hack/runs/001/unapproved_tickets.json
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/ticket-flags-proof-reproof.json" \
    .lumber-hack/runs/001/ticket-flags.json
  approved_file="$TEST_PROJECT_DIR/tickets-proof-reproof-approved.json"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-proof-reproof.json" "$approved_file"

  run env REALIGN_JUSTIFIED_REPROOF_REPORT=1 REALIGN_APPROVED_FILE="$approved_file" \
    PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" \
    bash "$LUMBERHACK_DIR/realign.sh" --run 001 --json
  [ "$status" -eq 0 ]

  [[ "$(jq 'length' .lumber-hack/runs/001/tickets.json)" == "5" ]]
  [[ "$(json_output | jq -r '.change_mode')" == "approved_unchanged" ]]
  jq -e 'all(.[]; .description | contains("Run `npm test`."))' \
    .lumber-hack/runs/001/tickets.json > /dev/null
  jq -e '.[1].description | contains("changed rapid-knock behavior") and contains("browser integration")' \
    .lumber-hack/runs/001/tickets.json > /dev/null
  jq -e '.[2].description | contains("Target Runtime: device")' \
    .lumber-hack/runs/001/tickets.json > /dev/null
  jq -e '.[3].description | contains("provisional development evidence") and contains("packaged artifact")' \
    .lumber-hack/runs/001/tickets.json > /dev/null
  jq -e '.[4].description | contains("Migrate the packaged candidate") and contains("final host-page workflow")' \
    .lumber-hack/runs/001/tickets.json > /dev/null
  jq -e '
    .realign.summary
    | contains("different layer than ticket #1 unit checks")
      and contains("real-device touch covers a distinct runtime")
      and contains("promotes provisional development evidence to final package proof")
      and contains("migration into the host page creates a distinct final integration boundary")
      and contains("repeated npm test commands remain allowed")
  ' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "realign rejects a stale unsupported overlap flag without changing the queue" {
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-proof-owned.json" \
    .lumber-hack/runs/001/unapproved_tickets.json
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/ticket-flags-stale-overlap.json" \
    .lumber-hack/runs/001/ticket-flags.json
  approved_file="$TEST_PROJECT_DIR/tickets-stale-overlap-approved.json"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-proof-owned.json" "$approved_file"

  run env REALIGN_STALE_OVERLAP_REPORT=1 REALIGN_APPROVED_FILE="$approved_file" \
    PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" \
    bash "$LUMBERHACK_DIR/realign.sh" --run 001 --json
  [ "$status" -eq 0 ]

  [[ "$(jq 'length' .lumber-hack/runs/001/tickets.json)" == "3" ]]
  [[ "$(json_output | jq -r '.change_mode')" == "approved_unchanged" ]]
  ! jq -e '.[] | select(.id == 99)' .lumber-hack/runs/001/tickets.json > /dev/null
  jq -e '
    .realign.summary
    | contains("rejected as stale and unsupported")
      and contains("no current ticket or duplicated proof surface")
      and contains("queue remains unchanged")
  ' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "realign removes stale warning artifacts after a clean approval" {
  printf '[{"kind":"stale","summary":"old warning","details":"superseded"}]\n' > .lumber-hack/runs/001/realign-flags.json
  printf '# Realign Flags\n\n- stale warning\n' > .lumber-hack/runs/001/realign-flags.md

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/realign.sh" --run 001 --json
  [ "$status" -eq 0 ]

  [[ "$(json_output | jq -r '.realign_flags_json')" == "null" ]]
  [[ "$(json_output | jq -r '.realign_flags')" == "null" ]]
  [[ ! -e .lumber-hack/runs/001/realign-flags.json ]]
  [[ ! -e .lumber-hack/runs/001/realign-flags.md ]]
}

@test "realign records large coding-agent reports without hitting argv limits" {
  run env REALIGN_REPORT_BYTES=3000000 PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/realign.sh" --run 001 --json
  [ "$status" -eq 0 ]

  jq -e '.status == "realign_complete"' .lumber-hack/runs/001/meta.json > /dev/null
  run jq -r '.realign.summary | length' .lumber-hack/runs/001/meta.json
  [ "$status" -eq 0 ]
  [[ "$output" -ge 3000000 ]]
}

@test "realign passes PIPELINE_TIMEOUT_REALIGN to the coding agent" {
  timeout_duration_log="$TEST_PROJECT_DIR/realign-timeout-duration.log"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_REALIGN" "2"

  run env \
    PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" \
    TIMEOUT_DURATION_LOG="$timeout_duration_log" \
    bash "$LUMBERHACK_DIR/realign.sh" --run 001 --json
  [ "$status" -eq 0 ]
  [[ "$(cat "$timeout_duration_log")" == "2s" ]]
}

@test "realign launches the coding agent from the run directory" {
  cwd_log="$TEST_PROJECT_DIR/realign-cwd.log"

  run env \
    PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" \
    REALIGN_CWD_LOG="$cwd_log" \
    bash "$LUMBERHACK_DIR/realign.sh" --run 001 --json
  [ "$status" -eq 0 ]
  [[ "$(cat "$cwd_log")" == "$TEST_PROJECT_DIR/.lumber-hack/runs/001" ]]
}

@test "realign auto-applies deterministic size-only timing-risk repairs" {
  cat > .lumber-hack/runs/001/unapproved_tickets.json <<'EOF'
[
  {
    "id": 1,
    "title": "Design and Implement Export Controls/Status UI",
    "description": "## Project Context\nTrackShift local MVP.\n\n## Ticket Context\nCreate the export controls UI, wire it to the runtime export controller, and show retry, cancel, progress, and success or failure status while FFmpeg runs through QProcess.\n\n## Acceptance Criteria\n- Users can start and cancel export from the UI.\n- The UI shows progress and retry state while the export process runs.\n- Add tests that cover export success, retry, and cancel behavior.\n\n## Local Verification\n- Run export tests locally and verify FFmpeg progress updates appear.",
    "disciplines": ["Frontend"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": []
  }
]
EOF

  approved_file="$TEST_PROJECT_DIR/timing-size-approved.json"
  cp .lumber-hack/runs/001/unapproved_tickets.json "$approved_file"

  run env REALIGN_APPROVED_FILE="$approved_file" PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/realign.sh" --run 001 --json
  [ "$status" -eq 0 ]

  [[ "$(jq -r '.[0].title' .lumber-hack/runs/001/tickets.json)" == "Design and Implement Export Controls/Status UI" ]]
  [[ "$(jq -r '.[0].size' .lumber-hack/runs/001/tickets.json)" == "L" ]]
  [[ "$(jq -r '.[0].size' .lumber-hack/runs/001/tickets.json)" != "XL" ]]
  [[ "$(json_output | jq -r '.change_mode')" == "patched" ]]
}

@test "realign retries unauthorized proof-section edits outside a size-only budget" {
  cat > .lumber-hack/runs/001/unapproved_tickets.json <<'EOF'
[
  {
    "id": 1,
    "title": "Design and Implement Export Controls/Status UI",
    "description": "## Project Context\nTrackShift local MVP.\n\n## Ticket Context\nCreate the export controls UI, wire it to the runtime export controller, and show retry, cancel, progress, and success or failure status while FFmpeg runs through QProcess.\n\n## Acceptance Criteria\n- Users can start and cancel export from the UI.\n- The UI shows progress and retry state while the export process runs.\n- Add tests that cover export success, retry, and cancel behavior.\n\n## Local Verification\n- Run export tests locally and verify FFmpeg progress updates appear.",
    "disciplines": ["Frontend"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": []
  }
]
EOF
  approved_file="$TEST_PROJECT_DIR/timing-size-approved.json"
  cp .lumber-hack/runs/001/unapproved_tickets.json "$approved_file"

  run env REALIGN_UNAUTHORIZED_MUTATION=1 REALIGN_APPROVED_FILE="$approved_file" \
    PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" \
    bash "$LUMBERHACK_DIR/realign.sh" --run 001 --json
  [ "$status" -eq 0 ]

  [[ "$(cat .lumber-hack/runs/001/.realign_unauthorized_attempt)" == "2" ]]
  jq -e '.[0].description | contains("Run export tests locally") and (contains("unrelated responsive-layout tests") | not)' \
    .lumber-hack/runs/001/tickets.json > /dev/null
  [[ "$(jq -r '.[0].size' .lumber-hack/runs/001/tickets.json)" == "L" ]]
}

@test "realign retries malformed candidate ticket shapes before edit-budget validation" {
  cat > .lumber-hack/runs/001/unapproved_tickets.json <<'EOF'
[
  {
    "id": 1,
    "title": "Design and Implement Export Controls/Status UI",
    "description": "## Project Context\nTrackShift local MVP.\n\n## Ticket Context\nCreate the export controls UI, wire it to the runtime export controller, and show retry, cancel, progress, and success or failure status while FFmpeg runs through QProcess.\n\n## Acceptance Criteria\n- Users can start and cancel export from the UI.\n- The UI shows progress and retry state while the export process runs.\n- Add tests that cover export success, retry, and cancel behavior.\n\n## Local Verification\n- Run export tests locally and verify FFmpeg progress updates appear.",
    "disciplines": ["Frontend"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": []
  }
]
EOF
  approved_file="$TEST_PROJECT_DIR/timing-size-approved.json"
  cp .lumber-hack/runs/001/unapproved_tickets.json "$approved_file"

  run env REALIGN_MALFORMED_CANDIDATE=1 REALIGN_APPROVED_FILE="$approved_file" \
    PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" \
    bash "$LUMBERHACK_DIR/realign.sh" --run 001 --json
  [ "$status" -eq 0 ]

  [[ "$(cat .lumber-hack/runs/001/.realign_malformed_attempt)" == "2" ]]
  jq -e 'type == "array" and length == 1' .lumber-hack/runs/001/tickets.json > /dev/null
  [[ "$(jq -r '.[0].size' .lumber-hack/runs/001/tickets.json)" == "L" ]]
}

@test "realign improves weak but parseable descriptions without changing ids or dependencies" {
  cat > .lumber-hack/runs/001/unapproved_tickets.json <<'EOF'
[
  {
    "id": 1,
    "title": "Bootstrap Windows Desktop Shell",
    "description": "## Project Context\nTrackShift needs a runnable shell.\n\n## Ticket Context\nCreate shell.\n\n## Acceptance Criteria\n- Launches.\n\n## Local Verification\n- TBD",
    "disciplines": ["Architecture"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": []
  },
  {
    "id": 2,
    "title": "Create Playback Controls",
    "description": "## Project Context\nTrackShift needs playback controls.\n\n## Ticket Context\nCreate playback controls.\n\n## Acceptance Criteria\n- Controls are visible.\n- Controls are usable.\n\n## Local Verification\n- Verify controls render.",
    "disciplines": ["Frontend"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": [1]
  }
]
EOF
  cat > .lumber-hack/runs/001/unapproved_tickets.json <<'EOF'
[
  {
    "id": 1,
    "title": "Bootstrap Application Shell",
    "description": "## Project Context\nTrackShift needs a runnable shell.\n\n## Ticket Context\nCreate shell.\n\n## Acceptance Criteria\n- Shell exists.\n- Shell is launchable.\n\n## Local Verification\n- Launch the shell locally.",
    "disciplines": ["Architecture"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": []
  },
  {
    "id": 2,
    "title": "Create Dashboard Controls",
    "description": "## Project Context\nTrackShift needs session dashboard controls.\n\n## Ticket Context\nCreate dashboard controls for monitoring and adjusting session settings.\n\n## Acceptance Criteria\n- Dashboard controls are visible.\n- Controls route to existing runtime paths.\n\n## Local Verification\n- Run the dashboard controls locally.",
    "disciplines": ["Frontend"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": [1]
  }
]
EOF

  run env REALIGN_WEAK_PATCH=1 PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/realign.sh" --run 001 --json
  [ "$status" -eq 0 ]

  run jq -r '.[0].id' .lumber-hack/runs/001/tickets.json
  [ "$status" -eq 0 ]
  [[ "$output" == "1" ]]
  run jq -r '.[1].dependencies[0]' .lumber-hack/runs/001/tickets.json
  [ "$status" -eq 0 ]
  [[ "$output" == "1" ]]
  run jq -e '.[] | select(.id==1).description | contains("Local Verification")' .lumber-hack/runs/001/tickets.json
  [ "$status" -eq 0 ]
}

@test "realign records a failed approval if the coding agent omits the queue" {
  run env REALIGN_DELETE_TICKETS=1 PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/realign.sh" --run 001 --json
  [ "$status" -eq 1 ]
  [[ "$output" == *"Realign requires one JSON object with a nonempty tickets array and a nonblank report string."* ]]

  [[ ! -f ".lumber-hack/runs/001/tickets.json" ]]
  jq -e '.realign.status == "failed"' .lumber-hack/runs/001/meta.json > /dev/null
  jq -e '.realign.error == "Realign requires one JSON object with a nonempty tickets array and a nonblank report string."' .lumber-hack/runs/001/meta.json > /dev/null
  jq -e '.status == "realign_failed"' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "realign restores the original queue and records failure when the coding agent exits nonzero" {
  # If the fixture pipes a large prompt to an early-exiting reader, SIGPIPE
  # masks the adapter failure this test must surface.
  printf '%200000s\n' x >> .lumber-hack/runs/001/ticket-flags.md
  run env REALIGN_AGENT_FAIL=1 PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/realign.sh" --run 001 --json
  [ "$status" -eq 1 ]
  [[ "$output" == *"Realign failed: Error: Coding agent adapter 'test_coding_agent' failed with exit code 23: test coding-agent realign failed"* ]]

  [[ ! -f ".lumber-hack/runs/001/tickets.json" ]]
  jq -e '.realign.status == "failed"' .lumber-hack/runs/001/meta.json > /dev/null
  jq -e '.realign.error == "Error: Coding agent adapter '\''test_coding_agent'\'' failed with exit code 23: test coding-agent realign failed"' .lumber-hack/runs/001/meta.json > /dev/null
  jq -e '.status == "realign_failed"' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "realign normalizes final tickets into dependency-safe order and renumbers ids" {
  cat > .lumber-hack/runs/001/unapproved_tickets.json <<'EOF'
[
  {
    "id": 1,
    "title": "Bootstrap Runnable App Shell",
    "description": "## Project Context\nTrackShift needs a runnable shell.\n\n## Ticket Context\nCreate the desktop shell.\n\n## Acceptance Criteria\n- A runnable shell exists.\n- The shell loads the initial renderer entrypoint locally.\n\n## Local Verification\n- Launch the shell locally.",
    "disciplines": ["Architecture"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": []
  },
  {
    "id": 2,
    "title": "Create Playback Controls",
    "description": "## Project Context\nTrackShift needs local playback controls.\n\n## Ticket Context\nAdd playback controls for the edited session.\n\n## Acceptance Criteria\n- Playback controls are available.\n- Controls can start and stop preview playback locally.\n\n## Local Verification\n- Use the controls locally.",
    "disciplines": ["Frontend"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": [3]
  },
  {
    "id": 3,
    "title": "Implement Preview Playback Pipeline",
    "description": "## Project Context\nTrackShift needs a preview path.\n\n## Ticket Context\nImplement the preview playback pipeline.\n\n## Acceptance Criteria\n- Preview playback works locally.\n- The preview pipeline can be triggered by the shell and controls.\n\n## Local Verification\n- Open the preview and confirm playback works.",
    "disciplines": ["Core"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": [1]
  }
]
EOF

  run env REALIGN_DEPENDENCY_ORDER_PATCH=1 PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/realign.sh" --run 001 --json
  [ "$status" -eq 0 ]

  [[ "$(jq -r '.[0].title' .lumber-hack/runs/001/tickets.json)" == "Bootstrap Runnable App Shell" ]]
  [[ "$(jq -r '.[1].title' .lumber-hack/runs/001/tickets.json)" == "Implement Preview Playback Pipeline" ]]
  [[ "$(jq -r '.[2].title' .lumber-hack/runs/001/tickets.json)" == "Create Playback Controls" ]]
  [[ "$(jq -c '[.[].id]' .lumber-hack/runs/001/tickets.json)" == "[1,2,3]" ]]
  [[ "$(jq -c '.[1].dependencies' .lumber-hack/runs/001/tickets.json)" == "[1]" ]]
  [[ "$(jq -c '.[2].dependencies' .lumber-hack/runs/001/tickets.json)" == "[2]" ]]
}

@test "realign retries automatically after a dependency-safe order failure" {
  cat > .lumber-hack/runs/001/unapproved_tickets.json <<'EOF'
[
  {
    "id": 1,
    "title": "Bootstrap Runnable App Shell",
    "description": "## Project Context\nTrackShift proof of concept.\n\n## Ticket Context\nCreate first ticket.\n\n## Acceptance Criteria\n- First ticket is valid.\n- It can be validated locally.\n\n## Local Verification\n- Run first ticket checks.",
    "disciplines": ["Architecture"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": [2]
  },
  {
    "id": 2,
    "title": "Second Ticket",
    "description": "## Project Context\nTrackShift proof of concept.\n\n## Ticket Context\nCreate second ticket.\n\n## Acceptance Criteria\n- Second ticket is valid.\n- It can be validated locally.\n\n## Local Verification\n- Run second ticket checks.",
    "disciplines": ["Backend"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": [1]
  }
]
EOF

  run env REALIGN_RETRY_PATCH=1 PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/realign.sh" --run 001 --json
  [ "$status" -eq 0 ]

  [[ "$(jq -r '.status' .lumber-hack/runs/001/meta.json)" == "realign_complete" ]]
  [[ "$(jq -r '.[0].id' .lumber-hack/runs/001/tickets.json)" == "1" ]]
  [[ "$(jq -r '.[1].id' .lumber-hack/runs/001/tickets.json)" == "2" ]]
  [[ "$(jq -c '.[1].dependencies' .lumber-hack/runs/001/tickets.json)" == "[1]" ]]
  [[ "$(cat .lumber-hack/runs/001/.realign_retry_attempt)" == "2" ]]
  run jq -r '.realign.error // empty' .lumber-hack/runs/001/meta.json
  [[ "$output" == "" ]]
}

@test "realign accepts a fenced JSON reply with a preface" {
  run env REALIGN_PATCH=1 REALIGN_FENCED_REPLY=1 PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/realign.sh" --run 001 --json
  [ "$status" -eq 0 ]
  [[ $(json_output | jq -r '.status') == "realign_complete" ]]
  jq -e '.realign.status == "completed"' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "realign requests read-only JSON and leaves a prior approval intact on malformed responses" {
  local dir=.lumber-hack/runs/001
  cp "$dir/unapproved_tickets.json" "$dir/tickets.json"
  cat > "$LUMBERHACK_DIR/adapters/coding_agents/test_coding_agent/adapter.sh" <<'EOF'
#!/usr/bin/env bash
[[ "$1" != --check ]] || exit 0
printf '%s\n' "$1" >> "$2/modes"
printf '%s\n' '{"tickets":[],"report":"bad"}' '{"tickets":[],"report":"second"}' > "$4"
EOF
  run bash "$LUMBERHACK_DIR/realign.sh" --run 001 --json
  [ "$status" -ne 0 ]
  [ "$(cat "$dir/modes")" = $'inspect\ninspect' ]
  cmp "$dir/tickets.json" "$dir/unapproved_tickets.json"
  jq -e '.status == "realign_failed"' "$dir/meta.json"
}
