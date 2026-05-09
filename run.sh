#!/usr/bin/env bash
# run.sh — Full pipeline: scan -> assess -> delegate -> slice -> ticketer -> realign -> apply
#
# Usage:
#   lumberhack run [concept]
#   lumberhack run --run latest
#   lumberhack run --skip scan,assess delegate [concept]
#
# Options:
#   --run <id|latest>  Resume an existing run instead of creating a new one
#   --skip <stages>    Skip existing stages; accepts comma and space separated stage names
#   --assume           Let assess auto-answer its own questions with a coding agent
#   --json             Output JSON with file paths and executed/skipped steps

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
    scan|assess|delegate|slice|ticketer|realign|apply) return 0 ;;
    *) return 1 ;;
  esac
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
    SKIP_MAP["$part"]=1
  done < <(_run_split_stage_token "$token")
}

_run_is_skipped() {
  [[ "${SKIP_MAP[$1]:-0}" == "1" ]]
}

_run_require_skip_artifact() {
  local stage="$1"

  case "$stage" in
    scan)
      _require_run_artifact "project-context/analysis.md" "lumberhack scan" > /dev/null
      _require_run_artifact "project-context/metadata.json" "lumberhack scan" > /dev/null
      _require_run_artifact "project_context.md" "lumberhack scan" > /dev/null
      _require_run_artifact "scan_metadata.json" "lumberhack scan" > /dev/null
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
    ticketer)
      _pipeline_require_json_artifact "unapproved_tickets.json" "lumberhack ticketer --run ${RUN_ID}" "array" > /dev/null
      _pipeline_require_ticketer_flags_artifact
      ;;
    realign)
      _pipeline_require_json_artifact "tickets.json" "lumberhack realign --run ${RUN_ID}" "array" > /dev/null
      ;;
    apply)
      :
      ;;
  esac
}

_run_stage() {
  local stage="$1"
  shift
  _outf '  START %s (run %s)\n' "$stage" "${RUN_ID:-new}"
  if ! _pipeline_stage_cmd "$stage" "$@"; then
    _error "${stage} failed. See ${_PIPELINE_LAST_STAGE_LOG:-.lumberhack/runs/${RUN_ID:-latest}/logs/${stage}.log}"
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
_acquire_project_command_lock "run"

concept="${concept_parts[*]:-}"
executed_steps=()
skipped_steps=()
pipeline_status="pipeline_complete"

print_banner "lumberhack run — Full Pipeline"

if [[ -n "$run_selector" ]]; then
  _select_run "$run_selector"
else
  if _run_is_skipped scan; then
    _use_run latest
  else
    _outf '  START scan\n'
    if ! _pipeline_stage_cmd "scan"; then
      _error "Scan failed. See ${_PIPELINE_LAST_STAGE_LOG:-.lumberhack/runs/latest/logs/scan.log}"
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

if _run_is_skipped assess; then
  _run_require_skip_artifact assess
  skipped_steps+=("assess")
  _outf '  SKIP assess: using existing development_plan.md\n\n'
else
  assess_args=(--run "$RUN_ID")
  [[ "$assume_mode" -eq 1 ]] && assess_args+=(--assume)
  [[ -n "$concept" ]] && assess_args+=("$concept")
  _outf '  START assess (run %s)\n' "$RUN_ID"
  if ! _pipeline_stage_cmd "assess" "${assess_args[@]}"; then
    if [[ ! -f "${RUN_DIR}/development_plan.md" ]] || [[ "$(_assessment_unanswered_count "${RUN_DIR}/development_plan.md")" -eq 0 ]]; then
      _error "assess failed. See ${_PIPELINE_LAST_STAGE_LOG:-.lumberhack/runs/${RUN_ID}/logs/assess.log}"
    fi
  fi
  _outf '  FINISH assess (run %s)\n\n' "$RUN_ID"
  executed_steps+=("assess")
fi

if ! _assessment_is_delegatable "${RUN_DIR}/development_plan.md"; then
  unanswered=$(_assessment_unanswered_count "${RUN_DIR}/development_plan.md")
  if [[ "$unanswered" -gt 0 ]]; then
    pipeline_status="assessment_needs_answers"
    _outf '  Assessment needs %s answer(s). Next: lumberhack assess --answer --run %s\n\n' "$unanswered" "$RUN_ID"
  fi
fi

if [[ "$pipeline_status" == "assessment_needs_answers" ]]; then
  skipped_steps+=("delegate" "slice" "ticketer" "realign" "apply")
else
  if _run_is_skipped delegate; then
    _run_require_skip_artifact delegate
    skipped_steps+=("delegate")
    _outf '  SKIP delegate: using existing disciplines.json\n\n'
  else
    _pipeline_require_delegate_inputs
    _run_stage "delegate" --run "$RUN_ID"
    executed_steps+=("delegate")
  fi

  if _run_is_skipped slice; then
    _run_require_skip_artifact slice
    skipped_steps+=("slice")
    _outf '  SKIP slice: using existing slices.json and slice-flags.json\n\n'
  else
    _pipeline_require_slice_inputs
    while IFS= read -r discipline; do
      [[ -z "$discipline" ]] && continue
      _outf '  Slice loop start: %s\n' "$discipline"
      _run_stage "slice" --run "$RUN_ID" --discipline "$discipline"
      _outf '  Slice loop finish: %s\n' "$discipline"
    done < <(_jq_text '.[] | .discipline' "${RUN_DIR}/disciplines.json")
    executed_steps+=("slice")
  fi

  if _run_is_skipped ticketer; then
    _run_require_skip_artifact ticketer
    skipped_steps+=("ticketer")
    _outf '  SKIP ticketer: using existing unapproved_tickets.json and ticketer flags\n\n'
  else
    _pipeline_require_ticketer_inputs
    while IFS= read -r slice_json; do
      [[ -z "$slice_json" ]] && continue
      discipline=$(printf '%s' "$slice_json" | _jq_text '.discipline')
      slice_name=$(printf '%s' "$slice_json" | _jq_text '.slice')
      _outf '  Ticketer loop start: %s / %s\n' "$discipline" "$slice_name"
      _run_stage "ticketer" --run "$RUN_ID" --discipline "$discipline" --slice "$slice_name"
      _outf '  Ticketer loop finish: %s / %s\n' "$discipline" "$slice_name"
    done < <(jq -c '.[]' "${RUN_DIR}/slices.json")
    executed_steps+=("ticketer")
  fi

  if _run_is_skipped realign; then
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

  if _run_is_skipped apply; then
    skipped_steps+=("apply")
    _outf '  SKIP apply: adapter import was not run\n\n'
  else
    _pipeline_require_apply_inputs
    _run_stage "apply" --run "$RUN_ID"
    executed_steps+=("apply")
  fi
fi

development_plan_file=$(_pipeline_json_file_value "${RUN_DIR}/development_plan.md")
disciplines_file=$(_pipeline_json_file_value "${RUN_DIR}/disciplines.json")
slices_file=$(_pipeline_json_file_value "${RUN_DIR}/slices.json")
slice_flags_json_file=$(_pipeline_json_file_value "${RUN_DIR}/slice-flags.json")
slice_flags_file=$(_pipeline_json_file_value "${RUN_DIR}/slice-flags.md")
draft_tickets_file=$(_pipeline_json_file_value "${RUN_DIR}/unapproved_tickets.json")
tickets_file=$(_pipeline_json_file_value "${RUN_DIR}/tickets.json")
ticketer_flags_json_file=$(_pipeline_json_file_value "${RUN_DIR}/ticketer-flags.json")
ticketer_flags_file=$(_pipeline_json_file_value "${RUN_DIR}/ticketer-flags.md")
realign_flags_json_file=$(_pipeline_json_file_value "${RUN_DIR}/realign-flags.json")
realign_flags_file=$(_pipeline_json_file_value "${RUN_DIR}/realign-flags.md")
execution_memory_file=$(_pipeline_json_file_value "${RUN_DIR}/execution_memory.md")
executed_steps_json=$(_json_array "${executed_steps[@]+"${executed_steps[@]}"}")
skipped_steps_json=$(_json_array "${skipped_steps[@]+"${skipped_steps[@]}"}")
next_steps=$(_pipeline_next_steps "$pipeline_status" "$RUN_DIR")

if [[ "$json" == "1" ]]; then
  cat <<EOF
{
  "run_id": "$RUN_ID",
  "concept": "$concept",
  "run_dir": "$RUN_DIR",
  "status": "$pipeline_status",
  "executed_steps": $executed_steps_json,
  "skipped_steps": $skipped_steps_json,
  "files": {
    "project_context": "$(_get_run_file "project_context.md")",
    "development_plan": ${development_plan_file},
    "disciplines": ${disciplines_file},
    "slices": ${slices_file},
    "slice_flags_json": ${slice_flags_json_file},
    "slice_flags": ${slice_flags_file},
    "unapproved_tickets": ${draft_tickets_file},
    "tickets": ${tickets_file},
    "ticketer_flags_json": ${ticketer_flags_json_file},
    "ticketer_flags": ${ticketer_flags_file},
    "realign_flags_json": ${realign_flags_json_file},
    "realign_flags": ${realign_flags_file},
    "execution_memory": ${execution_memory_file},
    "meta": "$(_get_run_file "meta.json")"
  },
  "next_steps": "$next_steps"
}
EOF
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
