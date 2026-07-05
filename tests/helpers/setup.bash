#!/usr/bin/env bash
# tests/helpers/setup.bash — Shared bats test setup

# Root of the lumber-hack repo checkout. Individual tests run commands through a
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
# lumber-hack Ticket Manager Adapter: Test

This adapter is test-only and provides deterministic guidance for lumber-hack unit tests.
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

if [[ -n "${SCAN_PROMPT_LOG:-}" ]]; then
  printf '%s' "$prompt" > "$SCAN_PROMPT_LOG"
fi

if [[ -n "${TIMEOUT_DURATION_LOG:-}" && -n "${LUMBERHACK_ACTIVE_TIMEOUT_SECONDS:-}" ]]; then
  printf '%ss\n' "$LUMBERHACK_ACTIVE_TIMEOUT_SECONDS" > "$TIMEOUT_DURATION_LOG"
fi

if [[ "$prompt" == *"Task kind: scan"* ]]; then
  if [[ "$prompt" == *'"project_context": "# Project Context'* || "$prompt" == *'Output Contract'* ]]; then
    request_file=$(printf '%s\n' "$prompt" | sed -n 's/^- Request JSON: `\(.*\)`$/\1/p' | head -n 1)
    refs_json='[]'
    if [[ -n "$request_file" && -f "$request_file" ]]; then
      refs_json=$(jq '[.source_paths[]? | {label:"Test source", kind:(if test("\\.md$") then "document" else "other" end), summary:"Test source material", source_path:.}]' "$request_file")
    fi
    jq -n --argjson refs "$refs_json" '{
      ok: true,
      project_context: "# Project Context\n\n## Original Ask\n\nFuture-state concept is captured in development_plan.md by assess.\n\n## Scan Findings\n\n### Repo Classification\n\n- **Classification**: existing prototype\n- **Evidence**: Test coding-agent scan inspected the working tree.\n- **Planning Implication**: Treat existing implementation and missing foundations as planning input.\n\n### Repository Snapshot\n\n- **Files scanned**: test\n\n## Current State Notes\n\nNo additional user context provided yet.\n\n## Constraints\n\n- Timeline / milestone: not provided\n- Team / ownership: not provided\n- Integration / compliance notes: not provided\n- Non-goals / out of scope: not provided\n\n## Planning Notes\n\nAdd details the repository scan cannot infer, such as delivery intent, rollout constraints, domain assumptions, or how aggressively existing code may be replaced.\n",
      metadata: {
        classification: "existing prototype",
        evidence: ["Test coding-agent scan inspected the working tree."],
        key_files: ["test"],
        missing_foundations: [],
        constraints: [],
        verification_commands: []
      },
      summary: "Test coding-agent scan inspected the working tree.",
      references: $refs
    }' > "$output_file"
    exit 0
  fi
  cat > "$output_file" <<'SCAN'
### Repo Classification

- **Classification**: existing prototype
- **Evidence**: Test coding-agent scan inspected the working tree.
- **Planning Implication**: Treat existing implementation and missing foundations as planning input.

### Repository Snapshot

- **Files scanned**: test
SCAN
  exit 0
fi

if [[ "$prompt" == *"Task kind: source_resolve"* ]]; then
  request_file=$(printf '%s\n' "$prompt" | sed -n 's/^- Request JSON: `\(.*\)`$/\1/p' | head -n 1)
  resolved_path=""
  if [[ -n "$request_file" && -f "$request_file" ]]; then
    resolved_path=$(jq -r '
      .candidate_paths[]
      | select(test("concept|design|asset|current|architecture"; "i"))
    ' "$request_file" | head -n 1)
  fi
  if [[ -n "$resolved_path" ]]; then
    jq -n --arg path "$resolved_path" '{
      ok: true,
      resolved_paths: [$path],
      ignored_hints: [],
      message: "Resolved by the test coding-agent adapter."
    }' > "$output_file"
  else
    jq -n '{
      ok: true,
      resolved_paths: [],
      ignored_hints: ["unresolved"],
      message: "No matching test fixture path."
    }' > "$output_file"
  fi
  exit 0
fi

if [[ "$prompt" == *"Task kind: delegate"* ]]; then
  count_file="${DELEGATE_CALL_COUNT_FILE:-}"
  if [[ -n "$count_file" ]]; then
    count="$(cat "$count_file" 2>/dev/null || printf '0')"
    count="$((count + 1))"
    printf '%s\n' "$count" > "$count_file"
    if [[ "${DELEGATE_FIRST_BAD_SCHEMA:-0}" == "1" && "$count" -eq 1 ]]; then
      printf '["Architecture","Core","Frontend"]\n' > "$output_file"
      exit 0
    fi
  fi
  if [[ "${DELEGATE_MINIMAL:-0}" == "1" ]]; then
    cat "$LUMBERHACK_DIR/tests/fixtures/ai_responses/disciplines-minimal.json" > "$output_file"
  else
    cat "$LUMBERHACK_DIR/tests/fixtures/ai_responses/disciplines.json" > "$output_file"
  fi
  exit 0
fi
if [[ "$prompt" == *"Task kind: assess_generation"* ]]; then
  if [[ "${RUN_ASSESS_INITIAL_NEEDS_DECISION:-0}" == "1" || "${ASSESS_INITIAL_NEEDS_DECISION:-0}" == "1" ]]; then
    cat > "$output_file" <<'ASSESS_NEEDS_DECISION'
## Risks & Unknowns

- The coding agent did not validate and did not return parseable questions.
ASSESS_NEEDS_DECISION
    exit 0
  fi
  cat "$LUMBERHACK_DIR/tests/fixtures/assessment_iterations/assessment/assessment-initial.md" > "$output_file"
  exit 0
fi

if [[ "$prompt" == *"Task kind: assess_validation"* ]]; then
  request_file=$(printf '%s\n' "$prompt" | sed -n 's/^- Request JSON: `\(.*\)`$/\1/p' | head -n 1)
  run_dir=""
  if [[ -n "$request_file" && -f "$request_file" ]]; then
    run_dir=$(jq -r '.run_dir' "$request_file")
  fi
  [[ -n "$run_dir" ]] || run_dir=".lumber-hack/runs/001"
  validation_count_file="${run_dir}/.assessment-validation-count"
  validation_count="$(cat "$validation_count_file" 2>/dev/null || printf '0')"
  validation_count="$((validation_count + 1))"
  printf '%s' "$validation_count" > "$validation_count_file"

  if [[ "${ASSESS_VALIDATION_NOT_VALIDATED_PROSE:-0}" == "1" ]]; then
    cat > "$output_file" <<'ASSESS_NOT_VALIDATED'
## Risks & Unknowns

- This is not validated yet because the first runnable workflow is unclear.
ASSESS_NOT_VALIDATED
    exit 0
  fi
  if [[ "${RUN_ASSESS_BUDGET_FOLLOWUP:-0}" == "1" || "$validation_count" -le "${ASSESS_VALIDATION_FOLLOWUPS_BEFORE_VALIDATED:-0}" ]]; then
    cat "$LUMBERHACK_DIR/tests/fixtures/assessment_iterations/assessment/assessment-update-1.md" > "$output_file"
    exit 0
  fi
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
  exit 0
fi
if [[ "$prompt" == *"Task kind: assess_assume"* ]]; then
  printf '%s\n' "$prompt" | awk '
    /^### Q[0-9]+$/ {
      q=$0
      sub(/^### Q/, "", q)
      print q
    }
  ' | jq -Rn '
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

if [[ "$prompt" == *"Task kind: assess_research_context"* ]]; then
  jq -n '{
    ok: true,
    summary_markdown: "# Named-Reference Research Context\n\n- Test research context for assessment.",
    references: [{"source_path":"https://example.test/research","summary":"Test research source"}]
  }' > "$output_file"
  exit 0
fi

if [[ "$prompt" == *"Task kind: assess_source_context"* ]]; then
  request_file=$(printf '%s\n' "$prompt" | sed -n 's/^- Request JSON: `\(.*\)`$/\1/p' | head -n 1)
  refs_json='[]'
  if [[ -n "$request_file" && -f "$request_file" ]]; then
    refs_json=$(jq '[.source_paths[]? | {label:"Test future-state source", kind:"document", summary:"Test future-state material", source_path:.}]' "$request_file")
  fi
  jq -n --argjson refs "$refs_json" '{
    ok: true,
    summary_markdown: "# Future-State Source Material\n\n- Test future-state material for assessment.",
    references: $refs
  }' > "$output_file"
  exit 0
fi

if [[ "$prompt" == *"Task kind: slice"* ]]; then
  request_file=$(printf '%s\n' "$prompt" | sed -n 's/^- Request JSON: `\(.*\)`$/\1/p' | head -n 1)
  discipline=$(jq -r '.discipline' "$request_file")
  case "$discipline" in
    Architecture|Core)
      jq -nc \
        --arg discipline "$discipline" \
        --argjson slices "$(jq -c --arg discipline "$discipline" 'map(select(.discipline == $discipline))' "$LUMBERHACK_DIR/tests/fixtures/ai_responses/slices.json")" \
        '{slices: $slices, flags: []}' > "$output_file"
      ;;
    Frontend)
      if [[ "${SLICE_INVALID_FLAGS:-0}" == "1" ]]; then
        jq -nc \
          --argjson slices "$(jq -c 'map(select(.discipline == "Frontend"))' "$LUMBERHACK_DIR/tests/fixtures/ai_responses/slices.json")" \
          '{slices: $slices, flags: [{slice: "Wire Preview and Export Controls", kind: "scope_risk", summary: ""}]}' > "$output_file"
      else
        jq -nc \
          --argjson slices "$(jq -c 'map(select(.discipline == "Frontend"))' "$LUMBERHACK_DIR/tests/fixtures/ai_responses/slices.json")" \
          '{slices: $slices, flags: [{slice: "Wire Preview and Export Controls", kind: "scope_risk", summary: "Slice mixes preview and export workflow ownership", details: "Keep preview/playback ownership separate from export/render ownership so downstream tickets stay narrow and avoid overlap."}]}' > "$output_file"
      fi
      ;;
    *)
      printf 'unsupported test slice discipline: %s\n' "$discipline" >&2
      exit 1
      ;;
  esac
  exit 0
fi
if [[ "$prompt" == *"Task kind: slice_repair"* ]]; then
  raw_response=$(printf '%s\n' "$prompt" | awk '
    /^## Raw Response To Repair$/ {
      capture=1
      next
    }
    capture {
      print
    }
  ')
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
  run_id=$(printf '%s' "$prompt" | awk -F': ' '/^- Run ID: /{print $2; exit}')
  cat > "$output_file" <<REPORT
# lumber-hack Check Report

- Run: ${run_id}
- Status: diagnosed
- Summary: test coding-agent check report created.
- Next: use the recommended command from deterministic check JSON.
REPORT
  exit 0
fi

if [[ "$prompt" == *"Task kind: check_fix"* ]]; then
  run_id=$(printf '%s' "$prompt" | awk -F': ' '/^- Run ID: /{print $2; exit}')
  cat > "$output_file" <<REPORT
# lumber-hack Check Fix

- Run: ${run_id}
- Status: attempted
- Summary: test coding-agent fix path executed.
- Next: rerun lumberhack check ${run_id}.
REPORT
  exit 0
fi

if [[ "$prompt" == *"Task kind: ticket"* ]]; then
  request_file=$(printf '%s\n' "$prompt" | sed -n 's/^- Request JSON: `\(.*\)`$/\1/p' | head -n 1)
  slice_name=$(jq -r '.slice.slice' "$request_file")
  discipline=$(jq -r '.slice.discipline' "$request_file")
  expected_id=$(jq -r '.starting_id' "$request_file")

  if [[ "${TICKET_WEAK_DISCIPLINE:-0}" == "1" && "$slice_name" == "Bootstrap Windows Desktop Shell" ]]; then
    jq -nc --argjson id "$expected_id" '{ticket:{id:$id,title:"Bootstrap Windows Desktop Shell",description:"## Project Context\nLocal MVP.\n\n## Ticket Context\nCreate the shell.\n\n## Acceptance Criteria\n- A shell exists.",disciplines:["Platform"],type:"Feature",size:"M",priority:"P1",dependencies:[]},flags:[]}' > "$output_file"
    exit 0
  fi

  if [[ "${TICKET_WEAK_DESCRIPTION:-0}" == "1" && "$slice_name" == "Bootstrap Windows Desktop Shell" ]]; then
    jq -nc --argjson id "$expected_id" '{ticket:{id:$id,title:"Bootstrap Windows Desktop Shell",description:"## Project Context\nTrackShift local MVP.\n\n## Ticket Context\nSet up desktop shell.\n\n## Acceptance Criteria\n- The shell is runnable.\n\n## Local Verification\n- TBD",disciplines:["Architecture"],type:"Task",size:"M",priority:"P1",dependencies:[]},flags:[]}' > "$output_file"
    exit 0
  fi

  if [[ "${TICKET_UNIFORM_QUEUE:-0}" == "1" ]]; then
    jq -nc \
      --argjson id "$expected_id" \
      --arg discipline "$discipline" \
      --arg slice "$slice_name" \
      '{ticket:{id:$id,title:("Implement " + $slice),description:"## Project Context\nLocal MVP.\n\n## Ticket Context\nOwn the selected slice.\n\n## Acceptance Criteria\n- The slice is implemented.\n\n## Local Verification\n- Verify the slice locally.",disciplines:[$discipline],type:"Feature",size:"M",priority:"P1",dependencies:[]},flags:[]}' > "$output_file"
    exit 0
  fi

  jq -c --arg title "$slice_name" --argjson id "$expected_id" '{ticket: ((.[] | select(.title == $title)) | .id = $id), flags: []}' "$LUMBERHACK_DIR/tests/fixtures/ai_responses/tickets.json" > "$output_file"
  exit 0
fi
if [[ "$prompt" == *"Task kind: realign"* ]]; then
  run_dir=$(printf '%s' "$prompt" | awk '/^## Run Directory$/{getline; getline; print; exit}' | tr -d '`')
  if [[ -n "${REALIGN_CWD_LOG:-}" ]]; then
    printf '%s\n' "$cwd" > "$REALIGN_CWD_LOG"
  fi
  draft_file="${run_dir}/unapproved_tickets.json"
  approved_file="${LUMBERHACK_DIR}/tests/fixtures/ai_responses/tickets-approved.json"
  needs_patch=0
  if [[ ! -f "$draft_file" ]]; then
    printf 'missing draft queue: %s\n' "$draft_file" >&2
    exit 1
  fi

  if [[ "${REALIGN_WEAK_PATCH:-0}" == "1" ]]; then
    if [[ ! -f "$approved_file" ]]; then
      printf 'missing approved queue fixture: %s\n' "$approved_file" >&2
      exit 1
    fi
    cp "$approved_file" "${run_dir}/tickets.json"
    printf '# Realign\n\n- Updated tickets.json: yes\n' > "$output_file"
    exit 0
  fi

  if [[ "${REALIGN_DEPENDENCY_ORDER_PATCH:-0}" == "1" ]]; then
    cat > "$run_dir/tickets.json" <<'JSON'
[
  {
    "id": 1,
    "title": "Bootstrap Runnable App Shell",
    "description": "## Project Context\nTrackShift proof of concept.\n\n## Ticket Context\nCreate the runnable shell before preview work begins.\n\n## Acceptance Criteria\n- The shell ticket is valid and independently actionable.\n- Downstream tickets can depend on this shell foundation.\n\n## Local Verification\n- Run the shell smoke check.",
    "disciplines": ["Architecture"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": []
  },
  {
    "id": 2,
    "title": "Implement Preview Playback Pipeline",
    "description": "## Project Context\nTrackShift needs a preview path.\n\n## Ticket Context\nImplement the preview playback pipeline after the shell exists.\n\n## Acceptance Criteria\n- Preview playback can be triggered locally.\n- The preview pipeline exposes state needed by playback controls.\n\n## Local Verification\n- Open the preview and confirm playback works.",
    "disciplines": ["Core"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": [1]
  },
  {
    "id": 3,
    "title": "Create Playback Controls",
    "description": "## Project Context\nTrackShift users need controls for the preview path.\n\n## Ticket Context\nCreate playback controls after the preview pipeline exists.\n\n## Acceptance Criteria\n- Playback controls can start and stop preview behavior.\n- Controls reflect the current preview state.\n\n## Local Verification\n- Use the controls against the preview pipeline locally.",
    "disciplines": ["Frontend"],
    "type": "Feature",
    "size": "S",
    "priority": "P1",
    "dependencies": [2]
  }
]
JSON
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
      printf 'retry patch fixture intentionally withheld final queue on attempt %s\n' "$attempt" >&2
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

    if [[ -f "$approved_file" ]]; then
      cp "$approved_file" "${run_dir}/tickets.json"
    else
      printf 'missing approved queue fixture: %s\n' "$approved_file" >&2
      exit 1
    fi
  fi

  {
    printf '# Realign\n\n'
    printf -- '- Updated tickets.json: yes\n'
    printf -- '- Approval mode: %s\n' "$([[ "$needs_patch" == "1" ]] && printf patched || printf approved_unchanged)"
    printf -- '- Changes made: %s\n' "$([[ "$needs_patch" == "1" ]] && printf 'applied minimal queue repairs.' || printf 'approved queue from fixture.')"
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

setup_test_lh_install() {
  TEST_LH_INSTALL_DIR="$TEST_PROJECT_DIR/lumber-hack-test-install"
  mkdir -p "$TEST_LH_INSTALL_DIR"

  find "$LUMBERHACK_REPO_DIR" -maxdepth 1 -type f \( -name '*.sh' -o -name 'VERSION' \) -exec cp {} "$TEST_LH_INSTALL_DIR/" \;
  chmod +x "$TEST_LH_INSTALL_DIR"/*.sh
  cp -R "$LUMBERHACK_REPO_DIR/funcs" "$TEST_LH_INSTALL_DIR/"
  cp -R "$LUMBERHACK_REPO_DIR/prompts" "$TEST_LH_INSTALL_DIR/"
  mkdir -p "$TEST_LH_INSTALL_DIR/tests"
  cp -R "$LUMBERHACK_REPO_DIR/tests/fixtures" "$TEST_LH_INSTALL_DIR/tests/"

  copy_adapter_tree_without_test_only_entries "$LUMBERHACK_REPO_DIR/adapters/coding_agents" "$TEST_LH_INSTALL_DIR/adapters/coding_agents"
  copy_adapter_tree_without_test_only_entries "$LUMBERHACK_REPO_DIR/adapters/ticket_managers" "$TEST_LH_INSTALL_DIR/adapters/ticket_managers"
  write_test_coding_agent_adapter "$TEST_LH_INSTALL_DIR"
  write_test_ticket_manager_adapter "$TEST_LH_INSTALL_DIR"

  export TEST_LH_INSTALL_DIR
  export LUMBERHACK_DIR="$TEST_LH_INSTALL_DIR"
}

# Create a temp project dir with a minimal .lumber-hack/ for each test
setup_project() {
  TEST_PROJECT_DIR="$(mktemp -d)"
  setup_test_lh_install
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/runs"
  cp "$LUMBERHACK_DIR/tests/fixtures/config.env" \
     "$TEST_PROJECT_DIR/.lumber-hack/config.env"

  # Initialize test project paths for helper-level tests.
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/runtime/processes"
  export LH_DIR="$TEST_PROJECT_DIR/.lumber-hack"
  export RUNS_DIR="$LH_DIR/runs"
  export CONFIG_FILE="$LH_DIR/config.env"
  export LH_TEST_MODE=1
}

teardown_project() {
  unset LH_DIR RUNS_DIR CONFIG_FILE TEST_LH_INSTALL_DIR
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
  mkdir -p "$TEST_PROJECT_DIR/.lumber-hack/runs/${run_id}"
  cat > "$TEST_PROJECT_DIR/.lumber-hack/runs/${run_id}/meta.json" <<EOF
{"run_id": "${run_id}", "timestamp": "2024-01-01T00:00:00Z"}
EOF
}

create_dispatch_wrapper() {
  local name="$1"
  local wrapper_dir="${BATS_TEST_TMPDIR}/lumber-hack-bin"
  local wrapper_path="${wrapper_dir}/${name}"

  mkdir -p "$wrapper_dir"
  cat > "$wrapper_path" <<EOF
#!/usr/bin/env bash
exec "$LUMBERHACK_DIR/lumber-hack.sh" "\$@"
EOF
  chmod +x "$wrapper_path"
  printf '%s' "$wrapper_path"
}
