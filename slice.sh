#!/usr/bin/env bash
# slice.sh — Internal stage 4 contract: expand discipline briefs into ticket-sized slices
#
# Invoked only by pipeline/lifecycle orchestration. Not a public CLI command.
# Internal invocation: bash slice.sh [options]
#
# Options:
#   --run <id|latest>   Use a specific run instead of the latest run
#   --discipline <name> Process only the matching discipline and append results
#
# Options (Output):
#   --json              Output in JSON format
#   --quiet|-q          Suppress human-readable output
#   --help|-h           Show internal stage usage and exit

# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/helpers.sh"

_slice_try_agent_repair() {
  local run_dir="$1"
  local discipline="$2"
  local raw_response="$3"
  local contract_issues="$4"
  local attempt="$5"
  local repair_prompt=""
  local repair_response=""
  local repaired_json=""
  local repaired_issues=""
  local discipline_slug=""
  local repair_timeout=""

  _coding_agent_is_available || return 1
  [[ -n "${raw_response//[[:space:]]/}" ]] || return 1

  discipline_slug=$(_discipline_slug "$discipline")
  repair_timeout="$(_pipeline_stage_timeout_seconds slice)"
  repair_prompt=$(_build_slice_repair_prompt "$discipline" "$raw_response" "$contract_issues")
  repair_response=$(_coding_agent_run "inspect" "$PWD" "$repair_prompt" "$repair_timeout" "slice") || return 1

  if ! repaired_json=$(_extract_json "$repair_response" 2>/dev/null); then
    repaired_json="$repair_response"
  fi

  repaired_issues=$(_slice_result_contract_issues "$repaired_json" "$discipline")
  if [[ -n "$repaired_issues" ]]; then
    _SLICE_LAST_REPAIR_ISSUES="$repaired_issues"
    return 1
  fi

  printf '%s' "$repaired_json"
}

_slice_salvage_result_without_flags() {
  local result_json="$1"
  local discipline="$2"
  local slices_json=""

  _tickets_validate_json "$result_json" || return 1
  [[ "$(printf '%s' "$result_json" | jq -r 'type')" == "object" ]] || return 1
  printf '%s' "$result_json" | jq -e '(.slices | type == "array") and (.flags | type == "array")' > /dev/null 2>&1 || return 1

  slices_json=$(printf '%s' "$result_json" | jq -c '.slices')
  _slices_validate_json "$slices_json" || return 1
  printf '%s' "$slices_json" | jq -e --arg discipline "$discipline" 'all(.[]; .discipline == $discipline)' > /dev/null 2>&1 || return 1

  printf '%s' "$result_json" | jq -c '{slices: .slices, flags: []}'
}

run_selector=""
discipline_filter=""
json=0
quiet=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h) _show_help "${BASH_SOURCE[0]}"; exit 0 ;;
    --run)
      [[ $# -lt 2 ]] && _error "--run requires a value (latest or 3-digit run ID)"
      run_selector="$2"
      shift 2 ;;
    --discipline)
      [[ $# -lt 2 ]] && _error "--discipline requires a discipline name"
      discipline_filter="$2"
      shift 2 ;;
    --quiet|-q)
      quiet=1
      shift ;;
    --json)
      json=1
      shift ;;
    -j)
      _error "unknown option for slice: $1" ;;
    -*)
      _error "unknown option for slice: $1" ;;
    *)
      _error "unexpected argument for slice: $1" ;;
  esac
done

_setup
_configure_output_mode "$quiet" "$json"
_acquire_project_command_lock "slice"

_use_run "${run_selector:-latest}"
_pipeline_require_slice_inputs

print_section "Slicing work"

disciplines_json=$(cat "${RUN_DIR}/disciplines.json")
disciplines_to_process_json="$disciplines_json"
retry_feedback=""
slices_json="[]"
slice_flag_groups="[]"
slice_flags_json_file="${RUN_DIR}/slice-flags.json"
slice_flags_file="${RUN_DIR}/slice-flags.md"

if [[ -f "${RUN_DIR}/slices.json" ]]; then
  slices_json=$(cat "${RUN_DIR}/slices.json")
fi

if [[ -f "$slice_flags_json_file" ]]; then
  slice_flag_groups=$(cat "$slice_flags_json_file")
fi

if [[ -n "$discipline_filter" ]]; then
  disciplines_to_process_json=$(
    jq -c --arg discipline "$discipline_filter" '
      map(select(.discipline == $discipline))
    ' <<<"$disciplines_json"
  )

  if [[ "$(printf '%s' "$disciplines_to_process_json" | jq 'length')" -eq 0 ]]; then
    _error "Discipline '${discipline_filter}' not found in disciplines.json"
  fi
fi

while IFS= read -r discipline_entry; do
  [[ -z "$discipline_entry" ]] && continue

  discipline=$(printf '%s' "$discipline_entry" | _jq_text '.discipline')
  discipline_context=$(printf '%s' "$discipline_entry" | _jq_text '.context')
  attempt=1
  max_attempts=2
  retry_feedback=""
  discipline_result='{"slices":[],"flags":[]}'
  _SLICE_LAST_REPAIR_ISSUES=""

  _verbose_logf 'Processing %s slices' "$discipline"

  while (( attempt <= max_attempts )); do
    _verbose_logf 'Attempt %s/%s for %s' "$attempt" "$max_attempts" "$discipline"
    discipline_slug=$(_discipline_slug "$discipline")
    task_dir="$(_agent_task_next_dir "$RUN_DIR" "slice-${discipline_slug}")"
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
      --arg discipline "$discipline" \
      --arg discipline_context "$discipline_context" \
      --arg retry_feedback "$retry_feedback" \
      --arg output_file "$output_file" \
      --argjson existing_slices "$slices_json" '
      {
        task: "slice",
        run_id: $run_id,
        run_dir: $run_dir,
        project_context_file: $project_context_file,
        development_plan_file: $development_plan_file,
        delivery_target_file: $delivery_target_file,
        execution_memory_file: $execution_memory_file,
        discipline: $discipline,
        discipline_context: $discipline_context,
        existing_slices: $existing_slices,
        retry_feedback: $retry_feedback,
        output_file: $output_file
      }' > "$request_file"

    _agent_task_run_json "slice" "prompts/commands/SLICE.md" "$request_file" "$output_file" "$PROJECT_ROOT" "$(_pipeline_stage_timeout_seconds slice)" "slice" "$prompt_file" "$response_file"
    agent_response="$(cat "$response_file")"
    discipline_result="$(cat "$output_file")"
    contract_issues=$(_slice_result_contract_issues "$discipline_result" "$discipline")
    if [[ -z "$contract_issues" ]]; then
      break
    fi


    if repaired_result=$(_slice_try_agent_repair "$RUN_DIR" "$discipline" "$agent_response" "$contract_issues" "$attempt"); then
      discipline_result="$repaired_result"
      break
    fi

    if salvaged_result=$(_slice_salvage_result_without_flags "$discipline_result" "$discipline"); then
      discipline_result="$salvaged_result"
      break
    fi

    if (( attempt == max_attempts )); then
      latest_issues="${_SLICE_LAST_REPAIR_ISSUES:-$contract_issues}"
      _error "Slice failed for ${discipline}: ${latest_issues//$'\n'/ } Artifacts: ${task_dir}"
    fi

    retry_feedback="$contract_issues"
    if [[ "$contract_issues" == *"not valid JSON"* ]]; then
      retry_feedback+=$'\nReturn only a JSON object with top-level `slices` and `flags` arrays.'
    fi
    attempt=$((attempt + 1))
  done

  discipline_slices=$(printf '%s' "$discipline_result" | jq -c '.slices')
  discipline_slices=$(_slices_normalize_json "$discipline_slices")
  discipline_flags=$(printf '%s' "$discipline_result" | jq -c '.flags')
  discipline_flag_groups=$(_slice_flag_groups_from_result "$discipline" "$discipline_slices" "$discipline_flags")
  _outf '  Finished %s: %s slice(s), %s flag(s)\n' \
    "$discipline" \
    "$(printf '%s' "$discipline_slices" | jq 'length')" \
    "$(printf '%s' "$discipline_flags" | jq 'length')"

  slices_json=$(_tickets_merge_arrays "$slices_json" "$discipline_slices")
  slice_flag_groups=$(_grouped_flags_merge "$slice_flag_groups" "$discipline_flag_groups")
done < <(printf '%s' "$disciplines_to_process_json" | jq -c '.[]')

slices_json=$(_slices_normalize_json "$slices_json")
echo "$slices_json" > "${RUN_DIR}/slices.json"
deterministic_flag_groups=$(_slice_flag_groups_for_json "$slices_json")
slice_flag_groups=$(_grouped_flags_merge "$slice_flag_groups" "$deterministic_flag_groups")

group_issues=$(_grouped_flags_contract_issues "$slice_flag_groups")
if [[ -n "$group_issues" ]]; then
  _error "Slice produced invalid grouped flags: ${group_issues//$'\n'/ }"
fi

printf '%s\n' "$slice_flag_groups" > "$slice_flags_json_file"
_render_slice_grouped_flags_markdown "$slice_flag_groups" "$slice_flags_file"

slice_count=$(echo "$slices_json" | jq 'length')

tmp=$(mktemp)
jq --argjson count "$slice_count" '.slice_count = $count | .status = "slice_complete"' "${RUN_DIR}/meta.json" > "$tmp" && mv "$tmp" "${RUN_DIR}/meta.json"
_write_execution_memory "$RUN_DIR"

if [[ "$json" == "1" ]]; then
  cat <<EOF
{
  "run_id": "$RUN_ID",
  "slices": $slices_json,
  "count": $slice_count,
  "file": "${RUN_DIR}/slices.json",
  "slice_flags_json": "${slice_flags_json_file}",
  "slice_flags": "${slice_flags_file}",
  "execution_memory_file": "${RUN_DIR}/execution_memory.md",
  "next": "ticket"
}
EOF
else
  print_section "Slice complete"
  _outf '  Run ID: %s\n' "$RUN_ID"
  _outf '  Slices created: %s\n\n' "$slice_count"
  _outf '  File: %s/slices.json\n\n' "$RUN_DIR"
  _outf '  Flags JSON: %s/slice-flags.json\n\n' "$RUN_DIR"
  _outf '  Flags: %s/slice-flags.md\n\n' "$RUN_DIR"
  _outf '  Continue the lifecycle with: lumberhack resume %s\n\n' "$RUN_ID"
fi

exit 0
