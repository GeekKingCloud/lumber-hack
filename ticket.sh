#!/usr/bin/env bash
# ticket.sh — Step 4: Turn slices into tickets one slice at a time
#
# Usage:
#   lumberhack ticket [options]
#
# Aliases: tag, map
#
# Options:
#   --run <id|latest>   Use a specific run instead of the latest run
#   --discipline <name>  Process only the matching discipline
#   --slice <name>      Process only the matching slice
#
# Options (Output):
#   --json              Output in JSON format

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
    --json)
      json=1
      shift ;;
    -j)
      _error "unknown option for ticket: $1" ;;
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

SYSTEM_PROMPT=$(cat "$LUMBERHACK_DIR/prompts/llm/TICKET.md")
slices_json=$(cat "${RUN_DIR}/slices.json")
disciplines_json=$(cat "${RUN_DIR}/disciplines.json")
slice_flag_groups="[]"
if [[ -f "${RUN_DIR}/slice-flags.json" ]]; then
  slice_flag_groups=$(cat "${RUN_DIR}/slice-flags.json")
fi
slices_to_process_json="$slices_json"
flags_json_file="${RUN_DIR}/ticket-flags.json"
flags_file="${RUN_DIR}/ticket-flags.md"
contract_failures_file="${RUN_DIR}/ticket-contract-failures.json"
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
  discipline_context=$(printf '%s' "$disciplines_json" | jq -r --arg discipline "$discipline" 'map(select(.discipline == $discipline))[0].context // empty')
  current_slice_flags=$(_grouped_flags_select_slice_group "$slice_flag_groups" "$discipline" "$slice_name")
  starting_id=$((last_id + 1))
  retry_feedback=""
  attempt=1
  max_attempts=2
  slice_result='{"ticket":{},"flags":[]}'
  llm_response=""
  contract_issues=""

  if [[ "$quiet" != "1" ]]; then
    _outf '  Processing %s slice: %s (#%s)\n' "$discipline" "$slice_name" "$starting_id"
  fi

  while (( attempt <= max_attempts )); do
    _outf '    Attempt %s/%s for %s / %s\n' "$attempt" "$max_attempts" "$discipline" "$slice_name"
    user_prompt=$(_build_ticket_user_prompt "$RUN_DIR" "$discipline_context" "$slice_entry" "$current_slice_flags" "$starting_id" "$tickets_array" "$retry_feedback")

    if [[ "$quiet" == "1" ]]; then
      llm_response=$(_llm_call "$SYSTEM_PROMPT" "$user_prompt")
    else
      llm_response=$(_llm_stream "$SYSTEM_PROMPT" "$user_prompt")
    fi

    if ! slice_result=$(_llm_extract_json "$llm_response" 2>/dev/null); then
      slice_result="$llm_response"
    fi

    contract_issues=$(_ticket_result_contract_issues "$slice_result" "$discipline" "$starting_id")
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
      flags_json=$(jq -nc --argjson existing "$flags_json" --argjson extra "$contract_failure_flag" '$existing + $extra')

      ticket_contract_failures=$(jq -nc \
        --argjson current "$ticket_contract_failures" \
        --arg discipline "$discipline" \
        --arg slice "$slice_name" \
        --argjson expected_id "$starting_id" \
        --arg issues "$contract_issues" \
        --arg response "$llm_response" \
        --arg extracted "$slice_result" '
        $current + [{
          discipline: $discipline,
          slice: $slice,
          expected_id: $expected_id,
          contract_issues: $issues,
          response: $response,
          extracted_result: $extracted,
          salvaged_to_draft: true
        }]')

      if [[ "$quiet" != "1" ]]; then
        _outf '         Preserved contract-violating draft ticket for realign repair\n'
      fi
    else
      ticket_contract_failures=$(jq -nc \
        --argjson current "$ticket_contract_failures" \
        --arg discipline "$discipline" \
        --arg slice "$slice_name" \
        --argjson expected_id "$starting_id" \
        --arg issues "$contract_issues" \
        --arg response "$llm_response" \
        --arg extracted "$slice_result" '
        $current + [{
          discipline: $discipline,
          slice: $slice,
          expected_id: $expected_id,
          contract_issues: $issues,
          response: $response,
          extracted_result: $extracted,
          salvaged_to_draft: false
        }]')
      printf '%s\n' "$ticket_contract_failures" > "${RUN_DIR}/ticket-contract-failures.json"
      _error "Ticket generation failed for ${discipline} / ${slice_name}: ${contract_issues//$'\n'/ }"
    fi
  else
    ticket_json=$(printf '%s' "$slice_result" | jq -c '.ticket')
    flags_json=$(printf '%s' "$slice_result" | jq -c '.flags')
  fi

  deterministic_timing_flags=$(_ticket_timing_risk_flags_json "$ticket_json")
  flags_json=$(jq -nc --argjson existing "$flags_json" --argjson extra "$deterministic_timing_flags" '$existing + $extra')

  tickets_array=$(_tickets_merge_arrays "$tickets_array" "$(printf '%s' "$ticket_json" | jq -cs '.')")
  ticket_group=$(jq -nc \
    --arg discipline "$discipline" \
    --arg slice "$slice_name" \
    --argjson flags "$flags_json" \
    '[{discipline: $discipline, slice: $slice, flags: $flags}]')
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
  _outf '  Total tickets: %s\n\n' "$ticket_count"
  _outf '  Draft queue: %s/unapproved_tickets.json\n\n' "$RUN_DIR"
  _outf '  Flags JSON: %s/ticket-flags.json\n\n' "$RUN_DIR"
  _outf '  Flags: %s/ticket-flags.md\n\n' "$RUN_DIR"
  _outf '  Next step: lumberhack realign\n\n'
fi

exit 0
