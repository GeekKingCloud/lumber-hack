#!/usr/bin/env bash
# realign.sh — Internal stage 6 contract: approve or minimally repair the draft queue
#
# Invoked only by pipeline/lifecycle orchestration. Not a public CLI command.
# Internal invocation: bash realign.sh [options]
#
# Options:
#   --run <id|latest>   Use a specific run instead of the latest run
#
# Options (Output):
#   --json|-j           Output in JSON format
#   --quiet|-q          Suppress human-readable output
#   --help|-h           Show internal stage usage and exit

# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/helpers.sh"

run_selector=""
json=0
quiet=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h) _show_help "${BASH_SOURCE[0]}"; exit 0 ;;
    --json|-j)
      json=1
      shift ;;
    --quiet|-q)
      quiet=1
      shift ;;
    --run)
      [[ $# -lt 2 ]] && _error "--run requires a value (latest or 3-digit run ID)"
      run_selector="$2"
      shift 2 ;;
    -*)
      _error "unknown option for realign: $1" ;;
    *)
      _error "unexpected argument for realign: $1" ;;
  esac
done

_setup
_configure_output_mode "$quiet" "$json"
_acquire_project_command_lock "realign"

_use_run "${run_selector:-latest}"
_pipeline_require_realign_inputs

_render_realign_findings_markdown() {
  local findings_json="$1"

  jq -r '
    [
      "Queue findings:",
      (
        if (.missing_tickets_to_add | length) > 0 then
          "Missing tickets to add:" ,
          (.missing_tickets_to_add[] | "- [\(.discipline)] \(.title): \(.reason)")
        else
          "Missing tickets to add: none"
        end
      ),
      (
        if (.tickets_to_tweak | length) > 0 then
          "Tickets to tweak:" ,
          (.tickets_to_tweak[] | (
            if ((.size_only // false) == true and ((.new_size // "") | length) > 0) then
              "- `#\(.id)` \(.reason) (size-only repair: set size to `\(.new_size)`)."
            elif ((.split_instead_of_upsize // false) == true) then
              "- `#\(.id)` \(.reason)"
            else
              "- `#\(.id)` \(.reason)"
            end
          ))
        else
          "Tickets to tweak: none"
        end
      ),
      (
        if (.why | length) > 0 then
          "Why:" ,
          (.why[] | "- \(.)")
        else
          empty
        end
      )
    ] | join("\n")
  ' <<< "$findings_json"
}

_realign_findings_issue_count() {
  local findings_json="$1"
  jq '(.missing_tickets_to_add | length) + (.tickets_to_tweak | length)' <<< "$findings_json"
}

_write_realign_flags() {
  local findings_json="$1"
  local flags_json_file="${RUN_DIR}/realign-flags.json"
  local flags_md_file="${RUN_DIR}/realign-flags.md"

  jq -c '
    [
      (.missing_tickets_to_add[]? | {
        kind: "missing_ticket",
        summary: (.title // "Missing ticket"),
        details: (.reason // "Realign could not safely add this as a minor repair."),
        ticket_ids: []
      }),
      (.tickets_to_tweak[]? | {
        kind: (if (.size_only // false) then "minor_ticket_warning" else "ticket_warning" end),
        summary: ("Ticket #" + ((.id // "") | tostring) + " needs review"),
        details: (.reason // "Realign left a warning for this ticket."),
        ticket_ids: [(.id // empty)]
      })
    ]
  ' <<< "$findings_json" > "$flags_json_file"

  {
    printf '# Realign Flags\n\n'
    printf 'Realign completed with warnings that were too large to rewrite safely.\n\n'
    jq -r '
      if length == 0 then
        "- No unresolved realign warnings."
      else
        .[] | "- [" + .kind + "] " + .summary + ": " + .details
      end
    ' "$flags_json_file"
  } > "$flags_md_file"
}

draft_tickets_file=$(_get_draft_tickets_file)
tickets_file="${RUN_DIR}/tickets.json"
had_existing_final=0
backup_file=""
realign_succeeded=0
draft_tickets_json=$(cat "$draft_tickets_file")
draft_tickets_normalized=$(printf '%s' "$draft_tickets_json" | jq -c .)
draft_ticket_count=$(_tickets_count "$draft_tickets_json")
approval_findings_json=$(_realign_heuristic_recommendations "$RUN_DIR" "$draft_tickets_json")
approval_findings_md=$(_render_realign_findings_markdown "$approval_findings_json")
_write_execution_memory "$RUN_DIR"

if [[ -f "$tickets_file" ]]; then
  had_existing_final=1
  backup_file=$(mktemp)
  cp "$tickets_file" "$backup_file"
fi

restore_backup() {
  if [[ "$realign_succeeded" -eq 1 ]]; then
    return 0
  fi

  if [[ "$had_existing_final" -eq 1 && -n "$backup_file" && -f "$backup_file" ]]; then
    cp "$backup_file" "$tickets_file"
  else
    rm -f "$tickets_file"
  fi
}

delete_backup() {
  [[ -n "$backup_file" ]] && rm -f "$backup_file"
}

record_realign_failure() {
  local message="$1"
  local blocked_ticket_ids="${2:-[]}"
  local remaining_dependency_ids="${3:-[]}"
  local failure_reason="${4:-unknown}"
  local tmp
  local message_file

  [[ -f "${RUN_DIR}/meta.json" ]] || return 0

  message_file=$(mktemp)
  printf '%s' "$message" > "$message_file"
  tmp=$(mktemp)
  jq \
    --arg timestamp "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg reason "$failure_reason" \
    --argjson blocked_ticket_ids "$blocked_ticket_ids" \
    --argjson remaining_dependency_ids "$remaining_dependency_ids" \
    --rawfile message "$message_file" \
    '.status = "realign_failed"
     | .realign = {
         status: "failed",
         reason: $reason,
         error: $message,
         blocked_ticket_ids: $blocked_ticket_ids,
         remaining_dependency_ids: $remaining_dependency_ids,
         timestamp: $timestamp
       }' "${RUN_DIR}/meta.json" > "$tmp" && mv "$tmp" "${RUN_DIR}/meta.json"
  rm -f "$message_file"
}

cleanup_realign() {
  local status="$1"

  restore_backup
  delete_backup || true
  _release_project_command_lock || true
  return "$status"
}

trap 'cleanup_realign $?' EXIT

max_attempts=2
attempt=1
retry_feedback=""
normalized_tickets_json=""
final_tickets_json=""
contract_issues=""
findings_summary=""
last_failure_reason=""
last_failure_blocked_ticket_ids='[]'
last_failure_remaining_dep_ids='[]'
realign_report=""
realign_timeout="$(_pipeline_stage_timeout_seconds realign)"
final_findings_json=""
edit_budget_issues=""
dependency_amendments_json='[]'

print_section "Approving ticket queue"
if [[ "$quiet" != "1" ]]; then
  _outf '  Reviewing draft queue and approving final tickets...\n'
fi

while (( attempt <= max_attempts )); do
  if [[ "$attempt" -gt 1 ]]; then
    _outf '  Retrying realign (attempt %s)\n' "$attempt"
  else
    _verbose_logf 'Realign attempt %s/%s started' "$attempt" "$max_attempts"
  fi

  prompt=$(_build_realign_prompt "$RUN_DIR" "$approval_findings_md" "$retry_feedback")

  had_errexit=0
  agent_status=0
  if [[ "$quiet" == "1" ]]; then
    if [[ "$-" == *e* ]]; then
      had_errexit=1
      set +e
    fi
    realign_report=$(_coding_agent_run "execute" "$RUN_DIR" "$prompt" "$realign_timeout" "realign" 2>&1)
    agent_status=$?
  else
    if [[ "$-" == *e* ]]; then
      had_errexit=1
      set +e
    fi
    realign_report=$(_coding_agent_run "execute" "$RUN_DIR" "$prompt" "$realign_timeout" "realign" 2>&1)
    agent_status=$?
  fi
  if [[ "$had_errexit" -eq 1 ]]; then
    set -e
  fi

  if [[ "$agent_status" -ne 0 ]]; then
    last_failure_reason="coding_agent_failed"
    last_failure_blocked_ticket_ids='[]'
    last_failure_remaining_dep_ids='[]'
    if (( attempt == max_attempts )); then
      record_realign_failure "${realign_report##*$'\n'}"
      _error "Realign failed: ${realign_report##*$'\n'}"
    fi
    retry_feedback=$'Realign coding agent failed. Provide a corrected tickets.json that satisfies all checks and dependencies.'
    attempt=$((attempt + 1))
    continue
  fi

  if [[ ! -f "$tickets_file" ]]; then
    last_failure_reason="tickets_json_missing"
    last_failure_blocked_ticket_ids='[]'
    last_failure_remaining_dep_ids='[]'
    if (( attempt == max_attempts )); then
      record_realign_failure "Realign removed tickets.json without writing a replacement"
      _error "Realign removed tickets.json without writing a replacement"
    fi
    retry_feedback="Realign removed tickets.json without writing a replacement. Regenerate tickets.json."
    attempt=$((attempt + 1))
    continue
  fi

  if ! jq -e '
    type == "array"
    and all(.[]; type == "object" and (.id | type) == "number" and (.description | type) == "string")
  ' "$tickets_file" > /dev/null 2>&1; then
    last_failure_reason="invalid_candidate_json"
    last_failure_blocked_ticket_ids='[]'
    last_failure_remaining_dep_ids='[]'
    if (( attempt == max_attempts )); then
      record_realign_failure "Realign produced tickets.json that was not an array of ticket objects with numeric ids and string descriptions"
      _error "Realign produced tickets.json that was not an array of ticket objects with numeric ids and string descriptions"
    fi
    retry_feedback="Realign produced tickets.json that was not an array of ticket objects with numeric ids and string descriptions. Restore a valid ticket queue before retrying."
    attempt=$((attempt + 1))
    continue
  fi

  edit_budget_issues=$(_realign_limited_edit_issues "$draft_tickets_file" "$tickets_file" "$approval_findings_json")
  if [[ -n "$edit_budget_issues" ]]; then
    last_failure_reason="unauthorized_realign_edit"
    last_failure_blocked_ticket_ids='[]'
    last_failure_remaining_dep_ids='[]'
    if (( attempt == max_attempts )); then
      record_realign_failure "Realign changed fields outside its deterministic edit budget: ${edit_budget_issues//$'\n'/ }"
      _error "Realign changed fields outside its deterministic edit budget: ${edit_budget_issues//$'\n'/ }"
    fi
    retry_feedback="Realign changed fields outside its allowed edit budget: ${edit_budget_issues//$'\n'/ } Restore unrelated fields and description sections byte-for-byte from unapproved_tickets.json."
    attempt=$((attempt + 1))
    continue
  fi

  normalized_tmp=$(mktemp)
  if _tickets_renumber_dependency_safe_order "$(cat "$tickets_file")" > "$normalized_tmp"; then
    normalized_tickets_json=$(cat "$normalized_tmp")
    rm -f "$normalized_tmp"
  else
    rm -f "$normalized_tmp"
    last_failure_reason="${TICKETS_RENUMBER_FAILURE_REASON:-invalid_ticket_shape_for_ordering}"
    last_failure_blocked_ticket_ids="${TICKETS_RENUMBER_BLOCKED_TICKET_IDS:-[]}"
    last_failure_remaining_dep_ids="${TICKETS_RENUMBER_REMAINING_DEP_IDS:-[]}"
    retry_feedback="Realign produced tickets.json that could not be normalized into dependency-safe order: ${last_failure_reason}. "
    if [[ "$last_failure_reason" == "missing_dependency" ]]; then
      retry_feedback+="Fix missing dependencies by removing or replacing dependency ids."
    elif [[ "$last_failure_reason" == "dependency_cycle" ]]; then
      retry_feedback+="Resolve dependency cycles before retry."
    else
      retry_feedback+="Fix invalid ticket structure before retry."
    fi
    if [[ "$attempt" -eq "$max_attempts" ]]; then
      record_realign_failure \
        "Realign produced tickets.json that could not be normalized into dependency-safe order: ${last_failure_reason}" \
        "$last_failure_blocked_ticket_ids" \
        "$last_failure_remaining_dep_ids" \
        "$last_failure_reason"
      _error "Realign produced tickets.json that could not be normalized into dependency-safe order: ${last_failure_reason}"
    fi
    attempt=$((attempt + 1))
    continue
  fi

  printf '%s\n' "$normalized_tickets_json" > "$tickets_file"
  _realign_apply_size_only_repairs "$tickets_file" "$approval_findings_json"
  _tickets_prune_invalid_dependency_gates "$(cat "$tickets_file")" > "${tickets_file}.tmp" && mv "${tickets_file}.tmp" "$tickets_file"

  contract_issues=$(_tickets_queue_contract_issues "$(cat "$tickets_file")")
  if [[ -n "$contract_issues" ]]; then
    last_failure_reason="invalid_ticket_contract"
    last_failure_blocked_ticket_ids='[]'
    last_failure_remaining_dep_ids='[]'
    if (( attempt == max_attempts )); then
      record_realign_failure "Realign produced an invalid tickets.json: ${contract_issues//$'\n'/ }"
      _error "Realign produced an invalid tickets.json: ${contract_issues//$'\n'/ }"
    fi
    retry_feedback="Realign produced tickets.json that does not meet queue contract: ${contract_issues//$'\n'/ }"
    attempt=$((attempt + 1))
    continue
  fi

  final_tickets_json=$(cat "$tickets_file")
  final_findings_json=$(_realign_heuristic_recommendations "$RUN_DIR" "$final_tickets_json" false "$approval_findings_json")
  if [[ "$(_realign_findings_issue_count "$final_findings_json")" -gt 0 ]]; then
    findings_summary=$(_render_realign_findings_markdown "$final_findings_json")
    last_failure_reason="invalid_realign_findings"
    last_failure_blocked_ticket_ids='[]'
    last_failure_remaining_dep_ids='[]'
    if (( attempt == max_attempts )); then
      _write_realign_flags "$final_findings_json"
      _outf '  WARNING: Realign completed with unresolved warnings. Review %s/realign-flags.md\n' "$RUN_DIR"
      break
    fi
    retry_feedback="Realign still has deterministic issues: ${findings_summary//$'\n'/ }"
    attempt=$((attempt + 1))
    continue
  fi

  break
done

if [[ -z "$normalized_tickets_json" ]]; then
  record_realign_failure "Realign failed after ${max_attempts} attempts: ${last_failure_reason:-failed}"
  _error "Realign failed after ${max_attempts} attempts: ${last_failure_reason:-failed}"
fi

printf '%s\n' "$realign_report" > "${RUN_DIR}/realign-report.md"
if ! dependency_amendments_json=$(_realign_dependency_amendments_json "$draft_tickets_file" "$tickets_file" "${RUN_DIR}/realign-report.md"); then
  _error "Realign could not build an unambiguous dependency and proof-ownership amendment audit."
fi
printf '%s\n' "$dependency_amendments_json" > "${RUN_DIR}/realign-dependency-amendments.json"
{
  printf '# Realign Dependency Amendments\n\n'
  if [[ "$(printf '%s' "$dependency_amendments_json" | jq 'length')" -eq 0 ]]; then
    printf -- '- No dependency or source-scope amendments.\n'
  else
    printf '%s' "$dependency_amendments_json" | jq -r '.[] | "- `" + .amendment_id + "` [" + .kind + "] " + .ticket_identity + ": " + .reason'
  fi
} > "${RUN_DIR}/realign-dependency-amendments.md"

if [[ -n "$final_findings_json" && "$(_realign_findings_issue_count "$final_findings_json")" -eq 0 ]]; then
  rm -f "${RUN_DIR}/realign-flags.json" "${RUN_DIR}/realign-flags.md"
fi

ticket_count=$(_tickets_count "$final_tickets_json")
final_tickets_normalized=$(printf '%s' "$final_tickets_json" | jq -c .)
if [[ "$final_tickets_normalized" == "$draft_tickets_normalized" ]]; then
  change_mode="approved_unchanged"
  changed_ids='[]'
else
  change_mode="patched"
  changed_ids=$(printf '%s' "$final_tickets_json" | jq -c '[.[].id]')
fi

if [[ -f "${RUN_DIR}/meta.json" ]]; then
  tmp=$(mktemp)
  realign_report_file=$(mktemp)
  printf '%s' "$realign_report" > "$realign_report_file"
  jq \
    --arg status "realign_complete" \
    --arg timestamp "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --rawfile summary "$realign_report_file" \
    --arg change_mode "$change_mode" \
    --argjson final_tickets "$ticket_count" \
    --argjson draft_tickets "$draft_ticket_count" \
    --argjson changed_ids "$changed_ids" \
    '.status = $status
     | .ticket_count = $final_tickets
     | .final_ticket_count = $final_tickets
     | .unapproved_ticket_count = (.unapproved_ticket_count // $draft_tickets)
     | .realign_change_mode = $change_mode
     | .realign = {
         status: "completed",
         summary: $summary,
         change_mode: $change_mode,
         draft_ticket_count: $draft_tickets,
         updated_ticket_count: $final_tickets,
         changed_ids: $changed_ids,
         timestamp: $timestamp
       }' "${RUN_DIR}/meta.json" > "$tmp" && mv "$tmp" "${RUN_DIR}/meta.json"
  rm -f "$realign_report_file"
fi
_write_execution_memory "$RUN_DIR"
realign_succeeded=1

if [[ "$json" == "1" ]]; then
  cat <<EOF
{
  "run_id": "$RUN_ID",
  "draft_tickets_file": "$draft_tickets_file",
  "tickets_file": "$tickets_file",
  "dependency_amendments_json": "${RUN_DIR}/realign-dependency-amendments.json",
  "dependency_amendments": "${RUN_DIR}/realign-dependency-amendments.md",
  "realign_report": "${RUN_DIR}/realign-report.md",
  "realign_flags_json": $(_pipeline_json_file_value "${RUN_DIR}/realign-flags.json"),
  "realign_flags": $(_pipeline_json_file_value "${RUN_DIR}/realign-flags.md"),
  "ticket_count": $ticket_count,
  "change_mode": "$change_mode",
  "status": "realign_complete"
}
EOF
else
  print_section "Realign complete"
  _outf '  Run ID:         %s\n' "$RUN_ID"
  _outf '  Draft queue:    %s\n' "$draft_tickets_file"
  _outf '  Final tickets:  %s\n' "$tickets_file"
  _outf '  Mode:           %s\n\n' "$change_mode"
  if [[ -f "${RUN_DIR}/realign-flags.json" && "$(jq 'length' "${RUN_DIR}/realign-flags.json")" -gt 0 ]]; then
    _outf '  WARNING: Review realign warnings: %s/realign-flags.md\n\n' "$RUN_DIR"
  fi
fi

exit 0
