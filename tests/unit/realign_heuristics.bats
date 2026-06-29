#!/usr/bin/env bats
# tests/unit/realign_heuristics.bats — tests for realign behavior

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  MOCK_BIN_DIR=$(create_mock_coding_agent)
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_REALIGN" "90"

  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/disciplines.json" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets.json" .lumber-hack/runs/001/unapproved_tickets.json
  cat > .lumber-hack/runs/001/ticket-flags.md <<'EOF'
# Ticket Flags

## Coverage Warnings

- Ticket raised 2 internal concern(s) while generating tickets.

## Weak Tickets

- [Architecture] Keep the desktop bootstrap ticket executable: Ticket #1 should stay focused on a runnable shell and not drift into a design memo.
EOF
}

teardown() {
  teardown_project
}

@test "realign command routes and approves the draft queue" {
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/realign.sh" --quiet --run 001 --json
  [ "$status" -eq 0 ]

  realign_json="$output"
  [[ $(echo "$realign_json" | jq -r '.status') == "realign_complete" ]]
  [[ $(echo "$realign_json" | jq -r '.change_mode') == "patched" ]]
  [[ -f ".lumber-hack/runs/001/tickets.json" ]]
  jq -e '.status == "realign_complete"' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "realign can still produce a patched approval" {
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-pre-realign.json" .lumber-hack/runs/001/unapproved_tickets.json
  run env REALIGN_PATCH=1 PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/realign.sh" --quiet --run 001 --json
  [ "$status" -eq 0 ]

  realign_json="$output"
  [[ $(echo "$realign_json" | jq -r '.status') == "realign_complete" ]]
  [[ $(echo "$realign_json" | jq -r '.change_mode') == "patched" ]]
  jq -e '.realign.change_mode == "patched"' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "realign overrides a ready agent verdict when a greenfield queue is missing executable groundwork" {
  cat > .lumber-hack/runs/001/tickets.json <<'EOF'
[
  {
    "id": 1,
    "title": "Define Core Editing Model",
    "description": "## Project Context\nTrackShift is still a greenfield Windows-local MVP.\n\n## Ticket Context\nDefine the editing model for tracks, control points, and gain envelopes.\n\n## Acceptance Criteria\n- The model covers imported tracks and control points.\n- The model can support later UI work.\n\n## Local Verification\n- Validate the model with sample data.",
    "disciplines": ["Architecture"],
    "type": "Task",
    "size": "M",
    "priority": "P0",
    "dependencies": []
  },
  {
    "id": 2,
    "title": "Integrate FFmpeg for Media Processing",
    "description": "## Project Context\nTrackShift needs local media processing for import and export.\n\n## Ticket Context\nOwn FFmpeg-based probing of local video files, extraction of track metadata, and corrected export output.\n\n## Acceptance Criteria\n- Local video files can be probed for track metadata.\n- The app can export a corrected output file.\n\n## Local Verification\n- Probe and export a sample file locally.",
    "disciplines": ["Core"],
    "type": "Feature",
    "size": "L",
    "priority": "P0",
    "dependencies": [1]
  },
  {
    "id": 3,
    "title": "Create File-Open/Import UI",
    "description": "## Project Context\nUsers need a visible way to open a local video file.\n\n## Ticket Context\nAdd the UI for picking a local video file and showing basic loading state.\n\n## Acceptance Criteria\n- The UI lets a user choose a local video file.\n- The app shows a loading or error state while importing.\n\n## Local Verification\n- Pick a sample video locally and confirm the UI changes state.",
    "disciplines": ["Frontend"],
    "type": "Feature",
    "size": "M",
    "priority": "P0",
    "dependencies": []
  },
  {
    "id": 4,
    "title": "Render Track Timeline View",
    "description": "## Project Context\nUsers need to see tracks over time before they can edit them.\n\n## Ticket Context\nRender the track list and a simple timeline view.\n\n## Acceptance Criteria\n- The UI renders tracks in a timeline-oriented layout.\n- Timing information is visible enough to guide edits.\n\n## Local Verification\n- Load a sample file and confirm the timeline renders.",
    "disciplines": ["Frontend"],
    "type": "Feature",
    "size": "L",
    "priority": "P1",
    "dependencies": [3]
  },
  {
    "id": 5,
    "title": "Design Playback Controls UI",
    "description": "## Project Context\nUsers need playback controls to review their edits.\n\n## Ticket Context\nAdd preview playback controls to the editing screen.\n\n## Acceptance Criteria\n- The UI provides preview playback controls.\n- Playback state is visible in the editing screen.\n\n## Local Verification\n- Interact with the preview controls locally.",
    "disciplines": ["Frontend"],
    "type": "Feature",
    "size": "M",
    "priority": "P0",
    "dependencies": [4]
  },
  {
    "id": 6,
    "title": "Create Export Controls and Status UI",
    "description": "## Project Context\nUsers need an export action after editing.\n\n## Ticket Context\nAdd export controls and success or failure messaging.\n\n## Acceptance Criteria\n- The UI provides an export action.\n- Export success or failure is visible in the app.\n\n## Local Verification\n- Trigger export locally and confirm status messaging appears.",
    "disciplines": ["Frontend"],
    "type": "Feature",
    "size": "M",
    "priority": "P0",
    "dependencies": [4]
  }
]
EOF

  run bash -lc '
    cd "'"$TEST_PROJECT_DIR"'"
    source "'"$LUMBERHACK_DIR"'/funcs/helpers.sh"
    tickets_json=$(cat "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001/tickets.json")
    printf "%s" "$(_realign_heuristic_recommendations "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001" "$tickets_json")"
  '
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq '.missing_tickets_to_add | length') -ge 1 ]]
  [[ $(echo "$output" | jq -r '.missing_tickets_to_add[].title') == *"Bootstrap Runnable App Shell"* ]]
  [[ $(echo "$output" | jq -r '.why[]') == *"executable foundation ticket"* ]]
}

@test "realign uses scan metadata missing foundations before prose fallback" {
  cat > .lumber-hack/runs/001/project_context.md <<'EOF'
# Project Context

Classification: greenfield

The prose intentionally avoids the old missing-runtime phrases.
EOF
  cat > .lumber-hack/runs/001/scan_metadata.json <<'EOF'
{
  "classification": "greenfield",
  "missing_foundations": [
    "Runtime foundation is absent for the executable app."
  ]
}
EOF
  cat > .lumber-hack/runs/001/tickets.json <<'EOF'
[
  {
    "id": 1,
    "title": "Define Core Model",
    "description": "## Ticket Context\nDefine the model before implementation.",
    "disciplines": ["Architecture"],
    "type": "Task",
    "size": "M",
    "priority": "P0",
    "dependencies": []
  }
]
EOF

  run bash -lc '
    cd "'"$TEST_PROJECT_DIR"'"
    source "'"$LUMBERHACK_DIR"'/funcs/helpers.sh"
    tickets_json=$(cat "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001/tickets.json")
    printf "%s" "$(_realign_heuristic_recommendations "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001" "$tickets_json")"
  '
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.missing_tickets_to_add[].title') == *"Bootstrap Runnable App Shell"* ]]
}

@test "realign adds a generic backing workflow ticket for orphaned user-facing runtime work" {
  cat > .lumber-hack/runs/001/project_context.md <<'EOF'
# Project Context

Classification: mature existing system
EOF
  cat > .lumber-hack/runs/001/scan_metadata.json <<'EOF'
{
  "classification": "mature existing system",
  "missing_foundations": []
}
EOF
  cat > .lumber-hack/runs/001/tickets.json <<'EOF'
[
  {
    "id": 1,
    "title": "Build Approval Dashboard Controls",
    "description": "## Ticket Context\nCreate the user-facing dashboard controls that trigger the approval workflow and update runtime state.\n\n## Acceptance Criteria\n- The dashboard exposes the approval controls.\n- The controls connect to the workflow state path.",
    "disciplines": ["Frontend"],
    "type": "Feature",
    "size": "M",
    "priority": "P0",
    "dependencies": []
  }
]
EOF

  run bash -lc '
    cd "'"$TEST_PROJECT_DIR"'"
    source "'"$LUMBERHACK_DIR"'/funcs/helpers.sh"
    tickets_json=$(cat "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001/tickets.json")
    printf "%s" "$(_realign_heuristic_recommendations "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001" "$tickets_json")"
  '
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq -r '.missing_tickets_to_add[].title') == *"Add Backing Workflow Implementation"* ]]
  [[ $(echo "$output" | jq -r '.why[]') == *"non-UI backing implementation"* ]]
}

@test "_realign_heuristic_recommendations adds timing-risk size bumps and split guidance" {
  cat > .lumber-hack/runs/001/tickets.json <<'EOF'
[
  {
    "id": 1,
    "title": "Design and Implement Export Controls/Status UI",
    "description": "## Project Context\nTrackShift local MVP.\n\n## Ticket Context\nCreate the export controls UI, wire it to the runtime export controller, and show retry, cancel, progress, and success or failure status while FFmpeg runs through QProcess.\n\n## Acceptance Criteria\n- Users can start and cancel export from the UI.\n- The UI shows progress and retry state while the export process runs.\n- Add tests that cover export success, retry, and cancel behavior.\n\n## Local Verification\n- Run export tests locally and verify FFmpeg progress updates appear.",
    "disciplines": ["Frontend"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": [4]
  },
  {
    "id": 2,
    "title": "Wire Preview and Export Controls",
    "description": "## Project Context\nTrackShift local MVP.\n\n## Ticket Context\nOwn the shared screen that combines preview playback controls and export controls in one workflow.\n\n## Acceptance Criteria\n- Preview playback controls are available.\n- Export controls are available from the same screen.\n\n## Local Verification\n- Open the shared screen locally and verify both workflows appear.",
    "disciplines": ["Frontend"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": [1]
  }
]
EOF

  run bash -lc '
    cd "'"$TEST_PROJECT_DIR"'"
    source "'"$LUMBERHACK_DIR"'/funcs/helpers.sh"
    tickets_json=$(cat "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001/tickets.json")
    printf "%s" "$(_realign_heuristic_recommendations "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001" "$tickets_json")"
  '
  [ "$status" -eq 0 ]

  [[ "$(echo "$output" | jq -r '.tickets_to_tweak[] | select(.id == 1).new_size')" == "XL" ]]
  [[ "$(echo "$output" | jq -r '.tickets_to_tweak[] | select(.id == 1).reason')" == *"Increase size from M to XL"* ]]
  [[ "$(echo "$output" | jq -r '.tickets_to_tweak[] | select(.id == 2).reason')" == *"Split this ticket instead of upsizing it"* ]]
}

@test "_realign_heuristic_recommendations adds phased execution policy guidance for proof-sensitive behavior" {
  cat > .lumber-hack/runs/001/tickets.json <<'EOF'
[
  {
    "id": 1,
    "title": "Build Tray Shell",
    "description": "## Project Context\nLockingGlass is a Windows desktop utility.\n\n## Ticket Context\nCreate the tray shell and background session wiring for the app.\n\n## Acceptance Criteria\n- The tray icon launches from the background session.\n- The menu exposes lock-state actions.\n\n## Local Verification\n- Launch the background shell locally and confirm the tray path starts.",
    "disciplines": ["Architecture"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": []
  },
  {
    "id": 2,
    "title": "Implement Monitor Locking Logic",
    "description": "## Project Context\nLockingGlass must keep a locked monitor pinned during Windows virtual desktop switching.\n\n## Ticket Context\nImplement the COM-backed monitor-lock behavior and react to virtual desktop switches for locked displays.\n\n## Acceptance Criteria\n- Locked monitors stay pinned during Windows virtual desktop switches.\n- The implementation reacts to display and desktop switch events.\n\n## Local Verification\n- Run a local smoke path that exercises the monitor-lock workflow.",
    "disciplines": ["Core"],
    "type": "Feature",
    "size": "L",
    "priority": "P0",
    "dependencies": [1]
  }
]
EOF

  run bash -lc '
    cd "'"$TEST_PROJECT_DIR"'"
    source "'"$LUMBERHACK_DIR"'/funcs/helpers.sh"
    tickets_json=$(cat "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001/tickets.json")
    printf "%s" "$(_realign_heuristic_recommendations "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001" "$tickets_json")"
  '
  [ "$status" -eq 0 ]

  [[ "$(echo "$output" | jq -r '.tickets_to_tweak[] | select(.id == 2).reason')" == *"Verification Contract"* ]]
  [[ "$(echo "$output" | jq -r '.tickets_to_tweak[] | select(.id == 2).reason')" == *"Execution Policy"* ]]
}

@test "_realign_heuristic_recommendations requires packaging work to depend on proof-sensitive upstream tickets" {
  cat > .lumber-hack/runs/001/tickets.json <<'EOF'
[
  {
    "id": 1,
    "title": "Implement Monitor Locking Logic",
    "description": "## Project Context\nLockingGlass must keep a locked monitor pinned during Windows virtual desktop switching.\n\n## Ticket Context\nImplement the live monitor-lock behavior and react to virtual desktop switches for locked displays.\n\n## Acceptance Criteria\n- Locked monitors stay pinned during Windows virtual desktop switches.\n- The implementation reacts to display and desktop switch events.\n\n## Local Verification\n- Run a local smoke path that exercises the monitor-lock workflow.\n\n## Verification Contract\n- Completion Mode: target_runtime_required\n- Target Runtime: windows\n- Required Proof:\n  - Prove locked monitor behavior stays pinned during real Windows virtual desktop switches.\n- Disallowed Substitutions:\n  - scripted replay\n\n## Execution Policy\n- Ticket Model: single_ticket_phased\n- Continue Policy: allow_non_proof_dependents\n- Proof Auto-Repair Attempts: 1",
    "disciplines": ["Core"],
    "type": "Feature",
    "size": "L",
    "priority": "P0",
    "dependencies": []
  },
  {
    "id": 2,
    "title": "Package Installable Windows Bundle",
    "description": "## Project Context\nLockingGlass should be installable once the Windows behavior is proven.\n\n## Ticket Context\nPackage the tray app into an installable Windows bundle.\n\n## Acceptance Criteria\n- The bundle installs the tray app and its support files.\n- Install and uninstall paths are documented or scripted.\n\n## Local Verification\n- Build the package locally and inspect the staged install bundle.\n\n## Verification Contract\n- Completion Mode: target_runtime_required\n- Target Runtime: windows\n- Required Proof:\n  - Prove the packaged install flow on the target Windows runtime.\n- Disallowed Substitutions:\n  - scripted replay",
    "disciplines": ["Architecture"],
    "type": "Task",
    "size": "M",
    "priority": "P1",
    "dependencies": []
  }
]
EOF

  run bash -lc '
    cd "'"$TEST_PROJECT_DIR"'"
    source "'"$LUMBERHACK_DIR"'/funcs/helpers.sh"
    tickets_json=$(cat "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001/tickets.json")
    printf "%s" "$(_realign_heuristic_recommendations "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001" "$tickets_json")"
  '
  [ "$status" -eq 0 ]

  [[ "$(echo "$output" | jq -r '.tickets_to_tweak[] | select(.id == 2).reason')" == *"upstream proof-sensitive ticket"* ]]
}

@test "_realign_heuristic_recommendations adds implementation_complete dependency gates for safe downstream work" {
  cat > .lumber-hack/runs/001/tickets.json <<'EOF'
[
  {
    "id": 1,
    "title": "Implement Monitor Locking Logic",
    "description": "## Project Context\nLockingGlass must keep a locked monitor pinned during Windows virtual desktop switching.\n\n## Ticket Context\nImplement the live monitor-lock behavior and react to virtual desktop switches for locked displays.\n\n## Acceptance Criteria\n- Locked monitors stay pinned during Windows virtual desktop switches.\n- The implementation reacts to display and desktop switch events.\n\n## Local Verification\n- Run a local smoke path that exercises the monitor-lock workflow.\n\n## Verification Contract\n- Completion Mode: target_runtime_required\n- Target Runtime: windows\n- Required Proof:\n  - Prove locked monitor behavior stays pinned during real Windows virtual desktop switches.\n- Disallowed Substitutions:\n  - scripted replay\n\n## Execution Policy\n- Ticket Model: single_ticket_phased\n- Continue Policy: allow_non_proof_dependents\n- Proof Auto-Repair Attempts: 1",
    "disciplines": ["Core"],
    "type": "Feature",
    "size": "L",
    "priority": "P0",
    "dependencies": []
  },
  {
    "id": 2,
    "title": "Wire Tray App To Live Controller",
    "description": "## Project Context\nLockingGlass should wire the tray flow to the live monitor-lock controller.\n\n## Ticket Context\nConnect the background tray app to the real controller once the monitor-lock implementation exists.\n\n## Acceptance Criteria\n- The tray app talks to the live controller path.\n- The tray flow no longer depends on the prototype seam.\n\n## Local Verification\n- Run the background app locally and verify it reaches the live controller path.",
    "disciplines": ["Architecture"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": [1]
  }
]
EOF

  run bash -lc '
    cd "'"$TEST_PROJECT_DIR"'"
    source "'"$LUMBERHACK_DIR"'/funcs/helpers.sh"
    tickets_json=$(cat "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001/tickets.json")
    printf "%s" "$(_realign_heuristic_recommendations "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001" "$tickets_json")"
  '
  [ "$status" -eq 0 ]

  [[ "$(echo "$output" | jq -r '.tickets_to_tweak[] | select(.id == 2).reason')" == *"implementation_complete"* ]]
}

@test "_realign_heuristic_recommendations does not upsize import UI tickets without explicit runtime wiring" {
  cat > .lumber-hack/runs/001/tickets.json <<'EOF'
[
  {
    "id": 1,
    "title": "Build Video Open Workflow",
    "description": "## Project Context\nTrackShift local MVP.\n\n## Ticket Context\nOwn the user-facing import flow, including an obvious open action and a drag-and-drop path where practical. The workflow should hand the selected file to the local media import logic and surface basic loading or error states.\n\n## Acceptance Criteria\n- The UI provides a clear way to open a local video file.\n- The selected file is handed off to the import pipeline and updates the app state.\n- The UI shows a basic loading or error state for failed imports.\n\n## Local Verification\n- Open the app locally and verify the import flow works.",
    "disciplines": ["Frontend"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": []
  }
]
EOF

  run bash -lc '
    cd "'"$TEST_PROJECT_DIR"'"
    source "'"$LUMBERHACK_DIR"'/funcs/helpers.sh"
    tickets_json=$(cat "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001/tickets.json")
    printf "%s" "$(_realign_heuristic_recommendations "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001" "$tickets_json")"
  '
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq '.tickets_to_tweak | length') -eq 0 ]]
}

@test "_realign_heuristic_recommendations does not require proof gates for ordinary local CLI verification" {
  cat > .lumber-hack/runs/001/tickets.json <<'EOF'
[
  {
    "id": 1,
    "title": "Bootstrap Python CLI Package Scaffold",
    "description": "## Project Context\nNoteMeld is a greenfield local CLI MVP.\n\n## Ticket Context\nCreate the minimal Python project foundation and console entrypoint shell.\n\n## Acceptance Criteria\n- The package exposes a notemeld console script.\n\n## Local Verification\n- Run `notemeld --help` and confirm exit status 0.\n\n## Verification Contract\n- Completion Mode: target_runtime_required\n- Target Runtime: windows\n- Required Proof:\n  - The installed console script executes on the local Windows shell.\n- Disallowed Substitutions:\n  - Importing the module without executing the console script does not count as proof.\n\n## Execution Policy\n- Ticket Model: single_ticket_phased\n- Continue Policy: allow_non_proof_dependents\n- Proof Auto-Repair Attempts: 1",
    "disciplines": ["Architecture"],
    "type": "Task",
    "size": "S",
    "priority": "P0",
    "dependencies": []
  },
  {
    "id": 2,
    "title": "Wire Scan Command Boundary",
    "description": "## Project Context\nNoteMeld is a greenfield local CLI MVP.\n\n## Ticket Context\nAdd the argparse command boundary for the scan subcommand and a narrow handler seam.\n\n## Acceptance Criteria\n- `notemeld scan --help` documents the local notes directory and report path.\n- Invalid arguments fail with a clear stderr message and non-zero exit status.\n\n## Local Verification\n- Run `notemeld scan --help`.\n- Run an invalid command and confirm the usage error.\n\n## Verification Contract\n- Completion Mode: target_runtime_required\n- Target Runtime: windows\n- Required Proof:\n  - The installed scan command executes on the local Windows shell.\n- Disallowed Substitutions:\n  - Unit-calling the parser directly does not count as proof.\n\n## Execution Policy\n- Ticket Model: single_ticket_phased\n- Continue Policy: allow_non_proof_dependents\n- Proof Auto-Repair Attempts: 1",
    "disciplines": ["Core"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": [1]
  }
]
EOF

  run bash -lc '
    cd "'"$TEST_PROJECT_DIR"'"
    source "'"$LUMBERHACK_DIR"'/funcs/helpers.sh"
    tickets_json=$(cat "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001/tickets.json")
    printf "%s" "$(_realign_heuristic_recommendations "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001" "$tickets_json")"
  '
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq '.tickets_to_tweak | length') -eq 0 ]]
  [[ $(echo "$output" | jq '.why | length') -eq 0 ]]
}

@test "_realign_heuristic_recommendations does not split focused extractor tickets because exclusions name later workflow" {
  cat > .lumber-hack/runs/001/project_context.md <<'EOF'
# Project Context

Classification: mature existing system
EOF
  cat > .lumber-hack/runs/001/scan_metadata.json <<'EOF'
{
  "classification": "mature existing system",
  "missing_foundations": []
}
EOF
  cat > .lumber-hack/runs/001/tickets.json <<'EOF'
[
  {
    "id": 1,
    "title": "Implement Note File Discovery And Date Filtering",
    "description": "## Project Context\nTinyLog is a local Python CLI.\n\n## Ticket Context\nDiscover accepted note files and derive dates from filenames.\n\n## Acceptance Criteria\n- Accepted files are discovered.\n- Dates are derived from filenames.\n\n## Local Verification\n- Run pytest.",
    "disciplines": ["Core"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": []
  },
  {
    "id": 2,
    "title": "Extract MVP TODO Keyword Lines",
    "description": "## Project Context\nTinyLog scans notes and writes a summary.\n\n## Ticket Context\nImplement keyword-based TODO extraction from accepted files. Keep filename discovery, Markdown checkbox handling, date grouping, Markdown summary rendering, output writing, and CLI end-to-end workflow wiring out of this ticket.\n\n## Acceptance Criteria\n- Lines containing TODO in any casing are extracted.\n- Multiline continuations are intentionally ignored.\n\n## Local Verification\n- Run `python -m pytest tests/test_todo_extraction.py`.",
    "disciplines": ["Core"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": [1]
  }
]
EOF

  run bash -lc '
    cd "'"$TEST_PROJECT_DIR"'"
    source "'"$LUMBERHACK_DIR"'/funcs/helpers.sh"
    tickets_json=$(cat "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001/tickets.json")
    printf "%s" "$(_realign_heuristic_recommendations "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001" "$tickets_json")"
  '
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq '.tickets_to_tweak | length') -eq 0 ]]
  [[ $(echo "$output" | jq '.why | length') -eq 0 ]]
}

@test "_realign_heuristic_recommendations does not treat uniform size and priority alone as a queue defect" {
  cat > .lumber-hack/runs/001/project_context.md <<'EOF'
# Project Context

## Scan Findings

### Classification

`existing prototype`
EOF
  cat > .lumber-hack/runs/001/tickets.json <<'EOF'
[
  {
    "id": 1,
    "title": "Bootstrap Shell",
    "description": "## Project Context\nTrackShift local MVP.\n\n## Ticket Context\nCreate the runnable shell.\n\n## Acceptance Criteria\n- The shell launches.\n\n## Local Verification\n- Launch it locally.",
    "disciplines": ["Architecture"],
    "type": "Task",
    "size": "M",
    "priority": "P1",
    "dependencies": []
  },
  {
    "id": 2,
    "title": "Import Video",
    "description": "## Project Context\nTrackShift local MVP.\n\n## Ticket Context\nImport media.\n\n## Acceptance Criteria\n- Media import works.\n\n## Local Verification\n- Import a sample locally.",
    "disciplines": ["Core"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": [1]
  },
  {
    "id": 3,
    "title": "Build Timeline",
    "description": "## Project Context\nTrackShift local MVP.\n\n## Ticket Context\nRender the timeline.\n\n## Acceptance Criteria\n- Timeline renders.\n\n## Local Verification\n- Open it locally.",
    "disciplines": ["Frontend"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": [2]
  },
  {
    "id": 4,
    "title": "Export Video",
    "description": "## Project Context\nTrackShift local MVP.\n\n## Ticket Context\nExport corrected output.\n\n## Acceptance Criteria\n- Export works.\n\n## Local Verification\n- Export a sample locally.",
    "disciplines": ["Core"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": [2]
  }
]
EOF

  run bash -lc '
    cd "'"$TEST_PROJECT_DIR"'"
    source "'"$LUMBERHACK_DIR"'/funcs/helpers.sh"
    tickets_json=$(cat "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001/tickets.json")
    printf "%s" "$(_realign_heuristic_recommendations "'"$TEST_PROJECT_DIR"'/.lumber-hack/runs/001" "$tickets_json")"
  '
  [ "$status" -eq 0 ]

  [[ $(echo "$output" | jq '.missing_tickets_to_add | length') -eq 0 ]]
  [[ $(echo "$output" | jq '.tickets_to_tweak | length') -eq 0 ]]
  [[ $(echo "$output" | jq '.why | length') -eq 0 ]]
}
