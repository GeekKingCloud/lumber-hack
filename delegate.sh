#!/usr/bin/env bash
# delegate.sh — Internal stage 3 contract: break project context into disciplines
#
# Invoked only by pipeline/lifecycle orchestration. Not a public CLI command.
# Internal invocation: bash delegate.sh [options]
#
# Options:
#   --run <id|latest>  Use a specific run instead of the latest run
#
# Options (Output):
#   --json             Output in JSON format
#   --quiet|-q         Suppress human-readable output
#   --help|-h          Show internal stage usage and exit
#
# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/helpers.sh"

# ── Parse flags ───────────────────────────────────────────────────────────────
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

# ── Resolve target run ────────────────────────────────────────────────────────
_use_run "${run_selector:-latest}"

# ── Verify prerequisites ──────────────────────────────────────────────────────
_pipeline_require_delegate_inputs

# ── Generate discipline briefs ────────────────────────────────────────────────
print_section "Delegating to disciplines"

retry_feedback=""
attempt=1
max_attempts=2
disciplines_json=""
agent_timeout="$(_pipeline_stage_timeout_seconds delegate)"

while (( attempt <= max_attempts )); do
  _verbose_logf 'Attempt %s/%s: requesting discipline breakdown' "$attempt" "$max_attempts"
  task_dir="$(_agent_task_next_dir "$RUN_DIR" "delegate")"
  request_file="${task_dir}/request.json"
  output_file="${task_dir}/output.json"
  prompt_file="${task_dir}/prompt.md"
  response_file="${task_dir}/response.txt"
  mkdir -p "$task_dir"

  jq -n \
    --arg run_id "$RUN_ID" \
    --arg run_dir "$RUN_DIR" \
    --arg project_context_file "${RUN_DIR}/project_context.md" \
    --arg development_plan_file "${RUN_DIR}/development_plan.md" \
    --arg delivery_target_file "${RUN_DIR}/delivery-target.json" \
    --arg execution_memory_file "${RUN_DIR}/execution_memory.md" \
    --arg retry_feedback "$retry_feedback" \
    --arg output_file "$output_file" '
    {
      task: "delegate",
      run_id: $run_id,
      run_dir: $run_dir,
      project_context_file: $project_context_file,
      development_plan_file: $development_plan_file,
      delivery_target_file: $delivery_target_file,
      execution_memory_file: $execution_memory_file,
      retry_feedback: $retry_feedback,
      output_file: $output_file
    }' > "$request_file"

  if _spinner_enabled; then
    _spinner_run "Analyzing disciplines..." _agent_task_run_json "delegate" "prompts/commands/DELEGATE.md" "$request_file" "$output_file" "$PROJECT_ROOT" "$agent_timeout" "delegate" "$prompt_file" "$response_file" ||
      _error "Delegation coding-agent task failed"
  else
    _agent_task_run_json "delegate" "prompts/commands/DELEGATE.md" "$request_file" "$output_file" "$PROJECT_ROOT" "$agent_timeout" "delegate" "$prompt_file" "$response_file"
  fi
  disciplines_json="$(cat "$output_file")"

  if ! echo "$disciplines_json" | jq -e . > /dev/null 2>&1; then
    retry_feedback="Return a raw JSON array only. The previous response was not valid JSON. First character must be '[' and last character must be ']'. Do not use markdown or code fences."
  elif ! _disciplines_validate_json "$disciplines_json"; then
    retry_feedback="Return a JSON array of objects using this exact shape: [{\"discipline\":\"Architecture\",\"context\":\"Concise discipline-specific epic brief here.\"}]. Do not return an array of strings. Every item must include discipline and context."
  else
    _verbose_logf 'Attempt %s/%s: discipline breakdown accepted' "$attempt" "$max_attempts"
    break
  fi

  if (( attempt == max_attempts )); then
    if ! echo "$disciplines_json" | jq -e . > /dev/null 2>&1; then
      _error "Invalid JSON response from coding agent"
    else
      _error "Delegate returned invalid discipline data"
    fi
  fi

  attempt=$((attempt + 1))
done
disciplines_json=$(_disciplines_normalize_json "$disciplines_json")

# Save to disciplines.json
echo "$disciplines_json" > "${RUN_DIR}/disciplines.json"

# Count disciplines
discipline_count=$(echo "$disciplines_json" | jq 'length')

# ── Update meta.json ──────────────────────────────────────────────────────────
tmp=$(mktemp)
jq --argjson count "$discipline_count" '.discipline_count = $count | .status = "delegation_complete"' "${RUN_DIR}/meta.json" > "$tmp" && mv "$tmp" "${RUN_DIR}/meta.json"
_write_execution_memory "$RUN_DIR"

# ── Output results ────────────────────────────────────────────────────────────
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
  _outf '\n  Assessment state: validated\n\n'
  _outf '  File: %s/disciplines.json\n\n' "$RUN_DIR"
  _outf '  Continue the lifecycle with: lumberhack resume %s\n\n' "$RUN_ID"
fi
