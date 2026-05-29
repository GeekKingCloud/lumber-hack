#!/usr/bin/env bash
# check.sh — read-only run health reporting helpers for lumber-hack

if [[ -n "${_CHECK_SH_LOADED:-}" ]]; then
  return 0
fi
_CHECK_SH_LOADED=1

_check_normalize_run_selector() {
  local selector="${1:-latest}"

  case "$selector" in
    latest)
      printf 'latest\n'
      ;;
    ''|*[!0-9]*)
      return 1
      ;;
    *)
      printf '%03d\n' "$((10#$selector))"
      ;;
  esac
}

_check_select_run_readonly() {
  local selector="${1:-latest}"
  local run_id run_path

  if [[ "$selector" == "latest" ]]; then
    run_id="$(_latest_existing_run_id)"
    [[ -n "$run_id" ]] || _error "No runs found. Run 'lumberhack run' first."
    printf '%s\n' "$run_id"
    return 0
  fi

  run_path="${RUNS_DIR}/${selector}"
  [[ -d "$run_path" ]] || _error "Run ${selector} not found. Use 'lumberhack check latest' or choose an existing run."
  printf '%s\n' "$selector"
}

_check_append_json() {
  local current_json="$1"
  local item_json="$2"

  jq -nc --argjson current "$current_json" --argjson item "$item_json" '$current + [$item]'
}

_check_issue_json() {
  local category="$1"
  local severity="$2"
  local reason="$3"
  local summary="$4"
  local artifact="$5"
  local ticket_ids_json="${6:-[]}"
  local next_step="${7:-}"

  jq -nc \
    --arg category "$category" \
    --arg severity "$severity" \
    --arg reason "$reason" \
    --arg summary "$summary" \
    --arg artifact "$artifact" \
    --arg next_step "$next_step" \
    --argjson ticket_ids "$ticket_ids_json" \
    '{
      category: $category,
      severity: $severity,
      reason: $reason,
      summary: $summary,
      artifact: (if $artifact == "" then null else $artifact end),
      ticket_ids: $ticket_ids,
      recommended_next_step: (if $next_step == "" then null else $next_step end)
    }'
}

_check_file_json_type() {
  local run_id="$1"
  local filename="$2"
  local expected_type="$3"
  local issues_json="$4"
  local path="${RUNS_DIR}/${run_id}/${filename}"
  local issue_json

  [[ -f "$path" ]] || {
    printf '%s\n' "$issues_json"
    return 0
  }

  if ! jq -e --arg expected_type "$expected_type" 'type == $expected_type' "$path" >/dev/null 2>&1; then
    issue_json="$(_check_issue_json \
      artifact \
      error \
      invalid_json \
      "Invalid ${filename}: expected JSON ${expected_type}." \
      "$path" \
      '[]' \
      "Regenerate ${filename} for run ${run_id}.")"
    issues_json="$(_check_append_json "$issues_json" "$issue_json")"
  fi

  printf '%s\n' "$issues_json"
}

_check_required_file_json_type() {
  local run_id="$1"
  local filename="$2"
  local expected_type="$3"
  local producer_cmd="$4"
  local issues_json="$5"
  local path="${RUNS_DIR}/${run_id}/${filename}"
  local issue_json

  if [[ ! -f "$path" ]]; then
    issue_json="$(_check_issue_json \
      artifact \
      error \
      missing_artifact \
      "Missing ${filename}." \
      "$path" \
      '[]' \
      "Run ${producer_cmd}.")"
    _check_append_json "$issues_json" "$issue_json"
    return 0
  fi

  _check_file_json_type "$run_id" "$filename" "$expected_type" "$issues_json"
}

_check_artifact_files_json() {
  local run_id="$1"
  local run_dir="${RUNS_DIR}/${run_id}"

  jq -nc \
    --arg meta "${run_dir}/meta.json" \
    --arg project_context "${run_dir}/project_context.md" \
    --arg development_plan "${run_dir}/development_plan.md" \
    --arg execution_memory "${run_dir}/execution_memory.md" \
    --arg disciplines "${run_dir}/disciplines.json" \
    --arg slices "${run_dir}/slices.json" \
    --arg slice_flags_json "${run_dir}/slice-flags.json" \
    --arg slice_flags "${run_dir}/slice-flags.md" \
    --arg unapproved_tickets "${run_dir}/unapproved_tickets.json" \
    --arg ticket_flags_json "${run_dir}/ticket-flags.json" \
    --arg ticket_flags "${run_dir}/ticket-flags.md" \
    --arg ticket_contract_failures "${run_dir}/ticket-contract-failures.json" \
    --arg tickets "${run_dir}/tickets.json" \
    --arg realign_flags_json "${run_dir}/realign-flags.json" \
    --arg realign_flags "${run_dir}/realign-flags.md" \
    '{
      meta: $meta,
      project_context: $project_context,
      development_plan: $development_plan,
      execution_memory: $execution_memory,
      disciplines: $disciplines,
      slices: $slices,
      slice_flags_json: $slice_flags_json,
      slice_flags: $slice_flags,
      unapproved_tickets: $unapproved_tickets,
      ticket_flags_json: $ticket_flags_json,
      ticket_flags: $ticket_flags,
      ticket_contract_failures: $ticket_contract_failures,
      tickets: $tickets,
      realign_flags_json: $realign_flags_json,
      realign_flags: $realign_flags
    }'
}

_check_completed_steps_json() {
  local run_id="$1"
  local run_dir="${RUNS_DIR}/${run_id}"
  local steps='[]'

  [[ -f "${run_dir}/project_context.md" ]] && steps="$(jq -nc --argjson current "$steps" '$current + ["scan"]')"
  [[ -f "${run_dir}/development_plan.md" ]] && steps="$(jq -nc --argjson current "$steps" '$current + ["assess"]')"
  [[ -f "${run_dir}/disciplines.json" ]] && steps="$(jq -nc --argjson current "$steps" '$current + ["delegate"]')"
  [[ -f "${run_dir}/slices.json" ]] && steps="$(jq -nc --argjson current "$steps" '$current + ["slice"]')"
  [[ -f "${run_dir}/unapproved_tickets.json" ]] && steps="$(jq -nc --argjson current "$steps" '$current + ["ticket"]')"
  [[ -f "${run_dir}/tickets.json" ]] && steps="$(jq -nc --argjson current "$steps" '$current + ["realign"]')"
  if [[ -f "${run_dir}/meta.json" ]] && jq -e '(.apply.status // "") == "completed"' "${run_dir}/meta.json" >/dev/null 2>&1; then
    steps="$(jq -nc --argjson current "$steps" '$current + ["apply"]')"
  fi

  printf '%s\n' "$steps"
}

_check_status_for_run() {
  local run_id="$1"
  local run_dir="${RUNS_DIR}/${run_id}"
  local meta_file="${run_dir}/meta.json"

  if [[ ! -f "$meta_file" ]]; then
    printf 'missing_meta'
  elif jq -e . "$meta_file" >/dev/null 2>&1; then
    jq -r '.status // "run_created"' "$meta_file"
  else
    printf 'invalid_meta'
  fi
}

_check_next_step_for_status() {
  local run_id="$1"
  local status="$2"
  local run_dir="${RUNS_DIR}/${run_id}"

  case "$status" in
    assessment_needs_answers|questions_generated)
      printf 'lumberhack assess --answer --run %s' "$run_id"
      ;;
    scan_complete|validated|assess_complete)
      printf 'lumberhack run --run %s --skip scan,assess' "$run_id"
      ;;
    delegate_complete)
      printf 'lumberhack run --run %s --skip scan,assess,delegate' "$run_id"
      ;;
    slice_complete)
      printf 'lumberhack ticket --run %s' "$run_id"
      ;;
    ticket_complete)
      printf 'lumberhack realign --run %s' "$run_id"
      ;;
    realign_failed)
      printf 'Fix the reported ticket issue, then lumberhack realign --run %s' "$run_id"
      ;;
    realign_complete)
      printf 'lumberhack apply --run %s' "$run_id"
      ;;
    adapter_apply_complete|pipeline_complete)
      printf 'Review tickets in %s/tickets.json' "$run_dir"
      ;;
    invalid_meta|missing_meta)
      printf 'Inspect %s and rerun the failed stage.' "$run_dir"
      ;;
    *)
      if [[ -f "${run_dir}/tickets.json" ]]; then
        printf 'Review tickets in %s/tickets.json' "$run_dir"
      else
        printf 'lumberhack run --run %s' "$run_id"
      fi
      ;;
  esac
}

_check_report_flag_issues() {
  local source="$1"
  local path="$2"
  local issues_json="$3"
  local groups_json flat_json item_json ticket_ids_json summary details kind issue_json

  [[ -f "$path" ]] || {
    printf '%s\n' "$issues_json"
    return 0
  }
  jq -e . "$path" >/dev/null 2>&1 || {
    printf '%s\n' "$issues_json"
    return 0
  }

  groups_json="$(jq -c '.' "$path")"
  if jq -e 'type == "array" and any(.[]?; has("flags"))' "$path" >/dev/null 2>&1; then
    flat_json="$(_grouped_flags_flat_entries "$groups_json")"
  else
    flat_json="$groups_json"
  fi

  while IFS= read -r item_json; do
    [[ -n "$item_json" ]] || continue
    summary="$(printf '%s\n' "$item_json" | jq -r '.summary // .reason // "Planning warning"')"
    details="$(printf '%s\n' "$item_json" | jq -r '.details // .error // ""')"
    kind="$(printf '%s\n' "$item_json" | jq -r '.kind // "warning"')"
    ticket_ids_json="$(printf '%s\n' "$item_json" | jq -c '(.ticket_ids // (if .id then [.id] else [] end))')"
    issue_json="$(_check_issue_json \
      "$source" \
      warning \
      "$kind" \
      "$summary${details:+: $details}" \
      "$path" \
      "$ticket_ids_json" \
      "Review ${path}.")"
    issues_json="$(_check_append_json "$issues_json" "$issue_json")"
  done < <(printf '%s\n' "$flat_json" | jq -c '.[]?')

  printf '%s\n' "$issues_json"
}

_check_report_ticket_contract_failures() {
  local path="$1"
  local issues_json="$2"
  local item_json ticket_ids_json summary issue_json

  [[ -f "$path" ]] || {
    printf '%s\n' "$issues_json"
    return 0
  }
  jq -e 'type == "array"' "$path" >/dev/null 2>&1 || {
    printf '%s\n' "$issues_json"
    return 0
  }

  while IFS= read -r item_json; do
    [[ -n "$item_json" ]] || continue
    ticket_ids_json="$(printf '%s\n' "$item_json" | jq -c 'if (.starting_id // null) then [.starting_id] elif (.ticket_id // null) then [.ticket_id] else [] end')"
    summary="$(printf '%s\n' "$item_json" | jq -r '(.discipline // "Ticket") + " / " + (.slice // "unknown slice") + ": " + (.contract_issues // "ticket contract failure")')"
    issue_json="$(_check_issue_json \
      ticket \
      error \
      ticket_contract_failure \
      "$summary" \
      "$path" \
      "$ticket_ids_json" \
      "Run lumberhack realign --run ${RUN_ID:-latest} or regenerate the affected ticket.")"
    issues_json="$(_check_append_json "$issues_json" "$issue_json")"
  done < <(jq -c '.[]?' "$path")

  printf '%s\n' "$issues_json"
}

_check_report_ticket_contract_issues() {
  local path="$1"
  local issues_json="$2"
  local issue_line ticket_ids_json ticket_id issue_json

  [[ -f "$path" ]] || {
    printf '%s\n' "$issues_json"
    return 0
  }
  jq -e 'type == "array"' "$path" >/dev/null 2>&1 || {
    printf '%s\n' "$issues_json"
    return 0
  }

  while IFS= read -r issue_line; do
    [[ -n "$issue_line" ]] || continue
    ticket_ids_json='[]'
    if [[ "$issue_line" =~ Ticket[[:space:]]#([0-9]+) ]]; then
      ticket_id="${BASH_REMATCH[1]}"
      ticket_ids_json="$(jq -nc --argjson id "$ticket_id" '[$id]')"
    fi
    issue_json="$(_check_issue_json \
      tickets \
      error \
      invalid_ticket_contract \
      "$issue_line" \
      "$path" \
      "$ticket_ids_json" \
      "Run lumberhack realign --run ${RUN_ID:-latest} or repair ${path}.")"
    issues_json="$(_check_append_json "$issues_json" "$issue_json")"
  done < <(_tickets_queue_contract_issues "$(cat "$path")")

  printf '%s\n' "$issues_json"
}

_check_report_ticket_dependency_issues() {
  local path="$1"
  local issues_json="$2"
  local item_json ticket_id missing_json summary issue_json

  [[ -f "$path" ]] || {
    printf '%s\n' "$issues_json"
    return 0
  }
  jq -e 'type == "array"' "$path" >/dev/null 2>&1 || {
    printf '%s\n' "$issues_json"
    return 0
  }

  while IFS= read -r item_json; do
    [[ -n "$item_json" ]] || continue
    ticket_id="$(printf '%s\n' "$item_json" | jq -r '.id')"
    missing_json="$(printf '%s\n' "$item_json" | jq -c '.missing_dependencies')"
    summary="Ticket #${ticket_id} references missing dependencies: $(printf '%s\n' "$missing_json" | jq -r 'join(", ")')"
    issue_json="$(_check_issue_json \
      tickets \
      error \
      missing_ticket_dependency \
      "$summary" \
      "$path" \
      "$(jq -nc --argjson id "$ticket_id" '[$id]')" \
      "Run lumberhack realign --run ${RUN_ID:-latest} or repair ${path}.")"
    issues_json="$(_check_append_json "$issues_json" "$issue_json")"
  done < <(jq -c '
    [.[].id] as $ids
    | .[]
    | [(.dependencies // [])[] | select(($ids | index(.)) == null)] as $missing
    | select(($missing | length) > 0)
    | {id: .id, missing_dependencies: $missing}
  ' "$path")

  printf '%s\n' "$issues_json"
}

_check_meta_failure_issue() {
  local run_id="$1"
  local status="$2"
  local issues_json="$3"
  local meta_file="${RUNS_DIR}/${run_id}/meta.json"
  local issue_json summary reason ticket_ids_json

  [[ -f "$meta_file" ]] || {
    issue_json="$(_check_issue_json \
      run \
      error \
      missing_meta \
      "Run ${run_id} is missing meta.json." \
      "$meta_file" \
      '[]' \
      "Inspect ${RUNS_DIR}/${run_id} and rerun the failed stage.")"
    _check_append_json "$issues_json" "$issue_json"
    return 0
  }

  jq -e . "$meta_file" >/dev/null 2>&1 || {
    issue_json="$(_check_issue_json \
      run \
      error \
      invalid_meta \
      "Run ${run_id} has invalid meta.json." \
      "$meta_file" \
      '[]' \
      "Repair or recreate meta.json, then rerun the failed stage.")"
    _check_append_json "$issues_json" "$issue_json"
    return 0
  }

  case "$status" in
    *_failed)
      reason="$(jq -r '.realign.reason // .apply.reason // .reason // "stage_failed"' "$meta_file")"
      summary="$(jq -r '.realign.error // .apply.error // .error // ("Run status is " + (.status // "failed"))' "$meta_file")"
      ticket_ids_json="$(jq -c '.realign.blocked_ticket_ids // .blocked_ticket_ids // []' "$meta_file")"
      issue_json="$(_check_issue_json \
        run \
        error \
        "$reason" \
        "$summary" \
        "$meta_file" \
        "$ticket_ids_json" \
        "$(_check_next_step_for_status "$run_id" "$status")")"
      issues_json="$(_check_append_json "$issues_json" "$issue_json")"
      ;;
  esac

  printf '%s\n' "$issues_json"
}

_check_next_steps_json() {
  local run_id="$1"
  local status="$2"
  local issues_json="$3"
  local default_step

  default_step="$(_check_next_step_for_status "$run_id" "$status")"
  jq -nc \
    --arg run_id "$run_id" \
    --arg default_step "$default_step" \
    --argjson issues "$issues_json" \
    '(
      [
        $issues[]
        | select((.recommended_next_step // "") != "")
        | {
            ticket_ids: (.ticket_ids // []),
            category: .category,
            severity: .severity,
            reason: .reason,
            command: .recommended_next_step
          }
      ]
    ) as $issue_steps
    | if ($issue_steps | length) > 0 then
        $issue_steps
      else
        [{ticket_ids: [], category: "run", severity: "info", reason: "next_step", command: $default_step}]
      end'
}

_check_report_json() {
  local run_id="$1"
  local run_dir="${RUNS_DIR}/${run_id}"
  local meta_file="${run_dir}/meta.json"
  local status completed_steps_json files_json issues_json next_steps_json ticket_file

  [[ -d "$run_dir" ]] || _error "Run ${run_id} not found."

  status="$(_check_status_for_run "$run_id")"
  completed_steps_json="$(_check_completed_steps_json "$run_id")"
  files_json="$(_check_artifact_files_json "$run_id")"
  issues_json='[]'

  issues_json="$(_check_meta_failure_issue "$run_id" "$status" "$issues_json")"
  issues_json="$(_check_file_json_type "$run_id" "meta.json" "object" "$issues_json")"
  issues_json="$(_check_file_json_type "$run_id" "disciplines.json" "array" "$issues_json")"
  issues_json="$(_check_file_json_type "$run_id" "slices.json" "array" "$issues_json")"
  issues_json="$(_check_file_json_type "$run_id" "slice-flags.json" "array" "$issues_json")"
  issues_json="$(_check_file_json_type "$run_id" "unapproved_tickets.json" "array" "$issues_json")"
  issues_json="$(_check_file_json_type "$run_id" "ticket-flags.json" "array" "$issues_json")"
  issues_json="$(_check_file_json_type "$run_id" "ticket-contract-failures.json" "array" "$issues_json")"
  issues_json="$(_check_required_file_json_type "$run_id" "tickets.json" "array" "lumberhack realign --run ${run_id}" "$issues_json")"
  issues_json="$(_check_file_json_type "$run_id" "realign-flags.json" "array" "$issues_json")"

  issues_json="$(_check_report_flag_issues slice "${run_dir}/slice-flags.json" "$issues_json")"
  issues_json="$(_check_report_flag_issues ticket "${run_dir}/ticket-flags.json" "$issues_json")"
  issues_json="$(_check_report_flag_issues realign "${run_dir}/realign-flags.json" "$issues_json")"
  issues_json="$(_check_report_ticket_contract_failures "${run_dir}/ticket-contract-failures.json" "$issues_json")"

  ticket_file="${run_dir}/tickets.json"
  issues_json="$(_check_report_ticket_dependency_issues "$ticket_file" "$issues_json")"
  issues_json="$(_check_report_ticket_contract_issues "$ticket_file" "$issues_json")"

  next_steps_json="$(_check_next_steps_json "$run_id" "$status" "$issues_json")"

  jq -nc \
    --arg run_id "$run_id" \
    --arg run_dir "$run_dir" \
    --arg meta_file "$meta_file" \
    --arg status "$status" \
    --argjson completed_steps "$completed_steps_json" \
    --argjson files "$files_json" \
    --argjson issues "$issues_json" \
    --argjson next_steps "$next_steps_json" \
    '{
      ok: true,
      run_id: $run_id,
      run_dir: $run_dir,
      meta_file: $meta_file,
      status: $status,
      completed_steps: $completed_steps,
      files: $files,
      issue_count: ($issues | length),
      error_count: ([ $issues[] | select(.severity == "error") ] | length),
      warning_count: ([ $issues[] | select(.severity == "warning") ] | length),
      issues: $issues,
      next_steps: $next_steps
    }'
}

_check_reports_root() {
  local run_id="$1"
  printf '%s/check_reports\n' "${RUNS_DIR}/${run_id}"
}

_check_latest_report_dir() {
  local run_id="$1"
  local root report_dir

  root="$(_check_reports_root "$run_id")"
  [[ -d "$root" ]] || return 1
  report_dir="$(find "$root" -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9]' 2>/dev/null | while IFS= read -r dir; do
    [[ -s "$dir/report.md" ]] && printf '%s\n' "$dir"
  done | sort | tail -n 1)"
  [[ -n "$report_dir" ]] || return 1
  printf '%s\n' "$report_dir"
}

_check_next_report_dir() {
  local run_id="$1"
  local root latest_name next_id

  root="$(_check_reports_root "$run_id")"
  mkdir -p "$root"
  latest_name="$(find "$root" -mindepth 1 -maxdepth 1 -type d -name '[0-9][0-9][0-9]' 2>/dev/null | sed 's#.*/##' | sort | tail -n 1)"
  if [[ -z "$latest_name" ]]; then
    next_id="001"
  else
    next_id="$(printf '%03d' "$((10#$latest_name + 1))")"
  fi
  printf '%s/%s\n' "$root" "$next_id"
}

_check_agent_report_prompt() {
  local run_id="$1"
  local report_json="$2"

  cat <<EOF
# lumber-hack Check Report

Task kind: check_report

Analyze the lumber-hack run artifacts and produce a concise human-readable diagnostic report.

Do not modify files.
Do not rerun lumber-hack commands.
Focus on:
- current run status
- the clearest failures or warnings
- affected tickets, if any
- likely cause
- exact recommended next steps

## Run

- Run ID: ${run_id}
- Run directory: ${RUNS_DIR}/${run_id}

## Deterministic Check JSON

\`\`\`json
${report_json}
\`\`\`
EOF
}

_check_agent_fix_prompt() {
  local run_id="$1"
  local report_file="$2"
  local report_json="$3"

  cat <<EOF
# lumber-hack Check Fix

Task kind: check_fix

Use the existing check report and run artifacts to attempt the safest concrete fix.

Read the check report first:

${report_file}

Rules:
- Do not rebuild the check report.
- Make only changes that directly address the diagnosed issue.
- Prefer repairing run artifacts or project files over broad rewrites.
- If the fix requires an external service or human decision, do not fake it; report the blocker.
- End with a concise summary of what changed, what was not changed, and what command should be run next.

## Run

- Run ID: ${run_id}
- Run directory: ${RUNS_DIR}/${run_id}

## Deterministic Check JSON

\`\`\`json
${report_json}
\`\`\`
EOF
}

_check_generate_agent_report() {
  local run_id="$1"
  local report_json="$2"
  local report_dir="$3"
  local report_file input_file prompt response

  mkdir -p "$report_dir"
  report_file="${report_dir}/report.md"
  input_file="${report_dir}/input.json"
  printf '%s\n' "$report_json" > "$input_file"
  prompt="$(_check_agent_report_prompt "$run_id" "$report_json")"
  response="$(_coding_agent_run "inspect" "$PROJECT_ROOT" "$prompt" "" "check")"
  printf '%s\n' "$response" > "$report_file"
}

_check_ensure_agent_report_json() {
  local run_id="$1"
  local report_json="$2"
  local reuse_existing="${3:-false}"
  local report_dir reused=false report_file input_file

  if [[ "$reuse_existing" == "true" ]] && report_dir="$(_check_latest_report_dir "$run_id")"; then
    reused=true
  else
    report_dir="$(_check_next_report_dir "$run_id")"
    _check_generate_agent_report "$run_id" "$report_json" "$report_dir"
  fi

  report_file="${report_dir}/report.md"
  input_file="${report_dir}/input.json"
  jq -nc \
    --arg dir "$report_dir" \
    --arg report_file "$report_file" \
    --arg input_file "$input_file" \
    --argjson reused "$reused" \
    '{dir:$dir, report_file:$report_file, input_file:$input_file, reused:$reused}'
}

_check_run_agent_fix_json() {
  local run_id="$1"
  local report_json="$2"
  local report_meta_json="$3"
  local report_dir report_file fix_file prompt response

  report_dir="$(printf '%s\n' "$report_meta_json" | jq -r '.dir')"
  report_file="$(printf '%s\n' "$report_meta_json" | jq -r '.report_file')"
  fix_file="${report_dir}/fix.md"
  prompt="$(_check_agent_fix_prompt "$run_id" "$report_file" "$report_json")"
  response="$(_coding_agent_run "execute" "$PROJECT_ROOT" "$prompt" "" "check")"
  printf '%s\n' "$response" > "$fix_file"

  jq -nc \
    --arg fix_file "$fix_file" \
    '{fix_file:$fix_file}'
}

_print_check_report() {
  local report_json="$1"

  print_banner "lumber-hack check"
  _outf '  Run ID: %s\n' "$(printf '%s\n' "$report_json" | jq -r '.run_id')"
  _outf '  Run directory: %s\n' "$(printf '%s\n' "$report_json" | jq -r '.run_dir')"
  _outf '  Status: %s\n' "$(printf '%s\n' "$report_json" | jq -r '.status')"
  _outf '  Completed steps: %s\n' "$(printf '%s\n' "$report_json" | jq -r '.completed_steps | if length == 0 then "none" else join(", ") end')"
  _outf '  Errors: %s\n' "$(printf '%s\n' "$report_json" | jq -r '.error_count')"
  _outf '  Warnings: %s\n\n' "$(printf '%s\n' "$report_json" | jq -r '.warning_count')"
  if [[ "$(printf '%s\n' "$report_json" | jq -r 'has("check_report")')" == "true" ]]; then
    _outf '  Check report: %s\n\n' "$(printf '%s\n' "$report_json" | jq -r '.check_report.report_file')"
  fi
  if [[ "$(printf '%s\n' "$report_json" | jq -r 'has("fix")')" == "true" ]]; then
    _outf '  Fix report: %s\n\n' "$(printf '%s\n' "$report_json" | jq -r '.fix.fix_file')"
  fi

  _print_check_issues "$report_json"
  _print_check_next_steps "$report_json"
}

_print_check_issues() {
  local report_json="$1"
  local issue_count

  issue_count="$(printf '%s\n' "$report_json" | jq '.issues | length')"
  if [[ "$issue_count" -eq 0 ]]; then
    _outf '  Issues: none\n'
    return 0
  fi

  print_section "Issues"
  printf '%s\n' "$report_json" | jq -r '
    .issues[]
    | "  " + (.severity | ascii_upcase) + " " + (.category // "issue")
      + (if ((.ticket_ids // []) | length) > 0 then " tickets " + (((.ticket_ids // []) | map("#" + tostring)) | join(", ")) else "" end)
      + "\n    Reason: " + (.reason // "unknown")
      + "\n    Summary: " + (.summary // "No summary captured.")
      + (if ((.artifact // "") != "") then "\n    Artifact: " + .artifact else "" end)
      + (if ((.recommended_next_step // "") != "") then "\n    Next: " + .recommended_next_step else "" end)
      + "\n"
  ' | while IFS= read -r line; do
    _outf '%s\n' "$line"
  done
}

_print_check_next_steps() {
  local report_json="$1"
  local next_count

  next_count="$(printf '%s\n' "$report_json" | jq '.next_steps | length')"
  [[ "$next_count" -gt 0 ]] || return 0

  print_section "Recommended Steps"
  printf '%s\n' "$report_json" | jq -r '
    .next_steps[]
    | if ((.ticket_ids // []) | length) > 0 then
        "  - Tickets " + (((.ticket_ids // []) | map("#" + tostring)) | join(", ")) + ": " + .command
      else
        "  - " + .command
      end
  ' | while IFS= read -r line; do
    _outf '%s\n' "$line"
  done
}
