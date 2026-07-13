#!/usr/bin/env bats
# tests/unit/check.bats — tests for check.sh

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  create_mock_coding_agent >/dev/null
}

teardown() {
  teardown_project
}

write_checked_run() {
  create_run_fixture 001
  create_run_fixture 002
  mkdir -p .lumber-hack/runs/002/logs

  cat > .lumber-hack/runs/002/meta.json <<'JSON'
{
  "run_id": "002",
  "timestamp": "2024-01-01T00:00:00Z",
  "status": "realign_failed",
  "realign": {
    "status": "failed",
    "reason": "invalid_ticket_contract",
    "error": "Realign produced an invalid tickets.json.",
    "blocked_ticket_ids": [2]
  }
}
JSON

  cat > .lumber-hack/runs/002/project_context.md <<'EOF'
# Project Context
EOF
  cat > .lumber-hack/runs/002/development_plan.md <<'EOF'
# Development Plan
EOF
  cat > .lumber-hack/runs/002/disciplines.json <<'JSON'
[
  {"discipline": "Architecture", "context": "Bootstrap the project."}
]
JSON
  cat > .lumber-hack/runs/002/slices.json <<'JSON'
[
  {"discipline": "Architecture", "slice": "Bootstrap App", "context": "Create the app shell."}
]
JSON
  cat > .lumber-hack/runs/002/unapproved_tickets.json <<'JSON'
[
  {
    "id": 1,
    "title": "Bootstrap App",
    "description": "## Project Context\nBuild a shell.\n\n## Ticket Context\nCreate the initial shell.\n\n## Acceptance Criteria\n- Shell exists.\n\n## Local Verification\n- Run local checks.",
    "disciplines": ["Architecture"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": []
  }
]
JSON
  cat > .lumber-hack/runs/002/tickets.json <<'JSON'
[
  {
    "id": 1,
    "title": "Bootstrap App",
    "description": "## Project Context\nBuild a shell.\n\n## Ticket Context\nCreate the initial shell.\n\n## Acceptance Criteria\n- Shell exists.\n\n## Local Verification\n- Run local checks.",
    "disciplines": ["Architecture"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": []
  },
  {
    "id": 2,
    "title": "Broken Followup",
    "description": "Too thin.",
    "disciplines": ["Architecture"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": [99]
  }
]
JSON
  cat > .lumber-hack/runs/002/realign-flags.json <<'JSON'
[
  {
    "kind": "ticket_warning",
    "summary": "Ticket needs a narrower proof target",
    "details": "Split the ticket or add clearer verification.",
    "ticket_ids": [2]
  }
]
JSON
}

@test "check reports latest run issues and recommended steps" {
  write_checked_run

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check

  [ "$status" -eq 0 ]
  [[ "$output" == *"lumber-hack check"* ]]
  [[ "$output" == *"Run ID: 002"* ]]
  [[ "$output" == *"Status: realign_failed"* ]]
  [[ "$output" == *"Check report:"* ]]
  [[ "$output" == *"ERROR run tickets #2"* ]]
  [[ "$output" == *"Reason: invalid_ticket_contract"* ]]
  [[ "$output" == *"WARNING realign tickets #2"* ]]
  [[ "$output" == *"Ticket #2"* ]]
  [[ "$output" == *"lumberhack resume 002"* ]]
}

@test "check json reports issues and next steps" {
  write_checked_run

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.ok' <<< "$output")" = "true" ]
  [ "$(jq -r '.run_id' <<< "$output")" = "002" ]
  [ "$(jq -r '.status' <<< "$output")" = "realign_failed" ]
  [ "$(jq -r '.check_report.report_file | endswith("/check_reports/001/report.md")' <<< "$output")" = "true" ]
  [ -f "$(jq -r '.check_report.report_file' <<< "$output")" ]
  [ "$(jq -r '.error_count > 0' <<< "$output")" = "true" ]
  [ "$(jq -r 'any(.issues[]; .ticket_ids == [2])' <<< "$output")" = "true" ]
  [ "$(jq -r '.next_steps[0].command' <<< "$output")" = "Fix the reported ticket issue, then lumberhack resume 002" ]
}

@test "check reports missing final tickets instead of inspecting draft queue" {
  write_checked_run
  rm -f .lumber-hack/runs/002/tickets.json

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --json

  [ "$status" -eq 0 ]
  [ "$(jq -r 'any(.issues[]; .reason == "missing_artifact" and (.summary | contains("Missing tickets.json")))' <<< "$output")" = "true" ]
  [ "$(jq -r 'any(.issues[]; .artifact | endswith("/tickets.json"))' <<< "$output")" = "true" ]
  [ "$(jq -r 'any(.issues[]; .reason == "invalid_ticket_contract" and (.artifact | endswith("/unapproved_tickets.json")))' <<< "$output")" = "false" ]
}

@test "check recommends the public resume command for an incomplete run without tickets" {
  create_run_fixture 001

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 1 --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.next_steps[0].command' <<< "$output")" = "Run lumberhack resume 001." ]
  [[ "$output" != *"lumberhack run 001"* ]]

  run bash -c 'source "$1/funcs/helpers.sh"; _check_next_step_for_status 001 run_created' _ "$LUMBERHACK_DIR"
  [ "$status" -eq 0 ]
  [ "$output" = "lumberhack resume 001" ]
}

@test "check fix reuses existing report and writes fix report" {
  write_checked_run

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --json
  [ "$status" -eq 0 ]
  first_report="$(jq -r '.check_report.report_file' <<< "$output")"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --fix --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.check_report.reused' <<< "$output")" = "true" ]
  [ "$(jq -r '.check_report.report_file' <<< "$output")" = "$first_report" ]
  [ "$(jq -r '.fix.fix_file | endswith("/check_reports/001/fix.md")' <<< "$output")" = "true" ]
  [ -f "$(jq -r '.fix.fix_file' <<< "$output")" ]
}

@test "check accepts explicit unpadded run id" {
  write_checked_run

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check 2 --json

  [ "$status" -eq 0 ]
  [ "$(jq -r '.run_id' <<< "$output")" = "002" ]
}

@test "check rejects multiple run selectors" {
  write_checked_run

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check latest 2

  [ "$status" -eq 1 ]
  [[ "$output" == *"Only one run id may be provided"* ]]
}

@test "check fails clearly when there are no runs" {
  rm -rf .lumber-hack/runs

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" check

  [ "$status" -eq 1 ]
  [[ "$output" == *"No runs found"* ]]
}
