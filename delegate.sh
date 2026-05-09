#!/usr/bin/env bash
# delegate.sh — Step 2: Break project into disciplines
#
# Usage:
#   lumberhack delegate [options]
#
# Options:
#   --run <id|latest>  Use a specific run instead of the latest run
#   --json     Output in JSON format
#
# -- Setup ---------------------------------------------------------------------
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/helpers.sh"

# -- Parse flags ---------------------------------------------------------------
run_selector=""
json=0
quiet=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h) _show_help "${BASH_SOURCE[0]}"; exit 0 ;;
    --force)
      _error "unknown option for delegate: $1" ;;
    --quiet|-q)
      quiet=1
      shift ;;
    --json)
      json=1
      shift ;;
    -j)
      _error "unknown option for delegate: $1" ;;
    --run)
      [[ $# -lt 2 ]] && _error "--run requires a value (latest or 3-digit run ID)"
      run_selector="$2"
      shift 2 ;;
    -*)
      _error "unknown option for delegate: $1" ;;
    *)
      _error "unexpected argument for delegate: $1" ;;
  esac
done

_setup
_configure_output_mode "$quiet" "$json"
_acquire_project_command_lock "delegate"

# -- Resolve target run --------------------------------------------------------
_use_run "${run_selector:-latest}"

# -- Verify prerequisites ------------------------------------------------------
_pipeline_require_delegate_inputs

# -- Prepare coding-agent task -------------------------------------------------
print_section "Delegating to disciplines"

retry_feedback=""
attempt=1
max_attempts=2
disciplines_json=""
agent_response=""

while (( attempt <= max_attempts )); do
  _outf '  Attempt %s/%s: requesting discipline breakdown\n' "$attempt" "$max_attempts"
  agent_prompt=$(_build_delegate_agent_prompt "$RUN_DIR" "$retry_feedback")

  if [[ "$quiet" == "1" ]]; then
    _spinner_start "Analyzing disciplines..."
    agent_response=$(_coding_agent_run "inspect" "$PROJECT_ROOT" "$agent_prompt" "$PIPELINE_TIMEOUT_DELEGATE" "delegate")
    _spinner_stop
  else
    agent_response=$(_coding_agent_run "inspect" "$PROJECT_ROOT" "$agent_prompt" "$PIPELINE_TIMEOUT_DELEGATE" "delegate")
  fi

  if ! disciplines_json=$(_json_extract "$agent_response" 2>/dev/null); then
    _debug "Failed to extract JSON, trying raw response"
    disciplines_json="$agent_response"
  fi

  if ! echo "$disciplines_json" | jq -e . > /dev/null 2>&1; then
    retry_feedback="Return a raw JSON array only. The previous response was not valid JSON. First character must be '[' and last character must be ']'. Do not use markdown or code fences."
  elif ! _disciplines_validate_json "$disciplines_json"; then
    retry_feedback="Return a JSON array of objects using this exact shape: [{\"discipline\":\"Architecture\",\"context\":\"Concise discipline-specific epic brief here.\"}]. Do not return an array of strings. Every item must include discipline and context."
  else
    _outf '  Attempt %s/%s: discipline breakdown accepted\n' "$attempt" "$max_attempts"
    break
  fi

  if (( attempt == max_attempts )); then
    if ! echo "$disciplines_json" | jq -e . > /dev/null 2>&1; then
      _error "Invalid JSON response from coding agent"
    else
      _error "Delegate returned invalid discipline data"
    fi
    _error "Response: ${agent_response:0:500}"
    exit 1
  fi

  attempt=$((attempt + 1))
done

disciplines_json=$(_disciplines_normalize_json "$disciplines_json")

# Save to disciplines.json
echo "$disciplines_json" > "${RUN_DIR}/disciplines.json"

# Count disciplines
discipline_count=$(echo "$disciplines_json" | jq 'length')

# -- Update meta.json ----------------------------------------------------------
tmp=$(mktemp)
jq --argjson count "$discipline_count" '.discipline_count = $count | .status = "delegation_complete"' "${RUN_DIR}/meta.json" > "$tmp" && mv "$tmp" "${RUN_DIR}/meta.json"
_write_execution_memory "$RUN_DIR"

# -- Output results ------------------------------------------------------------
if [[ "$json" == "1" ]]; then
  cat <<EOF
{
  "run_id": "$RUN_ID",
  "disciplines": $disciplines_json,
  "count": $discipline_count,
  "file": "${RUN_DIR}/disciplines.json",
  "execution_memory_file": "${RUN_DIR}/execution_memory.md",
  "next": "slice"
}
EOF
else
  print_section "Delegation complete"
  _outf '  Run ID: %s\n' "$RUN_ID"
  _outf '  Disciplines identified: %s\n' "$discipline_count"
  _outf '\n  Assessment states "validated" and "max_iteration_reached" both allow delegation.\n\n'
  _outf '  File: %s/disciplines.json\n\n' "$RUN_DIR"
  _outf '  Next step: lumberhack slice\n\n'
fi
