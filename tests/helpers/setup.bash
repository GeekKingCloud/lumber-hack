#!/usr/bin/env bash
# tests/helpers/setup.bash — Shared bats test setup

# Root of the lumberhack repo checkout. Individual tests run commands through a
# temp install root so test-only adapters never live in the production adapter tree.
LUMBERHACK_REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
LUMBERHACK_DIR="$LUMBERHACK_REPO_DIR"

# Expose config mutation helpers to test files that adjust config.env fixtures.
source "$LUMBERHACK_REPO_DIR/funcs/config.sh"

copy_adapter_tree_without_test_only_entries() {
  local source_root="$1"
  local dest_root="$2"
  local adapter_dir="" adapter_name=""

  mkdir -p "$dest_root"
  for adapter_dir in "$source_root"/*; do
    [[ -d "$adapter_dir" ]] || continue
    adapter_name="$(basename "$adapter_dir")"
    case "$adapter_name" in
      fixture|custom)
        continue ;;
    esac
    cp -R "$adapter_dir" "$dest_root/"
  done
}

write_test_ticket_manager_adapter() {
  local adapter_dir="$1/adapters/ticket_managers/test_ticket_manager"
  mkdir -p "$adapter_dir"
  cat > "$adapter_dir/AGENTS.md" <<'EOF'
# Lumberhack Ticket Manager Adapter: Test

This adapter is test-only and provides deterministic guidance for Lumberhack unit tests.
EOF
  cat > "$adapter_dir/config.env" <<'EOF'
# Test ticket-manager adapter config
TEST_TICKET_MANAGER_URL=""
EOF
  cat > "$adapter_dir/adapter.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

if [[ "${1:-}" == "--capabilities" ]]; then
  jq -n '{ok:true,status:"operational",operations:["import_tickets","add_ticket"],error:null}'
  exit 0
fi

request_file="${1:-}"
[[ -n "$request_file" && -f "$request_file" ]] || {
  jq -n '{ok:false,status:"invalid_request",imported_count:0,created_count:0,items:[],error:"missing request"}'
  exit 1
}

output_path="$(jq -r '.output_path // ""' "$request_file")"
operation="$(jq -r '.operation' "$request_file")"
run_id="$(jq -r '.run_id' "$request_file")"
count=0

case "$operation" in
  import_tickets)
    count="$(jq '.tickets | length' "$request_file")"
    if [[ "${APPLY_REPORT_BYTES:-0}" =~ ^[0-9]+$ && "${APPLY_REPORT_BYTES:-0}" -gt 0 ]]; then
      notes_file="$(mktemp)"
      head -c "$APPLY_REPORT_BYTES" < /dev/zero | tr '\0' x > "$notes_file"
      payload="$(jq -n --arg run_id "$run_id" --argjson count "$count" --rawfile notes "$notes_file" '{ok:true,status:"imported",imported_count:$count,created_count:0,items:[{run_id:$run_id,notes:$notes}],error:null}')"
      rm -f "$notes_file"
    else
      payload="$(jq -n --arg run_id "$run_id" --argjson count "$count" '{ok:true,status:"imported",imported_count:$count,created_count:0,items:[{run_id:$run_id}],error:null}')"
    fi
    ;;
  add_ticket)
    payload="$(jq -n --arg run_id "$run_id" '{ok:true,status:"created",imported_count:0,created_count:1,items:[{run_id:$run_id}],error:null}')"
    ;;
  *)
    payload="$(jq -n --arg operation "$operation" '{ok:false,status:"invalid_request",imported_count:0,created_count:0,items:[],error:("unsupported operation: " + $operation)}')"
    [[ -n "$output_path" ]] && printf '%s\n' "$payload" > "$output_path"
    printf '%s\n' "$payload"
    exit 1
    ;;
esac

printf '%s|%s|%s\n' "$operation" "$run_id" "$count" >> "./adapter-apply.log"
[[ -n "$output_path" ]] && printf '%s\n' "$payload" > "$output_path"
printf '%s\n' "$payload"
EOF
  chmod +x "$adapter_dir/adapter.sh"
}

write_test_coding_agent_adapter() {
  local adapter_dir="$1/adapters/coding_agents/test_coding_agent"
  mkdir -p "$adapter_dir"
  cat > "$adapter_dir/adapter.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

case "${1:-}" in
  --check)
    exit 0
    ;;
  --name)
    printf 'test_coding_agent\n'
    exit 0
    ;;
esac

mode="$1"
cwd="$2"
prompt_file="$3"
output_file="$4"
prompt="$(cat "$prompt_file")"

cd "$cwd"

if [[ -n "${TIMEOUT_DURATION_LOG:-}" && -n "${LUMBERHACK_ACTIVE_TIMEOUT_SECONDS:-}" ]]; then
  printf '%ss\n' "$LUMBERHACK_ACTIVE_TIMEOUT_SECONDS" > "$TIMEOUT_DURATION_LOG"
fi

if [[ -n "${CODING_AGENT_RUN_TIMEOUT_LOG:-}" ]]; then
  printf '%s\n' "${5:-}" >> "$CODING_AGENT_RUN_TIMEOUT_LOG"
fi

if [[ -n "${CODING_AGENT_RUN_STAGE_LOG:-}" ]]; then
  printf '%s\n' "${7:-}" >> "$CODING_AGENT_RUN_STAGE_LOG"
fi

if [[ "$prompt" == *"Task kind: scan"* ]]; then
  cat > "$output_file" <<'SCAN'
# Project Context

## Original Ask

Future-state concept is captured in development_plan.md by assess.

## Scan Findings

### Repo Classification

- **Classification**: existing prototype
- **Evidence**: Test coding-agent scan inspected the working tree.
- **Planning Implication**: Treat existing implementation and missing foundations as planning input.

### Repository Snapshot

- **Files scanned**: test

## Current State Notes

No additional user context provided yet.

## Constraints

- Timeline / milestone: not provided
- Team / ownership: not provided
- Integration / compliance notes: not provided
- Non-goals / out of scope: not provided

## Planning Notes

Add details the repository scan cannot infer, such as delivery intent, rollout constraints, domain assumptions, or how aggressively existing code may be replaced.
SCAN
  exit 0
fi

if [[ "$prompt" == *"Task kind: assess"$'\n'* ]]; then
  if [[ "$prompt" == *"# New Answers from Agent"* ]]; then
    count_file="${ASSESS_VALIDATION_COUNT_FILE:-.lumberhack/runs/001/.assessment-validation-count}"
    mkdir -p "$(dirname "$count_file")"
    count="$(cat "$count_file" 2>/dev/null || printf '0')"
    count="$((count + 1))"
    printf '%s\n' "$count" > "$count_file"
    if [[ "$count" -eq 1 ]]; then
      cat "${LUMBERHACK_DIR}/tests/fixtures/assessment_iterations/assessment/assessment-update-1.md" > "$output_file"
    else
      cat > "$output_file" <<'ASSESS_VALIDATED'
VALIDATED

## Risks & Unknowns

- No additional blocking unknowns remain for the first MVP.

## Scope & Timeline

- Keep the queue focused on the earliest runnable local workflow.

## Technical Requirements

- Preserve the settled local MVP defaults.

## Business Requirements

- Deliver the primary user journey cleanly.
ASSESS_VALIDATED
    fi
  else
    cat "${LUMBERHACK_DIR}/tests/fixtures/assessment_iterations/assessment/assessment-initial.md" > "$output_file"
  fi
  exit 0
fi

if [[ "$prompt" == *"Task kind: assess_assume"* ]]; then
  awk '
    /^### Q[0-9]+$/ {
      q=$0
      sub(/^### Q/, "", q)
      print q
    }
  ' <<< "$prompt" | jq -Rn '
    reduce inputs as $q (
      {answers: {}};
      if $q == "" then
        .
      else
        .answers[$q] = ("Assumed answer for question " + $q)
      end
    )
  ' > "$output_file"
  exit 0
fi

if [[ "$prompt" == *"Task kind: delegate"* ]]; then
  if [[ -n "${DELEGATE_CALL_COUNT_FILE:-}" ]]; then
    count="$(cat "$DELEGATE_CALL_COUNT_FILE" 2>/dev/null || printf '0')"
    count="$((count + 1))"
    printf '%s\n' "$count" > "$DELEGATE_CALL_COUNT_FILE"
  else
    count=1
  fi

  if [[ "$count" -eq 1 && -n "${DELEGATE_FIRST_RESPONSE_FILE:-}" && -f "$DELEGATE_FIRST_RESPONSE_FILE" ]]; then
    cat "$DELEGATE_FIRST_RESPONSE_FILE" > "$output_file"
  elif [[ -n "${DELEGATE_RESPONSE_FILE:-}" && -f "$DELEGATE_RESPONSE_FILE" ]]; then
    cat "$DELEGATE_RESPONSE_FILE" > "$output_file"
  else
    cat "${LUMBERHACK_DIR}/tests/fixtures/ai_responses/disciplines.json" > "$output_file"
  fi
  exit 0
fi

if [[ "$prompt" == *"Task kind: slice"$'\n'* ]]; then
  discipline=$(awk '/^# Discipline: /{sub(/^# Discipline: /, ""); print; exit}' <<< "$prompt")
  case "$discipline" in
    Architecture|Core)
      jq -nc \
        --arg discipline "$discipline" \
        --argjson slices "$(jq -c --arg discipline "$discipline" 'map(select(.discipline == $discipline))' "${LUMBERHACK_DIR}/tests/fixtures/ai_responses/slices.json")" \
        '{slices: $slices, flags: []}' > "$output_file"
      ;;
    Frontend)
      if [[ "${SLICE_INVALID_FLAGS:-0}" == "1" ]]; then
        jq -nc \
          --argjson slices "$(jq -c 'map(select(.discipline == "Frontend"))' "${LUMBERHACK_DIR}/tests/fixtures/ai_responses/slices.json")" \
          '{
            slices: $slices,
            flags: [
              {
                slice: "Wire Preview and Export Controls",
                kind: "scope_risk",
                summary: ""
              }
            ]
          }' > "$output_file"
      else
        jq -nc \
          --argjson slices "$(jq -c 'map(select(.discipline == "Frontend"))' "${LUMBERHACK_DIR}/tests/fixtures/ai_responses/slices.json")" \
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
          }' > "$output_file"
      fi
      ;;
    *)
      exit 1
      ;;
  esac
  exit 0
fi

if [[ "$prompt" == *"Task kind: ticketer"* ]]; then
  slice_json=$(awk '
    /^# Slice$/ { capture=1; next }
    capture && /^# Starting Ticket ID$/ { exit }
    capture { print }
  ' <<< "$prompt")
  slice=$(jq -r '.slice // empty' <<< "$slice_json")
  discipline=$(jq -r '.discipline // empty' <<< "$slice_json")
  id=$(awk '/^# Starting Ticket ID$/{getline; getline; print; exit}' <<< "$prompt")

  if [[ -n "${TICKETER_CAPTURE_PROMPT_FILE:-}" ]]; then
    if [[ -z "${TICKETER_CAPTURE_PROMPT_SLICE:-}" || "$slice" == "$TICKETER_CAPTURE_PROMPT_SLICE" ]]; then
      printf '%s' "$prompt" > "$TICKETER_CAPTURE_PROMPT_FILE"
    fi
  fi

  case "${TICKETER_RESPONSE_MODE:-fixture}" in
    invalid_discipline)
      if [[ "$slice" == "Bootstrap Windows Desktop Shell" ]]; then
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
          }' > "$output_file"
      else
        jq -c --arg slice "$slice" '{ticket: (.[] | select(.title == $slice)), flags: []}' "${LUMBERHACK_DIR}/tests/fixtures/ai_responses/tickets.json" > "$output_file"
      fi
      ;;
    weak_description)
      if [[ "$slice" == "Bootstrap Windows Desktop Shell" ]]; then
        jq -nc --argjson id "$id" '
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
          }' > "$output_file"
      else
        jq -c --arg slice "$slice" '{ticket: (.[] | select(.title == $slice)), flags: []}' "${LUMBERHACK_DIR}/tests/fixtures/ai_responses/tickets.json" > "$output_file"
      fi
      ;;
    uniform)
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
        }' > "$output_file"
      ;;
    fixture)
      jq -c --arg slice "$slice" '{ticket: (.[] | select(.title == $slice)), flags: []}' "${LUMBERHACK_DIR}/tests/fixtures/ai_responses/tickets.json" > "$output_file"
      ;;
    *)
      exit 1
      ;;
  esac
  exit 0
fi

if [[ "$prompt" == *"Task kind: slice_repair"* ]]; then
  raw_response=$(awk '
    /^## Raw Response To Repair$/ {
      capture=1
      next
    }
    capture {
      print
    }
  ' <<< "$prompt")
  printf '%s\n' "$raw_response" | jq -c '
    .flags = [
      (.flags[]? // {})
      | .summary = (if (.summary // "") == "" then "Slice mixes preview and export workflow ownership" else .summary end)
      | .details = (if (.details // "") == "" then "Keep preview/playback ownership separate from export/render ownership so downstream tickets stay narrow and avoid overlap." else .details end)
    ]
  ' > "$output_file" 2>/dev/null || printf '{"slices":[],"flags":[]}\n' > "$output_file"
  exit 0
fi

if [[ "$prompt" == *"Task kind: check_report"* ]]; then
  run_id=$(awk -F': ' '/^- Run ID: /{print $2; exit}' <<< "$prompt")
  cat > "$output_file" <<REPORT
# Lumberhack Check Report

- Run: ${run_id}
- Status: diagnosed
- Summary: test coding-agent check report created.
- Next: use the recommended command from deterministic check JSON.
REPORT
  exit 0
fi

if [[ "$prompt" == *"Task kind: check_fix"* ]]; then
  run_id=$(awk -F': ' '/^- Run ID: /{print $2; exit}' <<< "$prompt")
  cat > "$output_file" <<REPORT
# Lumberhack Check Fix

- Run: ${run_id}
- Status: attempted
- Summary: test coding-agent fix path executed.
- Next: rerun lumberhack check ${run_id}.
REPORT
  exit 0
fi

if [[ "$prompt" == *"Task kind: realign"* ]]; then
  run_dir=$(awk '/^## Run Directory$/{getline; getline; print; exit}' <<< "$prompt" | tr -d '`')
  draft_file="${run_dir}/unapproved_tickets.json"
  approved_file="${LUMBERHACK_DIR}/tests/fixtures/ai_responses/tickets-approved.json"
  needs_patch=0
  [[ -f "$draft_file" ]] || draft_file="${run_dir}/tickets.json"

  if [[ "${REALIGN_WEAK_PATCH:-0}" == "1" ]]; then
    patched_tickets="$(jq '.[0].description = "## Project Context\nTrackShift needs a runnable shell.\n\n## Ticket Context\nCreate shell with a runnable initial window and shell process startup.\n\n## Acceptance Criteria\n- The shell launches.\n- The window is functional for local navigation and project loading.\n\n## Local Verification\n- Run the shell executable and verify the window opens." | .' "$draft_file")"
    printf '%s' "$patched_tickets" > "${run_dir}/tickets.json"
    printf '# Realign\n\n- Updated tickets.json: yes\n' > "$output_file"
    exit 0
  fi

  if [[ "${REALIGN_RETRY_PATCH:-0}" == "1" ]]; then
    attempt_file="${run_dir}/.realign_retry_attempt"
    attempt="$(cat "$attempt_file" 2>/dev/null || printf '0')"
    attempt="$((attempt + 1))"
    printf '%s' "$attempt" > "$attempt_file"

    if [[ "$attempt" -gt 1 && -f "$run_dir/unapproved_tickets.json" ]]; then
      cat > "$run_dir/tickets.json" <<'JSON'
[
  {
    "id": 1,
    "title": "Bootstrap Runnable App Shell",
    "description": "## Project Context\nTrackShift proof of concept.\n\n## Ticket Context\nCreate first ticket.\n\n## Acceptance Criteria\n- First ticket is valid.\n- It can be validated locally.\n\n## Local Verification\n- Run first ticket checks.",
    "disciplines": ["Architecture"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": []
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
JSON
    else
      cp "$run_dir/unapproved_tickets.json" "$run_dir/tickets.json"
    fi
    printf '# Realign\n\n- Retried with attempt %s\n- Updated tickets.json: yes\n' "$attempt" > "$output_file"
    exit 0
  fi

  if [[ "${REALIGN_AGENT_FAIL:-0}" == "1" ]]; then
    printf 'test coding-agent realign failed\n' >&2
    exit 23
  elif [[ "${REALIGN_DELETE_TICKETS:-0}" == "1" ]]; then
    rm -f "${run_dir}/tickets.json"
  else
    if [[ "${REALIGN_PATCH:-0}" == "1" ]]; then
      needs_patch=1
    fi
    if [[ "$prompt" == *"Missing tickets to add:"* && "$prompt" != *"Missing tickets to add: none"* ]]; then
      needs_patch=1
    fi
    if [[ "$prompt" == *"Split this ticket instead of upsizing it"* ]]; then
      needs_patch=1
    fi

    if [[ "$needs_patch" == "1" && -f "$approved_file" ]]; then
      cp "$approved_file" "${run_dir}/tickets.json"
    elif [[ -f "$draft_file" ]]; then
      cp "$draft_file" "${run_dir}/tickets.json"
    fi
  fi

  {
    printf '# Realign\n\n'
    printf -- '- Updated tickets.json: %s\n' "$([[ "$needs_patch" == "1" ]] && printf yes || printf no)"
    printf -- '- Approval mode: %s\n' "$([[ "$needs_patch" == "1" ]] && printf patched || printf approved_unchanged)"
    printf -- '- Changes made: %s\n' "$([[ "$needs_patch" == "1" ]] && printf 'applied minimal queue repairs.' || printf 'approved the draft queue unchanged.')"
    printf -- '- Blockers: none\n'
  } > "$output_file"
  if [[ "${REALIGN_REPORT_BYTES:-0}" =~ ^[0-9]+$ && "${REALIGN_REPORT_BYTES:-0}" -gt 0 ]]; then
    head -c "${REALIGN_REPORT_BYTES}" /dev/zero | tr '\0' 'x' >> "$output_file"
  fi
  exit 0
fi

printf 'Unsupported test coding-agent prompt\n' >&2
exit 1
EOF
  chmod +x "$adapter_dir/adapter.sh"
}

setup_test_lumberhack_install() {
  TEST_LUMBERHACK_DIR="$TEST_PROJECT_DIR/lumberhack-test-install"
  mkdir -p "$TEST_LUMBERHACK_DIR"

  find "$LUMBERHACK_REPO_DIR" -maxdepth 1 -type f \( -name '*.sh' -o -name 'VERSION' \) -exec cp {} "$TEST_LUMBERHACK_DIR/" \;
  cp -R "$LUMBERHACK_REPO_DIR/funcs" "$TEST_LUMBERHACK_DIR/"
  cp -R "$LUMBERHACK_REPO_DIR/prompts" "$TEST_LUMBERHACK_DIR/"
  mkdir -p "$TEST_LUMBERHACK_DIR/tests"
  cp -R "$LUMBERHACK_REPO_DIR/tests/fixtures" "$TEST_LUMBERHACK_DIR/tests/"

  copy_adapter_tree_without_test_only_entries "$LUMBERHACK_REPO_DIR/adapters/coding_agents" "$TEST_LUMBERHACK_DIR/adapters/coding_agents"
  copy_adapter_tree_without_test_only_entries "$LUMBERHACK_REPO_DIR/adapters/ticket_managers" "$TEST_LUMBERHACK_DIR/adapters/ticket_managers"
  write_test_coding_agent_adapter "$TEST_LUMBERHACK_DIR"
  write_test_ticket_manager_adapter "$TEST_LUMBERHACK_DIR"

  export TEST_LUMBERHACK_DIR
  export LUMBERHACK_DIR="$TEST_LUMBERHACK_DIR"
}

# Create a temp project dir with a minimal .lumberhack/ for each test
setup_project() {
  TEST_PROJECT_DIR="$(mktemp -d)"
  setup_test_lumberhack_install
  mkdir -p "$TEST_PROJECT_DIR/.lumberhack/runs"
  cp "$LUMBERHACK_DIR/tests/fixtures/config.env" \
     "$TEST_PROJECT_DIR/.lumberhack/config.env"

  # Initialize test project paths for helper-level tests.
  mkdir -p "$TEST_PROJECT_DIR/.lumberhack/runtime/processes"
  export LH_DIR="$TEST_PROJECT_DIR/.lumberhack"
  export RUNS_DIR="$LH_DIR/runs"
  export CONFIG_FILE="$LH_DIR/config.env"
  export LH_TEST_MODE=1
}

teardown_project() {
  unset LH_DIR RUNS_DIR CONFIG_FILE TEST_LUMBERHACK_DIR
  export LUMBERHACK_DIR="$LUMBERHACK_REPO_DIR"
  [[ -n "${TEST_PROJECT_DIR:-}" ]] && rm -rf "$TEST_PROJECT_DIR"
}

create_mock_coding_agent() {
  _set_config_var "$CONFIG_FILE" "CODING_AGENT" "test_coding_agent"
  local wrapper_dir="${TEST_PROJECT_DIR}/mockbin"
  mkdir -p "$wrapper_dir"
  printf '%s' "$wrapper_dir"
}

create_run_fixture() {
  local run_id="$1"
  mkdir -p "$TEST_PROJECT_DIR/.lumberhack/runs/${run_id}"
  cat > "$TEST_PROJECT_DIR/.lumberhack/runs/${run_id}/meta.json" <<EOF
{"run_id": "${run_id}", "timestamp": "2024-01-01T00:00:00Z", "coding_agent": "test"}
EOF
}

seed_scan_artifacts() {
  local run_id="${1:-001}"
  local run_dir="$TEST_PROJECT_DIR/.lumberhack/runs/${run_id}"

  mkdir -p "${run_dir}/project-context"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project-context/analysis.md" "${run_dir}/project-context/analysis.md"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project-context/metadata.json" "${run_dir}/project-context/metadata.json"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" "${run_dir}/project_context.md"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/scan_metadata.json" "${run_dir}/scan_metadata.json"
}

create_dispatch_wrapper() {
  local name="$1"
  local wrapper_dir="${BATS_TEST_TMPDIR}/lumberhack-bin"
  local wrapper_path="${wrapper_dir}/${name}"

  mkdir -p "$wrapper_dir"
  cat > "$wrapper_path" <<EOF
#!/usr/bin/env bash
exec "$LUMBERHACK_DIR/lumberhack.sh" "\$@"
EOF
  chmod +x "$wrapper_path"
  printf '%s' "$wrapper_path"
}
