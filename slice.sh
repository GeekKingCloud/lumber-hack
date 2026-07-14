#!/usr/bin/env bash
# slice.sh — Internal stage 4 contract: expand discipline briefs into ticket-sized slices
#
# Invoked only by pipeline/lifecycle orchestration. Not a public CLI command.
# Internal invocation: bash slice.sh [options]
#
# Options:
#   --run <id|latest>   Use a specific run instead of the latest run
#   --discipline <name> Process only the matching discipline and append results
#   --finalize          Link all candidate slices into the canonical dependency graph
#
# Options (Output):
#   --json|-j           Output in JSON format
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

_slice_candidate_state_load() {
  local state_file="$1"
  local state_json=""
  local state_slices_file=""
  local state_flags_file=""

  [[ -f "$state_file" ]] || return 1
  jq -e '
    .schema_version == 1
    and (.slices | type) == "array"
    and (.flags | type) == "array"
  ' "$state_file" > /dev/null 2>&1 || return 1
  state_json=$(cat "$state_file")
  state_slices_file=$(mktemp) || return 1
  state_flags_file=$(mktemp) || { rm -f "$state_slices_file"; return 1; }
  printf '%s' "$state_json" | jq '.slices' > "$state_slices_file"
  printf '%s' "$state_json" | jq '.flags' > "$state_flags_file"
  _slices_validate_json "$(cat "$state_slices_file")" || { rm -f "$state_slices_file" "$state_flags_file"; return 1; }
  [[ -z "$(_grouped_flags_contract_issues "$(cat "$state_flags_file")")" ]] || { rm -f "$state_slices_file" "$state_flags_file"; return 1; }
  jq -ne --slurpfile slices "$state_slices_file" --slurpfile flags "$state_flags_file" '
    ([ $slices[0][] | [.discipline, .slice] ] | sort)
    == ([ $flags[0][] | [.discipline, .slice] ] | sort)
  ' > /dev/null 2>&1 || { rm -f "$state_slices_file" "$state_flags_file"; return 1; }
  rm -f "$state_slices_file" "$state_flags_file"
  printf '%s\n' "$state_json"
}

_slice_publish_candidate_state() {
  local state_file="$1"
  local candidates_file="$2"
  local candidate_flags_file="$3"
  local candidates_json="$4"
  local flags_json="$5"
  local candidates_tmp=""
  local flags_tmp=""
  local state_tmp=""
  local projection_tmp=""

  candidates_tmp=$(mktemp) || return 1
  flags_tmp=$(mktemp) || { rm -f "$candidates_tmp"; return 1; }
  printf '%s\n' "$candidates_json" > "$candidates_tmp"
  printf '%s\n' "$flags_json" > "$flags_tmp"
  state_tmp=$(mktemp "${RUN_DIR}/.slice-candidate-state.XXXXXX") || { rm -f "$candidates_tmp" "$flags_tmp"; return 1; }
  jq -n --slurpfile slices "$candidates_tmp" --slurpfile flags "$flags_tmp" \
    '{schema_version:1,slices:$slices[0],flags:$flags[0]}' > "$state_tmp"
  mv "$state_tmp" "$state_file"
  rm -f "$candidates_tmp" "$flags_tmp"

  projection_tmp=$(mktemp "${RUN_DIR}/.slice-candidates.XXXXXX")
  jq '.slices' "$state_file" > "$projection_tmp" && mv "$projection_tmp" "$candidates_file"
  projection_tmp=$(mktemp "${RUN_DIR}/.slice-candidate-flags.XXXXXX")
  jq '.flags' "$state_file" > "$projection_tmp" && mv "$projection_tmp" "$candidate_flags_file"
}

_slice_refresh_execution_memory_snapshot() {
  local snapshot_file="${RUN_DIR}/slice-graph-execution-memory.md"
  local tmp=""

  tmp=$(mktemp "${RUN_DIR}/.slice-graph-execution-memory.XXXXXX")
  if [[ -f "${RUN_DIR}/execution_memory.md" ]]; then
    cp "${RUN_DIR}/execution_memory.md" "$tmp"
  else
    printf '# Execution Memory\n\nNo prior execution-memory artifact is available for this run.\n' > "$tmp"
  fi
  mv "$tmp" "$snapshot_file"
}

_slice_graph_manifest_matches_candidates() {
  local manifest_file="$1"
  local candidates_file="$2"
  local candidate_flags_file="$3"
  local input_digest=""
  local assigned_json=""

  [[ -f "$manifest_file" && -f "$candidates_file" ]] || return 1
  input_digest=$(_slices_graph_input_digest "$candidates_file" "$candidate_flags_file" "$RUN_DIR") || return 1
  assigned_json=$(_slices_assign_ids "$(cat "$candidates_file")") || return 1
  jq -e --arg digest "$input_digest" '
    .schema_version == 2
    and .status == "linked"
    and .input_digest == $digest
    and (.slices | type) == "array"
    and (.flags | type) == "array"
  ' "$manifest_file" > /dev/null 2>&1 || return 1
  [[ -z "$(_slices_graph_contract_issues "$(jq -c '.slices' "$manifest_file")" "$assigned_json")" ]] || return 1
  [[ -z "$(_grouped_flags_contract_issues "$(jq -c '.flags' "$manifest_file")")" ]]
}

_slice_publish_graph_manifest() {
  local manifest_file="$1"
  local slices_file="${RUN_DIR}/slices.json"
  local flags_json_file="${RUN_DIR}/slice-flags.json"
  local flags_file="${RUN_DIR}/slice-flags.md"
  local tmp=""

  tmp=$(mktemp "${RUN_DIR}/.slices.XXXXXX")
  jq '.slices' "$manifest_file" > "$tmp" && mv "$tmp" "$slices_file"
  tmp=$(mktemp "${RUN_DIR}/.slice-flags.XXXXXX")
  jq '.flags' "$manifest_file" > "$tmp" && mv "$tmp" "$flags_json_file"
  _render_slice_grouped_flags_markdown "$(cat "$flags_json_file")" "$flags_file"
}

_slice_finalize_graph() {
  local candidates_file="$1"
  local candidate_flags_file="$2"
  local manifest_file="$3"
  local candidates_json=""
  local assigned_json=""
  local linked_result='{"slices":[],"flags":[]}'
  local linked_slices='[]'
  local linked_flags='[]'
  local combined_flags='[]'
  local graph_issues=""
  local ordered_tmp=""
  local ordered_json=""
  local input_digest=""
  local task_dir=""
  local request_file=""
  local output_file=""
  local prompt_file=""
  local response_file=""
  local attempt=1
  local max_attempts=2
  local retry_feedback=""
  local tmp=""
  local ordered_file=""
  local combined_flags_file=""

  if _slice_graph_manifest_matches_candidates "$manifest_file" "$candidates_file" "$candidate_flags_file"; then
    _slice_publish_graph_manifest "$manifest_file"
    return 0
  fi

  candidates_json=$(cat "$candidates_file")
  assigned_json=$(_slices_assign_ids "$candidates_json")
  _slice_refresh_execution_memory_snapshot
  input_digest=$(_slices_graph_input_digest "$candidates_file" "$candidate_flags_file" "$RUN_DIR")

  while (( attempt <= max_attempts )); do
    task_dir="$(_agent_task_next_dir "$RUN_DIR" "slice-dependencies")"
    request_file="${task_dir}/request.json"
    output_file="${task_dir}/output.json"
    prompt_file="${task_dir}/prompt.md"
    response_file="${task_dir}/response.txt"
    mkdir -p "$task_dir/inputs"
    printf '%s\n' "$assigned_json" > "$task_dir/inputs/slices.json"
    cp "$candidate_flags_file" "$task_dir/inputs/slice-flags.json"
    cp "${RUN_DIR}/project_context.md" "$task_dir/inputs/project_context.md"
    cp "${RUN_DIR}/development_plan.md" "$task_dir/inputs/development_plan.md"
    cp "${RUN_DIR}/delivery-target.json" "$task_dir/inputs/delivery-target.json"
    if [[ -f "${RUN_DIR}/execution_memory.md" ]]; then
      cp "${RUN_DIR}/execution_memory.md" "$task_dir/inputs/execution_memory.md"
    else
      printf '# Execution Memory\n\nNo prior execution-memory artifact is available for this run.\n' > "$task_dir/inputs/execution_memory.md"
    fi
    printf '%s\n' "$retry_feedback" > "$task_dir/inputs/retry-feedback.txt"

    jq -n \
      --arg run_id "$RUN_ID" \
      --arg project_context_file "$task_dir/inputs/project_context.md" \
      --arg development_plan_file "$task_dir/inputs/development_plan.md" \
      --arg delivery_target_file "$task_dir/inputs/delivery-target.json" \
      --arg execution_memory_file "$task_dir/inputs/execution_memory.md" \
      --arg slices_file "$task_dir/inputs/slices.json" \
      --arg slice_flags_file "$task_dir/inputs/slice-flags.json" \
      --arg output_file "$output_file" \
      --rawfile retry_feedback "$task_dir/inputs/retry-feedback.txt" '
      {
        task: "slice_dependencies",
        run_id: $run_id,
        project_context_file: $project_context_file,
        development_plan_file: $development_plan_file,
        delivery_target_file: $delivery_target_file,
        execution_memory_file: $execution_memory_file,
        slices_file: $slices_file,
        slice_flags_file: $slice_flags_file,
        retry_feedback: $retry_feedback,
        output_file: $output_file
      }' > "$request_file"

    _agent_task_run_json "slice_dependencies" "prompts/commands/SLICE_DEPENDENCIES.md" "$request_file" "$output_file" "$task_dir" "$(_pipeline_stage_timeout_seconds slice)" "slice" "$prompt_file" "$response_file"
    linked_result=$(cat "$output_file")
    if printf '%s' "$linked_result" | jq -e 'type == "object" and (.slices | type) == "array" and (.flags | type) == "array"' > /dev/null 2>&1; then
      linked_slices=$(printf '%s' "$linked_result" | jq -c '.slices')
      graph_issues=$(_slices_graph_contract_issues "$linked_slices" "$assigned_json" "1")
      if [[ -z "$graph_issues" ]]; then
        linked_slices=$(_slices_transitive_reduce "$linked_slices")
        graph_issues=$(_slices_graph_contract_issues "$linked_slices" "$assigned_json")
      fi
      if [[ -z "$graph_issues" ]]; then
        break
      fi
    else
      graph_issues="Dependency linker must return an object with slices and flags arrays."
    fi

    if (( attempt == max_attempts )); then
      _error "Slice dependency linking failed: ${graph_issues//$'\n'/ } Artifacts: ${task_dir}"
    fi
    retry_feedback="$graph_issues"
    attempt=$((attempt + 1))
  done

  linked_flags=$(printf '%s' "$linked_result" | jq -c '.flags')
  if [[ -n "$(_planning_flags_contract_issues "$linked_flags" "1")" ]]; then
    _error "Slice dependency linker returned invalid planning flags. Artifacts: ${task_dir}"
  fi

  ordered_tmp=$(mktemp)
  _slices_dependency_safe_order "$linked_slices" > "$ordered_tmp" || _error "Slice dependency linker produced an invalid graph: ${SLICES_GRAPH_FAILURE_REASON}"
  ordered_json=$(cat "$ordered_tmp")
  rm -f "$ordered_tmp"

  combined_flags=$(cat "$candidate_flags_file")
  combined_flags=$(_grouped_flags_merge "$combined_flags" "$(_slice_link_flag_groups_from_result "$ordered_json" "$linked_flags")")
  combined_flags=$(_grouped_flags_merge "$combined_flags" "$(_slice_flag_groups_for_json "$ordered_json")")
  [[ -z "$(_grouped_flags_contract_issues "$combined_flags")" ]] || _error "Slice dependency linking produced invalid grouped flags."

  ordered_file=$(mktemp)
  combined_flags_file=$(mktemp)
  printf '%s\n' "$ordered_json" > "$ordered_file"
  printf '%s\n' "$combined_flags" > "$combined_flags_file"
  tmp=$(mktemp "${RUN_DIR}/.slice-graph.XXXXXX")
  jq -n \
    --argjson schema_version 2 \
    --arg status "linked" \
    --arg input_digest "$input_digest" \
    --slurpfile slices "$ordered_file" \
    --slurpfile flags "$combined_flags_file" \
    '{schema_version:$schema_version,status:$status,input_digest:$input_digest,slices:$slices[0],flags:$flags[0]}' > "$tmp"
  rm -f "$ordered_file" "$combined_flags_file"
  mv "$tmp" "$manifest_file"
  _slice_publish_graph_manifest "$manifest_file"
}

run_selector=""
discipline_filter=""
finalize=0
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
    --finalize)
      finalize=1
      shift ;;
    --quiet|-q)
      quiet=1
      shift ;;
    --json|-j)
      json=1
      shift ;;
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
slice_candidates_file="${RUN_DIR}/slice-candidates.json"
slice_candidate_flags_file="${RUN_DIR}/slice-candidate-flags.json"
slice_candidate_state_file="${RUN_DIR}/slice-candidate-state.json"
slice_graph_file="${RUN_DIR}/slice-graph.json"
slice_flags_json_file="${RUN_DIR}/slice-flags.json"
slice_flags_file="${RUN_DIR}/slice-flags.md"

candidate_state_json=""
if candidate_state_json=$(_slice_candidate_state_load "$slice_candidate_state_file" 2>/dev/null); then
  slices_json=$(printf '%s' "$candidate_state_json" | jq -c '.slices')
  slice_flag_groups=$(printf '%s' "$candidate_state_json" | jq -c '.flags')
  _slice_publish_candidate_state "$slice_candidate_state_file" "$slice_candidates_file" "$slice_candidate_flags_file" "$slices_json" "$slice_flag_groups"
elif [[ -f "$slice_candidate_state_file" ]]; then
  _error "Slice candidate state is invalid. Resume or retry from the slice stage to regenerate it."
elif [[ -f "$slice_candidates_file" ]]; then
  slices_json=$(cat "$slice_candidates_file")
elif [[ -f "${RUN_DIR}/slices.json" && ! -f "$slice_graph_file" ]]; then
  slices_json=$(jq '[.[] | {discipline, slice, context}]' "${RUN_DIR}/slices.json")
fi

if [[ -z "$candidate_state_json" && -f "$slice_candidate_flags_file" ]]; then
  slice_flag_groups=$(cat "$slice_candidate_flags_file")
elif [[ -f "$slice_flags_json_file" && ! -f "$slice_graph_file" ]]; then
  slice_flag_groups=$(cat "$slice_flags_json_file")
fi

if [[ "$finalize" == "1" ]]; then
  disciplines_to_process_json='[]'
elif [[ -n "$discipline_filter" ]]; then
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
    existing_slices_file="${task_dir}/existing-slices.json"
    mkdir -p "$task_dir"
    printf '%s\n' "$slices_json" > "$existing_slices_file"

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
      --slurpfile existing_slices "$existing_slices_file" '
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
        existing_slices: $existing_slices[0],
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

  discipline_slices=$(printf '%s' "$discipline_result" | jq -c '[.slices[] | {discipline, slice, context}]')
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
group_issues=$(_grouped_flags_contract_issues "$slice_flag_groups")
if [[ -n "$group_issues" ]]; then
  _error "Slice produced invalid grouped flags: ${group_issues//$'\n'/ }"
fi
_slice_publish_candidate_state "$slice_candidate_state_file" "$slice_candidates_file" "$slice_candidate_flags_file" "$slices_json" "$slice_flag_groups"

if [[ "$finalize" != "1" && -n "$discipline_filter" ]]; then
  candidate_count=$(printf '%s' "$slices_json" | jq 'length')
  if [[ "$json" == "1" ]]; then
    jq -n \
      --arg run_id "$RUN_ID" \
      --argjson count "$candidate_count" \
      --arg file "$slice_candidates_file" \
      '{run_id:$run_id,status:"slice_candidates_updated",count:$count,file:$file,next:"slice_finalize"}'
  else
    _outf '  Candidate slices saved: %s\n' "$candidate_count"
  fi
  exit 0
fi

disciplines_tmp=$(mktemp)
candidates_tmp=$(mktemp)
printf '%s\n' "$disciplines_json" > "$disciplines_tmp"
printf '%s\n' "$slices_json" > "$candidates_tmp"
missing_disciplines=$(jq -nc --slurpfile disciplines "$disciplines_tmp" --slurpfile candidates "$candidates_tmp" '
  [ $disciplines[0][].discipline as $discipline | select(any($candidates[0][]; .discipline == $discipline) | not) | $discipline ]
')
rm -f "$disciplines_tmp" "$candidates_tmp"
if [[ "$(printf '%s' "$missing_disciplines" | jq 'length')" -gt 0 ]]; then
  _error "Cannot finalize slices before every delegated discipline has candidates: $(printf '%s' "$missing_disciplines" | jq -r 'join(", ")')"
fi

_slice_finalize_graph "$slice_candidates_file" "$slice_candidate_flags_file" "$slice_graph_file"
slices_json=$(cat "${RUN_DIR}/slices.json")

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
