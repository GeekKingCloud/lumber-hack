#!/usr/bin/env bats
# tests/unit/tickets.bats — tests for funcs/tickets.sh helpers

load '../helpers/setup.bash'

setup() {
  setup_project
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
}

teardown() {
  teardown_project
}

@test "_discipline_slug normalizes mixed-case labels" {
  run _discipline_slug "QA / Automation"
  [ "$status" -eq 0 ]
  [ "$output" = "qa-automation" ]
}

@test "_tickets_merge_arrays appends ticket arrays" {
  run _tickets_merge_arrays '[{"id":1}]' '[{"id":2}]'
  [ "$status" -eq 0 ]
  [[ "$(echo "$output" | jq 'length')" -eq 2 ]]
}

@test "_tickets_prune_invalid_dependency_gates handles large ticket queues" {
  queue_file="$(mktemp)"
  {
    printf '['
    for i in {1..12}; do
      [[ "$i" -gt 1 ]] && printf ','
      printf '{"id":%s,"title":"Ticket %s","description":"## Project Context\\n' "$i" "$i"
      printf '%*s' 3500 '' | tr ' ' A
      printf '\\n\\n## Dependency Gates\\n- 1: implementation_complete\\n- 99: implementation_complete","disciplines":["Architecture"],"type":"Task","size":"S","priority":"P2","dependencies":[1]}'
    done
    printf ']'
  } > "$queue_file"
  queue_json="$(cat "$queue_file")"
  rm -f "$queue_file"

  run _tickets_prune_invalid_dependency_gates "$queue_json"
  [ "$status" -eq 0 ]
  [[ "$(printf '%s\n' "$output" | jq 'length')" -eq 12 ]]
  [[ "$(printf '%s\n' "$output" | jq -r '.[0].description')" != *"99: implementation_complete"* ]]
}

@test "_tickets_max_id returns the highest id" {
  run _tickets_max_id '[{"id":2},{"id":9}]'
  [ "$status" -eq 0 ]
  [ "$output" = "9" ]
}

@test "_tickets_queue_contract_issues rejects non-canonical disciplines" {
  run _tickets_queue_contract_issues '[
    {
      "id": 1,
      "title": "Create Test Harness",
      "description": "## Project Context\nTrackShift needs a test harness.\n\n## Ticket Context\nSet up baseline validation.\n\n## Acceptance Criteria\n- A minimal harness exists.\n\n## Local Verification\n- Run the harness locally.",
      "disciplines": ["Quality Assurance"],
      "type": "Task",
      "size": "M",
      "priority": "P1",
      "dependencies": []
    }
  ]'
  [ "$status" -eq 0 ]
  [[ "$output" == *"non-canonical disciplines"* ]]
}

@test "_slice_result_contract_issues rejects empty discipline slice output" {
  run _slice_result_contract_issues '{"slices":[],"flags":[]}' "Frontend"
  [ "$status" -eq 0 ]
  [[ "$output" == *"at least one Frontend slice"* ]]
}

@test "_tickets_renumber_dependency_safe_order reorders forward dependencies and rewrites ids" {
  run _tickets_renumber_dependency_safe_order '[
    {
      "id": 1,
      "title": "Bootstrap Runnable App Shell",
      "description": "## Project Context\nNeed a runnable shell.\n\n## Ticket Context\nCreate the shell.\n\n## Acceptance Criteria\n- App shell exists.",
      "disciplines": ["Architecture"],
      "type": "Feature",
      "size": "S",
      "priority": "P1",
      "dependencies": []
    },
    {
      "id": 2,
      "title": "Create Playback Controls",
      "description": "## Project Context\nNeed playback controls.\n\n## Ticket Context\nCreate playback UI.\n\n## Acceptance Criteria\n- Controls exist.",
      "disciplines": ["Frontend"],
      "type": "Feature",
      "size": "S",
      "priority": "P1",
      "dependencies": [3]
    },
    {
      "id": 3,
      "title": "Implement Preview Playback Pipeline",
      "description": "## Project Context\nNeed a preview pipeline.\n\n## Ticket Context\nCreate preview backing logic.\n\n## Acceptance Criteria\n- Preview path exists.",
      "disciplines": ["Core"],
      "type": "Feature",
      "size": "M",
      "priority": "P1",
      "dependencies": [1]
    }
  ]'
  [ "$status" -eq 0 ]
  [[ "$(echo "$output" | jq -r '.[0].title')" == "Bootstrap Runnable App Shell" ]]
  [[ "$(echo "$output" | jq -r '.[1].title')" == "Implement Preview Playback Pipeline" ]]
  [[ "$(echo "$output" | jq -r '.[2].title')" == "Create Playback Controls" ]]
  [[ "$(echo "$output" | jq -c '[.[].id]')" == "[1,2,3]" ]]
  [[ "$(echo "$output" | jq -c '.[0].dependencies')" == "[]" ]]
  [[ "$(echo "$output" | jq -c '.[1].dependencies')" == "[1]" ]]
  [[ "$(echo "$output" | jq -c '.[2].dependencies')" == "[2]" ]]
}

@test "_tickets_renumber_dependency_safe_order reports missing dependency blockers" {
  run_output_file="$(mktemp)"
  if _tickets_renumber_dependency_safe_order '[
    {
      "id": 1,
      "dependencies": [99]
    }
  ]' > "$run_output_file"; then
    status=0
  else
    status=$?
  fi
  run_output="$(cat "$run_output_file")"
  rm -f "$run_output_file"
  [ "$status" -eq 1 ]
  [ "$TICKETS_RENUMBER_FAILURE_REASON" = "missing_dependency" ]
  [[ "$(echo "$TICKETS_RENUMBER_BLOCKED_TICKET_IDS" | jq -c 'sort')" == "[1]" ]]
  [[ "$(echo "$TICKETS_RENUMBER_REMAINING_DEP_IDS" | jq -c 'sort')" == "[99]" ]]
  [ -z "$run_output" ]
}

@test "_tickets_renumber_dependency_safe_order reports dependency cycles and blockers" {
  run_output_file="$(mktemp)"
  if _tickets_renumber_dependency_safe_order '[
    {
      "id": 1,
      "dependencies": [2]
    },
    {
      "id": 2,
      "dependencies": [1]
    }
  ]' > "$run_output_file"; then
    status=0
  else
    status=$?
  fi
  run_output="$(cat "$run_output_file")"
  rm -f "$run_output_file"
  [ "$status" -eq 1 ]
  [ "$TICKETS_RENUMBER_FAILURE_REASON" = "dependency_cycle" ]
  [[ "$(echo "$TICKETS_RENUMBER_BLOCKED_TICKET_IDS" | jq -c 'sort')" == "[1,2]" ]]
  [[ "$(echo "$TICKETS_RENUMBER_REMAINING_DEP_IDS" | jq -c 'sort')" == "[1,2]" ]]
  [ -z "$run_output" ]
}

@test "_single_ticket_contract_issues rejects out-of-order description sections" {
  run _single_ticket_contract_issues '{
    "id": 1,
    "title": "Order Sensitive Ticket",
    "description": "## Acceptance Criteria\n- A local behavior works.\n- It is testable.\n\n## Project Context\nOrder should be fixed.\n\n## Ticket Context\nOwn the slice.\n\n## Local Verification\n- Verify behavior.",
    "disciplines": ["Architecture"],
    "type": "Task",
    "size": "M",
    "priority": "P2",
    "dependencies": []
  }' Architecture 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"Ticket description quality requires all sections"* || "$output" == *"exact order"* ]]
}

@test "_single_ticket_contract_issues rejects too few concrete acceptance criteria bullets" {
  run _single_ticket_contract_issues '{
    "id": 1,
    "title": "Acceptance Criteria Ticket",
    "description": "## Project Context\nTrackShift proof of concept.\n\n## Ticket Context\nCapture the selected slice.\n\n## Acceptance Criteria\n- Do the slice.\n\n## Local Verification\n- Run quick smoke check.",
    "disciplines": ["Frontend"],
    "type": "Task",
    "size": "S",
    "priority": "P2",
    "dependencies": []
  }' Frontend 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"at least 2 concrete Acceptance Criteria"* ]]
}

@test "_single_ticket_contract_issues rejects placeholder local verification" {
  run _single_ticket_contract_issues '{
    "id": 1,
    "title": "Verification Ticket",
    "description": "## Project Context\nTrackShift proof of concept.\n\n## Ticket Context\nCapture the selected slice.\n\n## Acceptance Criteria\n- The slice is implemented.\n- Data flows are wired.\n\n## Local Verification\n- TBD",
    "disciplines": ["Core"],
    "type": "Feature",
    "size": "S",
    "priority": "P2",
    "dependencies": []
  }' Core 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"Local Verification"* ]]
}

@test "_single_ticket_contract_issues requires a verification contract for proof-sensitive tickets" {
  run _single_ticket_contract_issues '{
    "id": 1,
    "title": "Implement Monitor Locking Logic",
    "description": "## Project Context\nLockingGlass must keep a locked monitor pinned during Windows desktop switching.\n\n## Ticket Context\nImplement the COM-backed monitor-lock behavior and react to virtual desktop switches for locked displays.\n\n## Acceptance Criteria\n- Locked monitors stay pinned during Windows virtual desktop switches.\n- The implementation reacts to display and desktop switch events.\n\n## Local Verification\n- Run a local smoke path that exercises the monitor-lock workflow.",
    "disciplines": ["Core"],
    "type": "Feature",
    "size": "L",
    "priority": "P0",
    "dependencies": []
  }' Core 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"Proof-sensitive tickets require a ## Verification Contract section"* ]]
}

@test "_single_ticket_contract_issues rejects replay-only proof for live platform tickets" {
  run _single_ticket_contract_issues '{
    "id": 1,
    "title": "Install Windows Autostart Integration",
    "description": "## Project Context\nLockingGlass needs a real Windows autostart path for the tray app.\n\n## Ticket Context\nWrite the Run-key autostart integration so the background app launches on Windows sign-in.\n\n## Acceptance Criteria\n- The autostart path writes the expected current-user Run entry.\n- The tray app relaunches through the installed autostart path.\n\n## Local Verification\n- Run the autostart command locally and inspect the configured output or registry probe.\n\n## Verification Contract\n- Completion Mode: replay_allowed\n- Target Runtime: windows\n- Required Proof:\n  - Prove the autostart flow works on the live Windows runtime.\n- Disallowed Substitutions:\n  - scripted replay",
    "disciplines": ["Architecture"],
    "type": "Task",
    "size": "M",
    "priority": "P1",
    "dependencies": []
  }' Architecture 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"cannot set Verification Contract Completion Mode to replay_allowed"* ]]
}

@test "_single_ticket_contract_issues requires an execution policy for proof-sensitive tickets" {
  run _single_ticket_contract_issues '{
    "id": 1,
    "title": "Implement Monitor Locking Logic",
    "description": "## Project Context\nLockingGlass must keep a locked monitor pinned during Windows desktop switching.\n\n## Ticket Context\nImplement the COM-backed monitor-lock behavior and react to virtual desktop switches for locked displays.\n\n## Acceptance Criteria\n- Locked monitors stay pinned during Windows virtual desktop switches.\n- The implementation reacts to display and desktop switch events.\n\n## Local Verification\n- Run a local smoke path that exercises the monitor-lock workflow.\n\n## Verification Contract\n- Completion Mode: target_runtime_required\n- Target Runtime: windows\n- Required Proof:\n  - Prove locked monitor behavior stays pinned during real Windows virtual desktop switches.\n- Disallowed Substitutions:\n  - scripted replay",
    "disciplines": ["Core"],
    "type": "Feature",
    "size": "L",
    "priority": "P0",
    "dependencies": []
  }' Core 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"Proof-sensitive tickets require a ## Execution Policy section"* ]]
}

@test "_single_ticket_contract_issues rejects dependency gates that reference non-dependencies" {
  run _single_ticket_contract_issues '{
    "id": 2,
    "title": "Wire Tray App To Live Controller",
    "description": "## Project Context\nLockingGlass should wire the tray flow to the live monitor-lock controller.\n\n## Ticket Context\nConnect the background tray app to the real controller once the monitor-lock implementation exists.\n\n## Acceptance Criteria\n- The tray app talks to the live controller path.\n- The tray flow no longer depends on the prototype seam.\n\n## Local Verification\n- Run the background app locally and verify it reaches the live controller path.\n\n## Verification Contract\n- Completion Mode: target_runtime_required\n- Target Runtime: windows\n- Required Proof:\n  - Prove the tray flow uses the live Windows controller path.\n- Disallowed Substitutions:\n  - scripted replay\n\n## Execution Policy\n- Ticket Model: single_ticket_phased\n- Continue Policy: allow_non_proof_dependents\n- Proof Auto-Repair Attempts: 1\n\n## Dependency Gates\n- 99: implementation_complete",
    "disciplines": ["Architecture"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": [1]
  }' Architecture 2
  [ "$status" -eq 0 ]
  [[ "$output" == *"Dependency Gates can only reference ticket dependencies already listed on the ticket"* ]]
}

@test "_tickets_prune_invalid_dependency_gates removes gate lines for non-dependencies" {
  run _tickets_prune_invalid_dependency_gates '[
    {
      "id": 2,
      "title": "Downstream",
      "description": "## Project Context\nContext.\n\n## Ticket Context\nTicket.\n\n## Acceptance Criteria\n- Works.\n\n## Local Verification\n- Run tests.\n\n## Dependency Gates\n- 1: implementation_complete\n- 99: fully_complete",
      "disciplines": ["Core"],
      "type": "Task",
      "size": "S",
      "priority": "P1",
      "dependencies": [1]
    }
  ]'
  [ "$status" -eq 0 ]
  [[ "$output" == *"1: implementation_complete"* ]]
  [[ "$output" != *"99: fully_complete"* ]]
}
