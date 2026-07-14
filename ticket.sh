#!/usr/bin/env bash
# ticket.sh — Internal stage 5 contract: turn slices into provisional tickets
#
# Invoked only by pipeline/lifecycle orchestration. Not a public CLI command.
# Internal invocation: bash ticket.sh [options]
#
# Options:
#   --run <id|latest>   Use a specific run instead of the latest run
#   --discipline <name>  Process only the matching discipline
#   --slice <name>      Process only the matching slice
#
# Options (Output):
#   --json|-j           Output in JSON format
#   --quiet|-q          Suppress human-readable output
#   --help|-h           Show internal stage usage and exit

# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/helpers.sh"

run_selector=""
discipline_filter=""
slice_filter=""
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
    --slice)
      [[ $# -lt 2 ]] && _error "--slice requires a slice name"
      slice_filter="$2"
      shift 2 ;;
    --quiet|-q)
      quiet=1
      shift ;;
    --json|-j)
      json=1
      shift ;;
    -*)
      _error "unknown option for ticket: $1" ;;
    *)
      _error "unexpected argument for ticket: $1" ;;
  esac
done

_setup
_configure_output_mode "$quiet" "$json"
_acquire_project_command_lock "ticket"

_use_run "${run_selector:-latest}"
_pipeline_require_ticket_inputs

print_section "Generating tickets"

slices_json=$(cat "${RUN_DIR}/slices.json")
slices_json=$(printf '%s' "$slices_json" | jq 'map(.depends_on_slices = (.depends_on_slices // []))')
disciplines_json=$(cat "${RUN_DIR}/disciplines.json")
slice_flag_groups="[]"
if [[ -f "${RUN_DIR}/slice-flags.json" ]]; then
  slice_flag_groups=$(cat "${RUN_DIR}/slice-flags.json")
fi
slices_to_process_json="$slices_json"
flags_json_file="${RUN_DIR}/ticket-flags.json"
flags_file="${RUN_DIR}/ticket-flags.md"
contract_failures_file="${RUN_DIR}/ticket-contract-failures.json"
ticket_sources_file="${RUN_DIR}/ticket-sources.json"
_ticket_output_file="${RUN_DIR}/unapproved_tickets.json"
if [[ -f "$_ticket_output_file" ]]; then
  tickets_array=$(cat "$_ticket_output_file")
else
  tickets_array="[]"
fi
if [[ -f "$flags_json_file" ]]; then
  ticket_flag_groups=$(cat "$flags_json_file")
else
  ticket_flag_groups=$(_grouped_flags_template_from_slices "$slices_json")
fi
if [[ -f "$contract_failures_file" ]]; then
  ticket_contract_failures=$(cat "$contract_failures_file")
else
  ticket_contract_failures='[]'
fi
if [[ -f "$ticket_sources_file" ]]; then
  ticket_sources=$(cat "$ticket_sources_file")
else
  ticket_sources='[]'
fi

if [[ -n "$discipline_filter" && -n "$slice_filter" ]]; then
  slices_to_process_json=$(
    jq -c --arg discipline "$discipline_filter" --arg slice "$slice_filter" '
      map(select(.discipline == $discipline and .slice == $slice))
    ' <<<"$slices_json"
  )
elif [[ -n "$discipline_filter" ]]; then
  slices_to_process_json=$(
    jq -c --arg discipline "$discipline_filter" '
      map(select(.discipline == $discipline))
    ' <<<"$slices_json"
  )
fi

if [[ "$(printf '%s' "$slices_to_process_json" | jq 'length')" -eq 0 ]]; then
  _error "No matching slices found for the provided filter."
fi

last_id=$(_tickets_max_id "$tickets_array")

while IFS= read -r slice_entry; do
  [[ -z "$slice_entry" ]] && continue

  discipline=$(printf '%s' "$slice_entry" | jq -r '.discipline')
  slice_name=$(printf '%s' "$slice_entry" | jq -r '.slice')
  slice_id=$(printf '%s' "$slice_entry" | jq -r '.slice_id // empty')
  discipline_context=$(printf '%s' "$disciplines_json" | jq -r --arg discipline "$discipline" 'map(select(.discipline == $discipline))[0].context // empty')
  current_slice_flags=$(_grouped_flags_select_slice_group "$slice_flag_groups" "$discipline" "$slice_name")
  starting_id=$((last_id + 1))
  retry_feedback=""
  attempt=1
  max_attempts=2
  slice_result='{"ticket":{},"flags":[]}'
  agent_response=""
  contract_issues=""
  current_failures_tmp=""
  existing_ticket_ids_json=$(printf '%s' "$tickets_array" | jq -c '[.[].id]')
  if [[ -n "$slice_id" ]]; then
    if ! required_dependency_ids=$(_slice_dependency_ticket_ids "$slice_entry" "$ticket_sources" "$tickets_array" 2>/dev/null); then
      _error "Cannot resolve linked prerequisites for ${discipline} / ${slice_name}. Resume the slice stage to repair the graph."
    fi
  else
    required_dependency_ids='[]'
  fi

  _verbose_logf 'Processing slice: %s / %s' "$discipline" "$slice_name"
  _verbose_logf 'Next draft ticket id: #%s' "$starting_id"

  while (( attempt <= max_attempts )); do
    _verbose_logf 'Attempt %s/%s for %s / %s' "$attempt" "$max_attempts" "$discipline" "$slice_name"
    task_dir="$(_agent_task_next_dir "$RUN_DIR" "ticket")"
    request_file="${task_dir}/request.json"
    output_file="${task_dir}/output.json"
    prompt_file="${task_dir}/prompt.md"
    response_file="${task_dir}/response.txt"
    mkdir -p "$task_dir"
    timeout_guidance_json="$(jq -nc --argjson xs "$TIMEOUT_XS" --argjson s "$TIMEOUT_S" --argjson m "$TIMEOUT_M" --argjson l "$TIMEOUT_L" --argjson xl "$TIMEOUT_XL" '{XS:$xs,S:$s,M:$m,L:$l,XL:$xl}')"
    slice_entry_file="${task_dir}/slice.json"
    slice_flags_file="${task_dir}/slice-flags.json"
    existing_tickets_file="${task_dir}/existing-tickets.json"
    timeout_guidance_file="${task_dir}/timeout-guidance.json"
    discipline_context_file="${task_dir}/discipline-context.txt"
    retry_feedback_file="${task_dir}/retry-feedback.txt"
    printf '%s\n' "$slice_entry" > "$slice_entry_file"
    printf '%s\n' "$current_slice_flags" > "$slice_flags_file"
    printf '%s\n' "$tickets_array" > "$existing_tickets_file"
    printf '%s\n' "$timeout_guidance_json" > "$timeout_guidance_file"
    printf '%s' "$discipline_context" > "$discipline_context_file"
    printf '%s' "$retry_feedback" > "$retry_feedback_file"

    # Large draft queues can exceed Windows/MSYS argument limits when passed as
    # --argjson. Keep bulky JSON on disk and let jq slurp it into the request.
    jq -n \
      --arg run_id "$RUN_ID" \
      --arg run_dir "$RUN_DIR" \
      --arg project_context_file "${RUN_DIR}/project_context.md" \
      --arg development_plan_file "${RUN_DIR}/development_plan.md" \
      --arg delivery_target_file "${RUN_DIR}/delivery-target.json" \
      --arg execution_memory_file "${RUN_DIR}/execution_memory.md" \
      --arg slices_file "${RUN_DIR}/slices.json" \
      --arg output_file "$output_file" \
      --argjson starting_id "$starting_id" \
      --argjson required_dependency_ids "$required_dependency_ids" \
      --rawfile discipline_context "$discipline_context_file" \
      --rawfile retry_feedback "$retry_feedback_file" \
      --slurpfile slice "$slice_entry_file" \
      --slurpfile slice_flags "$slice_flags_file" \
      --slurpfile existing_tickets "$existing_tickets_file" \
      --slurpfile timeout_guidance "$timeout_guidance_file" '
      {
        task: "ticket",
        run_id: $run_id,
        run_dir: $run_dir,
        project_context_file: $project_context_file,
        development_plan_file: $development_plan_file,
        delivery_target_file: $delivery_target_file,
        execution_memory_file: $execution_memory_file,
        slices_file: $slices_file,
        discipline_context: $discipline_context,
        slice: $slice[0],
        slice_flags: $slice_flags[0],
        starting_id: $starting_id,
        required_dependency_ids: $required_dependency_ids,
        existing_tickets: $existing_tickets[0],
        timeout_guidance: $timeout_guidance[0],
        retry_feedback: $retry_feedback,
        output_file: $output_file
      }' > "$request_file"

    _agent_task_run_json "ticket" "prompts/commands/TICKET.md" "$request_file" "$output_file" "$PROJECT_ROOT" "$(_pipeline_stage_timeout_seconds ticket)" "ticket" "$prompt_file" "$response_file"
    agent_response="$(cat "$response_file")"
    slice_result="$(cat "$output_file")"
    if [[ -n "$slice_id" ]] && printf '%s' "$slice_result" | jq -e 'type == "object" and (.ticket | type) == "object"' > /dev/null 2>&1; then
      slice_result=$(_ticket_result_apply_required_dependencies "$slice_result" "$required_dependency_ids")
    fi
    contract_issues=$(_ticket_result_contract_issues "$slice_result" "$discipline" "$starting_id" "$existing_ticket_ids_json")
    if [[ -z "$contract_issues" ]]; then
      break
    fi

    if (( attempt == max_attempts )); then
      break
    fi

    retry_feedback="$contract_issues"
    if [[ "$contract_issues" == *"not valid JSON"* ]]; then
      retry_feedback+=$'\nKeep the corrected response concise and valid. Return only one ticket object and the flags array.'
    fi
    attempt=$((attempt + 1))
  done

  if [[ -n "$contract_issues" ]]; then
      if printf '%s' "$slice_result" | jq -e '
        (type == "object")
        and (.ticket | type == "object")
      ' > /dev/null 2>&1; then
      ticket_json=$(printf '%s' "$slice_result" | jq -c '.ticket')
      if printf '%s' "$slice_result" | jq -e '(.flags | type == "array")' > /dev/null 2>&1; then
        flags_json=$(printf '%s' "$slice_result" | jq -c '.flags')
        flags_tmp=$(mktemp)
        existing_ids_tmp=$(mktemp)
        printf '%s\n' "$flags_json" > "$flags_tmp"
        printf '%s\n' "$existing_ticket_ids_json" > "$existing_ids_tmp"
        flags_json=$(jq -nc \
          --slurpfile flags "$flags_tmp" \
          --slurpfile existing_ids "$existing_ids_tmp" '
          $flags[0]
          | map(
              if .kind == "overlap" and (.ticket_ids | type) == "array" then
                .ticket_ids |= map(select(. as $ticket_id | ($existing_ids[0] | index($ticket_id)) != null))
              else
                .
              end
            )
        ')
        rm -f "$flags_tmp" "$existing_ids_tmp"
      else
        flags_json='[]'
      fi
      repair_summary="Ticket contract repair needed"
      if [[ "$contract_issues" == *"Ticket description quality"* || "$contract_issues" == *"Acceptance Criteria"* || "$contract_issues" == *"Local Verification"* ]]; then
        repair_summary="Ticket description quality repair needed"
      fi

      contract_failure_flag=$(jq -nc \
        --arg issues "${contract_issues//$'\n'/ }" \
        --arg repair_summary "$repair_summary" \
        --argjson ticket_ids "[$starting_id]" '
        [{
          kind: "weak_ticket",
          summary: $repair_summary,
          details: ("Ticket preserved this slice for realign because the generated ticket violated the ticket contract: " + $issues),
          ticket_ids: $ticket_ids
        }]')
      flags_json=$(_tickets_merge_arrays "$flags_json" "$contract_failure_flag")

      current_failures_tmp=$(mktemp)
      printf '%s\n' "$ticket_contract_failures" > "$current_failures_tmp"
      ticket_contract_failures=$(jq -nc \
        --slurpfile current "$current_failures_tmp" \
        --arg discipline "$discipline" \
        --arg slice "$slice_name" \
        --argjson expected_id "$starting_id" \
        --arg issues "$contract_issues" \
        --rawfile response "$response_file" \
        --rawfile extracted "$output_file" '
        $current[0] + [{
          discipline: $discipline,
          slice: $slice,
          expected_id: $expected_id,
          contract_issues: $issues,
          response: $response,
          extracted_result: $extracted,
          salvaged_to_draft: true
        }]')
      rm -f "$current_failures_tmp"

      if [[ "$quiet" != "1" ]]; then
        _outf '         Preserved contract-violating draft ticket for realign repair\n'
      fi
    else
      current_failures_tmp=$(mktemp)
      printf '%s\n' "$ticket_contract_failures" > "$current_failures_tmp"
      ticket_contract_failures=$(jq -nc \
        --slurpfile current "$current_failures_tmp" \
        --arg discipline "$discipline" \
        --arg slice "$slice_name" \
        --argjson expected_id "$starting_id" \
        --arg issues "$contract_issues" \
        --rawfile response "$response_file" \
        --rawfile extracted "$output_file" '
        $current[0] + [{
          discipline: $discipline,
          slice: $slice,
          expected_id: $expected_id,
          contract_issues: $issues,
          response: $response,
          extracted_result: $extracted,
          salvaged_to_draft: false
        }]')
      rm -f "$current_failures_tmp"
      printf '%s\n' "$ticket_contract_failures" > "${RUN_DIR}/ticket-contract-failures.json"
      _error "Ticket generation failed for ${discipline} / ${slice_name}: ${contract_issues//$'\n'/ }"
    fi
  else
    ticket_json=$(printf '%s' "$slice_result" | jq -c '.ticket')
    flags_json=$(printf '%s' "$slice_result" | jq -c '.flags')
  fi

  deterministic_timing_flags=$(_ticket_timing_risk_flags_json "$ticket_json")
  flags_json=$(_tickets_merge_arrays "$flags_json" "$deterministic_timing_flags")

  tickets_array=$(_tickets_merge_arrays "$tickets_array" "$(printf '%s' "$ticket_json" | jq -cs '.')")
  ticket_sources_tmp=$(mktemp)
  printf '%s\n' "$ticket_sources" > "$ticket_sources_tmp"
  ticket_sources=$(jq -nc \
    --slurpfile current "$ticket_sources_tmp" \
    --argjson id "$starting_id" \
    --arg discipline "$discipline" \
    --arg slice "$slice_name" \
    --arg slice_id "$slice_id" '
    $current[0] + [({id: $id, discipline: $discipline, slice: $slice} + if ($slice_id | length) > 0 then {slice_id:$slice_id} else {} end)]
    | unique_by(.id)
  ')
  rm -f "$ticket_sources_tmp"
  flags_tmp=$(mktemp)
  printf '%s\n' "$flags_json" > "$flags_tmp"
  ticket_group=$(jq -nc \
    --arg discipline "$discipline" \
    --arg slice "$slice_name" \
    --slurpfile flags "$flags_tmp" \
    '[{discipline: $discipline, slice: $slice, flags: $flags[0]}]')
  rm -f "$flags_tmp"
  ticket_flag_groups=$(_grouped_flags_merge "$ticket_flag_groups" "$ticket_group")
  _outf '  Finished %s / %s: ticket #%s, %s flag(s)\n' \
    "$discipline" \
    "$slice_name" \
    "$starting_id" \
    "$(printf '%s' "$flags_json" | jq 'length')"
  last_id="$starting_id"
done < <(printf '%s' "$slices_to_process_json" | jq -c '.[]')

group_issues=$(_grouped_flags_contract_issues "$ticket_flag_groups")
if [[ -n "$group_issues" ]]; then
  _error "Ticket generation produced invalid grouped flags: ${group_issues//$'\n'/ }"
fi
printf '%s\n' "$ticket_flag_groups" > "$flags_json_file"
_render_ticket_grouped_flags_markdown "$ticket_flag_groups" "$flags_file"
if [[ "$(printf '%s' "$ticket_contract_failures" | jq 'length')" -gt 0 ]]; then
  printf '%s\n' "$ticket_contract_failures" > "$contract_failures_file"
fi

echo "$tickets_array" > "$_ticket_output_file"
printf '%s\n' "$ticket_sources" > "$ticket_sources_file"
ticket_count=$(_tickets_count "$tickets_array")
slice_count=$(printf '%s' "$slices_to_process_json" | jq 'length')
contract_failure_count=$(printf '%s' "$ticket_contract_failures" | jq 'length')

if [[ -f "${RUN_DIR}/meta.json" ]]; then
  tmp=$(mktemp)
  jq \
    --argjson tickets "$ticket_count" \
    --argjson contract_failures "$contract_failure_count" \
    '.unapproved_ticket_count = $tickets
     | .ticket_contract_failure_count = $contract_failures
     | .status = "ticket_complete"' "${RUN_DIR}/meta.json" > "$tmp" && mv "$tmp" "${RUN_DIR}/meta.json"
fi
_write_execution_memory "$RUN_DIR"

if [[ "$json" == "1" ]]; then
  cat <<EOF
{
  "run_id": "$RUN_ID",
  "tickets": $tickets_array,
  "slices_processed": $slice_count,
  "ticket_count": $ticket_count,
  "file": "${_ticket_output_file}",
  "ticket_flags_json": "${flags_json_file}",
  "ticket_flags": "${flags_file}",
  "execution_memory_file": "${RUN_DIR}/execution_memory.md",
  "next": "realign"
}
EOF
else
  print_section "Ticket generation complete"
  _outf '  Run ID: %s\n' "$RUN_ID"
  _outf '  Slices processed: %s\n' "$slice_count"
  _outf '  Draft tickets so far: %s\n\n' "$ticket_count"
  _outf '  Draft queue: %s/unapproved_tickets.json\n\n' "$RUN_DIR"
  _outf '  Flags JSON: %s/ticket-flags.json\n\n' "$RUN_DIR"
  _outf '  Flags: %s/ticket-flags.md\n\n' "$RUN_DIR"
  _outf '  Continue the lifecycle with: lumberhack resume %s\n\n' "$RUN_ID"
fi

exit 0
