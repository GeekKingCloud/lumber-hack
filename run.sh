#!/usr/bin/env bash
# run.sh — Full pipeline: scan -> assess -> delegate -> slice -> ticket -> realign -> apply
#
# Usage:
#   lumberhack run [concept]
#   lumberhack run --run latest
#   lumberhack run --scan-from docs --assess-from designs [concept]
#   lumberhack run --skip scan,assess delegate [concept]
#
# Aliases: hew, execute
#
# Options:
#   --run <id|latest>  Resume an existing run instead of creating a new one
#   --skip <stages>    Skip existing stages; accepts comma and space separated stage names
#   --scan-from <path> Add local current-state source material for scan; repeat for multiple sources
#   --assess-from <path>
#                      Add local future-state source material for assess; repeat for multiple sources
#   --assume           Let assess auto-answer its own questions with a coding agent
#
# Options (Output):
#   --json             Output JSON with file paths and executed/skipped steps

# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/helpers.sh"

_json_array() {
  if [[ "$#" -eq 0 ]]; then
    printf '[]'
  else
    printf '%s\n' "$@" | jq -R . | jq -s .
  fi
}

_run_valid_stage() {
  case "$1" in
    scan|assess|delegate|slice|ticket|realign|apply) return 0 ;;
    *) return 1 ;;
  esac
}

_run_normalize_stage() {
  printf '%s' "$1"
}

_run_split_stage_token() {
  local token="$1"
  tr ',' '\n' <<< "$token" | awk 'NF'
}

_run_token_is_stage_list() {
  local part
  while IFS= read -r part; do
    _run_valid_stage "$part" || return 1
  done < <(_run_split_stage_token "$1")
}

_run_add_skip_token() {
  local token="$1"
  local part
  while IFS= read -r part; do
    [[ -n "$part" ]] || continue
    _run_valid_stage "$part" || _error "Unknown stage for --skip: $part"
    SKIP_MAP["$(_run_normalize_stage "$part")"]=1
  done < <(_run_split_stage_token "$token")
}

_run_is_skipped() {
  [[ "${SKIP_MAP[$1]:-0}" == "1" ]]
}

_run_require_skip_artifact() {
  local stage="$1"

  case "$stage" in
    scan)
      _require_run_artifact "project_context.md" "lumberhack scan" > /dev/null
      ;;
    assess)
      _require_run_artifact "development_plan.md" "lumberhack assess --run ${RUN_ID}" > /dev/null
      ;;
    delegate)
      _pipeline_require_json_artifact "disciplines.json" "lumberhack delegate --run ${RUN_ID}" "array" > /dev/null
      ;;
    slice)
      _pipeline_require_json_artifact "slices.json" "lumberhack slice --run ${RUN_ID}" "array" > /dev/null
      _pipeline_require_json_artifact "slice-flags.json" "lumberhack slice --run ${RUN_ID}" "array" > /dev/null
      ;;
    ticket)
      _pipeline_require_json_artifact "unapproved_tickets.json" "lumberhack ticket --run ${RUN_ID}" "array" > /dev/null
      _pipeline_require_ticket_flags_artifact
      ;;
    realign)
      _pipeline_require_json_artifact "tickets.json" "lumberhack realign --run ${RUN_ID}" "array" > /dev/null
      ;;
    apply)
      :
      ;;
  esac
}

_run_stage_artifact_complete() {
  local stage="$1"

  case "$stage" in
    assess)
      [[ -f "${RUN_DIR}/development_plan.md" ]]
      ;;
    delegate)
      [[ -f "${RUN_DIR}/disciplines.json" ]] && jq -e 'type == "array" and length > 0' "${RUN_DIR}/disciplines.json" > /dev/null 2>&1
      ;;
    slice)
      [[ -f "${RUN_DIR}/disciplines.json" && -f "${RUN_DIR}/slices.json" && -f "${RUN_DIR}/slice-flags.json" ]] || return 1
      jq -e --slurpfile disciplines "${RUN_DIR}/disciplines.json" '
        . as $slices |
        type == "array" and length > 0 and
        all($disciplines[0][]; .discipline as $discipline | any($slices[]; .discipline == $discipline))
      ' "${RUN_DIR}/slices.json" > /dev/null 2>&1
      ;;
    ticket)
      [[ -f "${RUN_DIR}/slices.json" && -f "${RUN_DIR}/unapproved_tickets.json" && -f "${RUN_DIR}/ticket-sources.json" ]] || return 1
      _pipeline_require_ticket_flags_artifact > /dev/null 2>&1 || return 1
      jq -e --slurpfile slices "${RUN_DIR}/slices.json" '
        . as $sources |
        type == "array" and length > 0 and
        all($slices[0][]; .discipline as $discipline | .slice as $slice | any($sources[]; .discipline == $discipline and .slice == $slice))
      ' "${RUN_DIR}/ticket-sources.json" > /dev/null 2>&1
      ;;
    realign)
      [[ -f "${RUN_DIR}/tickets.json" ]] && jq -e 'type == "array" and length > 0' "${RUN_DIR}/tickets.json" > /dev/null 2>&1
      ;;
    apply)
      [[ -f "${RUN_DIR}/meta.json" ]] && jq -e '.apply.status == "completed"' "${RUN_DIR}/meta.json" > /dev/null 2>&1
      ;;
    *)
      return 1
      ;;
  esac
}

_run_should_use_existing_stage() {
  local stage="$1"

  if _run_is_skipped "$stage"; then
    return 0
  fi

  [[ -n "$run_selector" ]] || return 1
  if [[ "$stage" == "assess" && "$assume_mode" -eq 1 ]] && ! _assessment_is_delegatable "${RUN_DIR}/development_plan.md"; then
    return 1
  fi

  _run_stage_artifact_complete "$stage"
}

_run_discipline_has_slices() {
  local discipline="$1"

  [[ -f "${RUN_DIR}/slices.json" ]] || return 1
  jq -e --arg discipline "$discipline" 'any(.[]; .discipline == $discipline)' "${RUN_DIR}/slices.json" > /dev/null 2>&1
}

_run_slice_has_ticket() {
  local discipline="$1"
  local slice_name="$2"

  [[ -f "${RUN_DIR}/unapproved_tickets.json" && -f "${RUN_DIR}/ticket-sources.json" ]] || return 1
  jq -e --arg discipline "$discipline" --arg slice "$slice_name" '
    any(.[]; .discipline == $discipline and .slice == $slice)
  ' "${RUN_DIR}/ticket-sources.json" > /dev/null 2>&1
}

_run_stage() {
  local stage="$1"
  shift
  _outf '  START %s (run %s)\n' "$stage" "${RUN_ID:-new}"
  if ! _pipeline_stage_cmd "$stage" "$@"; then
    _error "${stage} failed. See ${_PIPELINE_LAST_STAGE_LOG:-.lumber-hack/runs/${RUN_ID:-latest}/logs/${stage}.log}"
  fi
  _outf '  FINISH %s (run %s)\n\n' "$stage" "${RUN_ID:-unknown}"
}

declare -A SKIP_MAP=()
run_selector=""
concept_parts=()
assume_mode=0
json=0
quiet=0
skip_seen=0
scan_source_inputs=()
assess_source_inputs=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      _show_help "${BASH_SOURCE[0]}"
      exit 0 ;;
    --run)
      [[ $# -lt 2 ]] && _error "--run requires a value (latest or 3-digit run ID)"
      run_selector="$2"
      shift 2 ;;
    --skip)
      [[ "$skip_seen" -eq 1 ]] && _error "--skip may only be provided once"
      skip_seen=1
      shift
      consumed=0
      while [[ $# -gt 0 && "$1" != --* ]]; do
        if _run_token_is_stage_list "$1"; then
          _run_add_skip_token "$1"
          consumed=$((consumed + 1))
          shift
        else
          break
        fi
      done
      [[ "$consumed" -eq 0 ]] && _error "--skip requires at least one stage"
      ;;
    --scan-from)
      [[ $# -ge 2 && "${2:-}" != --* ]] || _error "Missing value for $1"
      scan_source_inputs+=("$2")
      shift 2 ;;
    --assess-from)
      [[ $# -ge 2 && "${2:-}" != --* ]] || _error "Missing value for $1"
      assess_source_inputs+=("$2")
      shift 2 ;;
    --assume)
      assume_mode=1
      shift ;;
    --quiet|-q)
      quiet=1
      shift ;;
    --json)
      json=1
      shift ;;
    -j)
      _error "unknown option for run: $1" ;;
    --force|--noassess|--nodelegate|--nogenerate|--noapply)
      _error "unknown option for run: $1" ;;
    -*)
      _error "unknown option for run: $1" ;;
    *)
      concept_parts+=("$1")
      shift ;;
  esac
done

_setup
_configure_output_mode "$quiet" "$json"

concept="${concept_parts[*]:-}"
executed_steps=()
skipped_steps=()
pipeline_status="pipeline_complete"
assessment_artifact_exists=0

print_banner "lumber-hack run — Full Pipeline"

run_is_interactive=0
if _stdin_is_tty && [[ "$json" != "1" ]]; then
  run_is_interactive=1
fi

if [[ -n "$run_selector" && "$run_selector" == "latest" && -n "$(_latest_existing_run_id)" ]]; then
  latest_id="$(_latest_existing_run_id)"
  [[ -f "${LH_DIR}/runs/${latest_id}/development_plan.md" ]] && assessment_artifact_exists=1
  [[ -z "${concept//[[:space:]]/}" ]] && \
    concept=$(_jq_text '.concept // empty' "${LH_DIR}/runs/${latest_id}/meta.json" 2>/dev/null || true)
elif [[ -n "$run_selector" ]]; then
  [[ -f "${LH_DIR}/runs/${run_selector}/development_plan.md" ]] && assessment_artifact_exists=1
  [[ -z "${concept//[[:space:]]/}" && -f "${LH_DIR}/runs/${run_selector}/meta.json" ]] && \
    concept=$(_jq_text '.concept // empty' "${LH_DIR}/runs/${run_selector}/meta.json" 2>/dev/null || true)
fi

if [[ "${#scan_source_inputs[@]}" -gt 0 && ( -n "$run_selector" || "${SKIP_MAP[scan]:-0}" == "1" ) ]]; then
  _error "--scan-from can only be used when run will execute scan"
fi

if [[ "${#assess_source_inputs[@]}" -gt 0 && "${SKIP_MAP[assess]:-0}" == "1" ]]; then
  _error "--assess-from can only be used when run will execute assess"
fi

if [[ "$run_is_interactive" == "1" && -z "${concept//[[:space:]]/}" && "${SKIP_MAP[assess]:-0}" != "1" ]]; then
  printf 'This guided run will scan the current project and ask for the future-state idea.\n' >&2
  while [[ -z "${concept//[[:space:]]/}" ]]; do
    concept="$(ask "What should lumber-hack build or plan?")"
    if [[ -z "${concept//[[:space:]]/}" ]]; then
      printf 'A future-state idea is required before assessment can run.\n' >&2
    fi
  done
fi

if [[ "$run_is_interactive" == "1" && -z "$run_selector" && "${SKIP_MAP[scan]:-0}" != "1" ]]; then
  printf 'Project root to scan: %s\n' "$PROJECT_ROOT" >&2
  if ! ask_yn "Scan this project root now?" "y"; then
    _error "Run cancelled before scan"
  fi
  if [[ "${#scan_source_inputs[@]}" -eq 0 ]]; then
    printf 'Add optional local current-state sources for scan. Leave blank to continue.\n' >&2
    while true; do
      source_path="$(ask "Scan source path")"
      [[ -z "${source_path//[[:space:]]/}" ]] && break
      scan_source_inputs+=("$source_path")
    done
  fi
  if [[ "${#assess_source_inputs[@]}" -eq 0 && "${SKIP_MAP[assess]:-0}" != "1" ]]; then
    printf 'Add optional local future-state sources for assess. Leave blank to continue.\n' >&2
    while true; do
      source_path="$(ask "Assess source path")"
      [[ -z "${source_path//[[:space:]]/}" ]] && break
      assess_source_inputs+=("$source_path")
    done
  fi
fi

if [[ -z "${concept//[[:space:]]/}" && "$run_is_interactive" != "1" && "${SKIP_MAP[assess]:-0}" != "1" && "$assessment_artifact_exists" != "1" ]]; then
  _error "run needs a concept for assessment in non-interactive mode. Pass one as an argument or run interactively."
fi

_acquire_project_command_lock "run"

if [[ -n "$run_selector" ]]; then
  _select_run "$run_selector"
else
  if _run_is_skipped scan; then
    _use_run latest
  else
    scan_args=()
    for source_path in "${scan_source_inputs[@]}"; do
      scan_args+=(--from "$source_path")
    done
    _outf '  START scan\n'
    if ! _pipeline_stage_cmd "scan" "${scan_args[@]}"; then
      _error "Scan failed. See ${_PIPELINE_LAST_STAGE_LOG:-.lumber-hack/runs/latest/logs/scan.log}"
    fi
    _use_latest_run
    executed_steps+=("scan")
    _outf '  FINISH scan (run %s)\n\n' "$RUN_ID"
  fi
fi

if _run_is_skipped scan || [[ -n "$run_selector" ]]; then
  _run_require_skip_artifact scan
  skipped_steps+=("scan")
fi

if _run_should_use_existing_stage assess; then
  _run_require_skip_artifact assess
  skipped_steps+=("assess")
  _outf '  SKIP assess: using existing development_plan.md\n\n'
else
  assess_args=(--run "$RUN_ID")
  [[ "$assume_mode" -eq 1 ]] && assess_args+=(--assume)
  for source_path in "${assess_source_inputs[@]}"; do
    assess_args+=(--from "$source_path")
  done
  [[ -n "$concept" ]] && assess_args+=("$concept")
  _outf '  START assess (run %s)\n' "$RUN_ID"
  if ! _pipeline_stage_cmd "assess" "${assess_args[@]}"; then
    if [[ ! -f "${RUN_DIR}/development_plan.md" ]]; then
      _error "assess failed. See ${_PIPELINE_LAST_STAGE_LOG:-.lumber-hack/runs/${RUN_ID}/logs/assess.log}"
    fi
    assess_stage_status=$(_assessment_status "${RUN_DIR}/development_plan.md")
    assess_stage_unanswered=$(_assessment_unanswered_count "${RUN_DIR}/development_plan.md")
    case "$assess_stage_status" in
      questions_generated|assessment_budget_reached|assessment_needs_decision)
        :
        ;;
      *)
        if [[ "$assess_stage_unanswered" -eq 0 ]]; then
          _error "assess failed. See ${_PIPELINE_LAST_STAGE_LOG:-.lumber-hack/runs/${RUN_ID}/logs/assess.log}"
        fi
        ;;
    esac
  fi
  _outf '  FINISH assess (run %s)\n\n' "$RUN_ID"
  executed_steps+=("assess")
fi

if ! _assessment_is_delegatable "${RUN_DIR}/development_plan.md"; then
  unanswered=$(_assessment_unanswered_count "${RUN_DIR}/development_plan.md")
  assessment_status=$(_assessment_status "${RUN_DIR}/development_plan.md")
  if [[ "$assessment_status" == "assessment_budget_reached" ]]; then
    pipeline_status="assessment_budget_reached"
    _outf '  Assessment reached its interview budget. Next: lumberhack assess --answer --run %s\n\n' "$RUN_ID"
  elif [[ "$assessment_status" == "assessment_needs_decision" ]]; then
    pipeline_status="assessment_needs_decision"
    _outf '  Assessment needs review before downstream planning. Next: lumberhack assess --run %s\n\n' "$RUN_ID"
  elif [[ "$unanswered" -gt 0 ]]; then
    pipeline_status="assessment_needs_answers"
    _outf '  Assessment needs %s answer(s). Next: lumberhack assess --answer --run %s\n\n' "$unanswered" "$RUN_ID"
  else
    pipeline_status="assessment_not_ready"
    _outf '  Assessment is not validated yet. Next: lumberhack assess --run %s\n\n' "$RUN_ID"
  fi
fi

if [[ "$pipeline_status" == "assessment_needs_answers" || "$pipeline_status" == "assessment_budget_reached" || "$pipeline_status" == "assessment_not_ready" || "$pipeline_status" == "assessment_needs_decision" ]]; then
  skipped_steps+=("delegate" "slice" "ticket" "realign" "apply")
else
  if _run_should_use_existing_stage delegate; then
    _run_require_skip_artifact delegate
    skipped_steps+=("delegate")
    _outf '  SKIP delegate: using existing disciplines.json\n\n'
  else
    _pipeline_require_delegate_inputs
    _run_stage "delegate" --run "$RUN_ID"
    executed_steps+=("delegate")
  fi

  if _run_should_use_existing_stage slice; then
    _run_require_skip_artifact slice
    skipped_steps+=("slice")
    _outf '  SKIP slice: using existing slices.json and slice-flags.json\n\n'
  else
    _pipeline_require_slice_inputs
    while IFS= read -r discipline; do
      [[ -z "$discipline" ]] && continue
      if [[ -n "$run_selector" ]] && _run_discipline_has_slices "$discipline"; then
        _outf '  Slice loop skip: %s already has slice coverage\n' "$discipline"
        continue
      fi
      _outf '  Slice loop start: %s\n' "$discipline"
      _run_stage "slice" --run "$RUN_ID" --discipline "$discipline"
      _outf '  Slice loop finish: %s\n' "$discipline"
    done < <(_jq_text '.[] | .discipline' "${RUN_DIR}/disciplines.json")
    executed_steps+=("slice")
  fi

  if _run_should_use_existing_stage ticket; then
    _run_require_skip_artifact ticket
    skipped_steps+=("ticket")
    _outf '  SKIP ticket: using existing unapproved_tickets.json and ticket flags\n\n'
  else
    _pipeline_require_ticket_inputs
    while IFS= read -r slice_json; do
      [[ -z "$slice_json" ]] && continue
      discipline=$(printf '%s' "$slice_json" | _jq_text '.discipline')
      slice_name=$(printf '%s' "$slice_json" | _jq_text '.slice')
      if [[ -n "$run_selector" ]] && _run_slice_has_ticket "$discipline" "$slice_name"; then
        _outf '  Ticket loop skip: %s / %s already has ticket coverage\n' "$discipline" "$slice_name"
        continue
      fi
      _outf '  Ticket loop start: %s / %s\n' "$discipline" "$slice_name"
      _run_stage "ticket" --run "$RUN_ID" --discipline "$discipline" --slice "$slice_name"
      _outf '  Ticket loop finish: %s / %s\n' "$discipline" "$slice_name"
    done < <(jq -c '.[]' "${RUN_DIR}/slices.json")
    executed_steps+=("ticket")
  fi

  if _run_should_use_existing_stage realign; then
    _run_require_skip_artifact realign
    skipped_steps+=("realign")
    _outf '  SKIP realign: using existing tickets.json\n\n'
  else
    _pipeline_require_realign_inputs
    _run_stage "realign" --run "$RUN_ID"
    executed_steps+=("realign")
    if [[ -f "${RUN_DIR}/realign-flags.md" ]]; then
      _outf '  WARNING: Realign produced warnings: %s/realign-flags.md\n\n' "$RUN_DIR"
    fi
  fi

  if _run_should_use_existing_stage apply; then
    skipped_steps+=("apply")
    _outf '  SKIP apply: adapter import already completed\n\n'
  else
    _pipeline_require_apply_inputs
    _run_stage "apply" --run "$RUN_ID"
    executed_steps+=("apply")
  fi
fi

development_plan_file=$(_pipeline_json_file_value "${RUN_DIR}/development_plan.md")
delivery_target_file=$(_pipeline_json_file_value "${RUN_DIR}/delivery-target.json")
disciplines_file=$(_pipeline_json_file_value "${RUN_DIR}/disciplines.json")
slices_file=$(_pipeline_json_file_value "${RUN_DIR}/slices.json")
slice_flags_json_file=$(_pipeline_json_file_value "${RUN_DIR}/slice-flags.json")
slice_flags_file=$(_pipeline_json_file_value "${RUN_DIR}/slice-flags.md")
draft_tickets_file=$(_pipeline_json_file_value "${RUN_DIR}/unapproved_tickets.json")
tickets_file=$(_pipeline_json_file_value "${RUN_DIR}/tickets.json")
ticket_flags_json_file=$(_pipeline_json_file_value "${RUN_DIR}/ticket-flags.json")
ticket_flags_file=$(_pipeline_json_file_value "${RUN_DIR}/ticket-flags.md")
realign_flags_json_file=$(_pipeline_json_file_value "${RUN_DIR}/realign-flags.json")
realign_flags_file=$(_pipeline_json_file_value "${RUN_DIR}/realign-flags.md")
execution_memory_file=$(_pipeline_json_file_value "${RUN_DIR}/execution_memory.md")
executed_steps_json=$(_json_array "${executed_steps[@]+"${executed_steps[@]}"}")
skipped_steps_json=$(_json_array "${skipped_steps[@]+"${skipped_steps[@]}"}")
next_steps=$(_pipeline_next_steps "$pipeline_status" "$RUN_DIR")

if [[ "$json" == "1" ]]; then
  jq -n \
    --arg run_id "$RUN_ID" \
    --arg concept "$concept" \
    --arg run_dir "$RUN_DIR" \
    --arg status "$pipeline_status" \
    --arg project_context "$(_get_run_file "project_context.md")" \
    --arg meta "$(_get_run_file "meta.json")" \
    --arg next_steps "$next_steps" \
    --argjson executed_steps "$executed_steps_json" \
    --argjson skipped_steps "$skipped_steps_json" \
    --argjson development_plan "$development_plan_file" \
    --argjson delivery_target "$delivery_target_file" \
    --argjson disciplines "$disciplines_file" \
    --argjson slices "$slices_file" \
    --argjson slice_flags_json "$slice_flags_json_file" \
    --argjson slice_flags "$slice_flags_file" \
    --argjson unapproved_tickets "$draft_tickets_file" \
    --argjson tickets "$tickets_file" \
    --argjson ticket_flags_json "$ticket_flags_json_file" \
    --argjson ticket_flags "$ticket_flags_file" \
    --argjson realign_flags_json "$realign_flags_json_file" \
    --argjson realign_flags "$realign_flags_file" \
    --argjson execution_memory "$execution_memory_file" \
    '{
      run_id: $run_id,
      concept: $concept,
      run_dir: $run_dir,
      status: $status,
      executed_steps: $executed_steps,
      skipped_steps: $skipped_steps,
      files: {
        project_context: $project_context,
        development_plan: $development_plan,
        delivery_target: $delivery_target,
        disciplines: $disciplines,
        slices: $slices,
        slice_flags_json: $slice_flags_json,
        slice_flags: $slice_flags,
        unapproved_tickets: $unapproved_tickets,
        tickets: $tickets,
        ticket_flags_json: $ticket_flags_json,
        ticket_flags: $ticket_flags,
        realign_flags_json: $realign_flags_json,
        realign_flags: $realign_flags,
        execution_memory: $execution_memory,
        meta: $meta
      },
      next_steps: $next_steps
    }'
else
  print_section "Pipeline complete"
  _outf '  Run ID: %s\n' "$RUN_ID"
  _outf '  Run directory: %s\n' "$RUN_DIR"
  _outf '  Status: %s\n\n' "$pipeline_status"
  _outf '  Executed: %s\n' "${executed_steps[*]:-none}"
  _outf '  Skipped: %s\n\n' "${skipped_steps[*]:-none}"
  _outf '  Next: %s\n\n' "$next_steps"
fi

exit 0
