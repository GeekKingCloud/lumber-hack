#!/usr/bin/env bash
# pipeline.sh — shared orchestration and prerequisite helpers for lumber-hack
#
# Pipeline commands run other lumber-hack stages as child shell processes. The
# watchdog helpers are the only place that owns timeout enforcement and process
# registry records for those child commands.

if [[ -n "${_PIPELINE_SH_LOADED:-}" ]]; then
  return 0
fi
_PIPELINE_SH_LOADED=1

_timeout_is_positive_integer() {
  [[ "${1:-}" =~ ^[0-9]+$ ]] && [[ "$1" -gt 0 ]]
}

_pipeline_stage_progress_message() {
  local stage="$1"
  local run_id="${RUN_ID:-unknown}"

  case "$stage" in
    scan)     printf 'Scanning project for run %s...' "$run_id" ;;
    assess)   printf 'Assessing run %s...' "$run_id" ;;
    delegate) printf 'Delegating disciplines for run %s...' "$run_id" ;;
    slice)    printf 'Slicing work for run %s...' "$run_id" ;;
    ticket)   printf 'Drafting tickets for run %s...' "$run_id" ;;
    realign)  printf 'Reviewing ticket queue for run %s...' "$run_id" ;;
    apply)    printf 'Applying tickets for run %s...' "$run_id" ;;
    *)        printf 'Running %s for run %s...' "$stage" "$run_id" ;;
  esac
}

_pipeline_stage_progress_enabled() {
  [[ "${LUMBERHACK_OUTPUT_QUIET:-0}" != "1" ]] && [[ -t 2 ]]
}

_pipeline_stage_progress_stop() {
  if [[ "${_PIPELINE_STAGE_SHOW_PROGRESS:-0}" == "1" ]]; then
    _spinner_stop
    _PIPELINE_STAGE_SHOW_PROGRESS=0
  fi
}

_wait_for_pid_until() {
  local pid="$1"
  local deadline_epoch="$2"

  while kill -0 "$pid" >/dev/null 2>&1; do
    if (( $(date +%s) >= deadline_epoch )); then
      return 1
    fi
    sleep 1
  done

  return 0
}

# Run a stage-like command with combined log output. The registry record lets
# `lumberhack cancel` stop only lumber-hack-owned live work for this project.
_watchdog_job_is_running() {
  local expected_pid="$1" active_pid=""

  while IFS= read -r active_pid; do
    [[ "$active_pid" == "$expected_pid" ]] && return 0
  done < <(jobs -pr)
  return 1
}

_watchdog_run_to_log() {
  local timeout_seconds="$1"
  local wrapup_seconds="$2"
  local log_file="$3"
  shift 3

  local pid=""
  local record_file=""
  local record_id=""
  local record_ref=""
  local auth_file=""
  local process_identity=""
  local status=0
  local deadline_epoch=0
  local wrapup_deadline_epoch=0

  if ! _timeout_is_positive_integer "$timeout_seconds"; then
    (
      export LUMBERHACK_ACTIVE_TIMEOUT_SECONDS="$timeout_seconds"
      export LUMBERHACK_ACTIVE_WRAPUP_SECONDS="$wrapup_seconds"
      "$@"
    ) >>"$log_file" 2>&1
    return $?
  fi

  (
    _watchdog_child_pid=""
    _watchdog_child_identity=""
    _watchdog_forward_signal() {
      local signal_name="$1"
      if [[ -n "$_watchdog_child_pid" && -n "$_watchdog_child_identity" ]] &&
          _process_identity_matches "$_watchdog_child_pid" "$_watchdog_child_identity"; then
        kill -s "$signal_name" "$_watchdog_child_pid" >/dev/null 2>&1 || true
      fi
    }

    trap '_watchdog_forward_signal TERM' TERM
    trap '_watchdog_forward_signal INT' INT
    export LUMBERHACK_ACTIVE_TIMEOUT_SECONDS="$timeout_seconds"
    export LUMBERHACK_ACTIVE_WRAPUP_SECONDS="$wrapup_seconds"
    "$@" &
    _watchdog_child_pid=$!
    _watchdog_child_identity="$(_process_identity_snapshot "$_watchdog_child_pid" 2>/dev/null || true)"
    wait "$_watchdog_child_pid"
  ) >>"$log_file" 2>&1 &
  pid=$!
  if ! record_ref="$(_register_watchdog_process "$pid" "$log_file" "" "" "$@")"; then
    if ! _watchdog_job_is_running "$pid"; then
      wait "$pid"
      return $?
    fi
    process_identity="$(_process_identity_snapshot "$pid" 2>/dev/null || true)"
    [[ -z "$process_identity" ]] || _signal_pid_tree "$pid" TERM "$process_identity" || true
    wait "$pid" 2>/dev/null || true
    _error "Could not create authoritative cancellation state for cancellable work."
  fi
  IFS=$'\t' read -r record_file record_id auth_file process_identity <<< "$record_ref"
  deadline_epoch=$(( $(date +%s) + timeout_seconds ))

  if _wait_for_pid_until "$pid" "$deadline_epoch"; then
    wait "$pid"
    status=$?
    _unregister_watchdog_process "$record_file" "$record_id" "$auth_file"
    return $status
  fi

  _signal_pid_tree "$pid" TERM "$process_identity" || true
  if _timeout_is_positive_integer "$wrapup_seconds"; then
    wrapup_deadline_epoch=$(( $(date +%s) + wrapup_seconds ))
    if _wait_for_pid_until "$pid" "$wrapup_deadline_epoch"; then
      wait "$pid" 2>/dev/null || true
      _unregister_watchdog_process "$record_file" "$record_id" "$auth_file"
      return 124
    fi
  fi

  _process_identity_matches "$pid" "$process_identity" && _signal_pid_tree "$pid" KILL "$process_identity" || true
  wait "$pid" 2>/dev/null || true
  _unregister_watchdog_process "$record_file" "$record_id" "$auth_file"
  return 124
}

# Run an adapter/coding-agent command with split stdout/stderr files. This is
# used when callers need structured output and a precise error channel.
_watchdog_run_to_files() {
  local timeout_seconds="$1"
  local wrapup_seconds="$2"
  local stdin_file="$3"
  local stdout_file="$4"
  local stderr_file="$5"
  shift 5

  local pid=""
  local record_file=""
  local record_id=""
  local record_ref=""
  local auth_file=""
  local process_identity=""
  local deadline_epoch=0
  local wrapup_deadline_epoch=0
  local rc=0

  if ! _timeout_is_positive_integer "$timeout_seconds"; then
    (
      export LUMBERHACK_ACTIVE_TIMEOUT_SECONDS="$timeout_seconds"
      export LUMBERHACK_ACTIVE_WRAPUP_SECONDS="$wrapup_seconds"
      if [[ -n "$stdin_file" ]]; then
        "$@" <"$stdin_file"
      else
        "$@"
      fi
    ) >"$stdout_file" 2>"$stderr_file"
    return $?
  fi

  (
    _watchdog_child_pid=""
    _watchdog_child_identity=""
    _watchdog_forward_signal() {
      local signal_name="$1"
      if [[ -n "$_watchdog_child_pid" && -n "$_watchdog_child_identity" ]] &&
          _process_identity_matches "$_watchdog_child_pid" "$_watchdog_child_identity"; then
        kill -s "$signal_name" "$_watchdog_child_pid" >/dev/null 2>&1 || true
      fi
    }

    trap '_watchdog_forward_signal TERM' TERM
    trap '_watchdog_forward_signal INT' INT
    export LUMBERHACK_ACTIVE_TIMEOUT_SECONDS="$timeout_seconds"
    export LUMBERHACK_ACTIVE_WRAPUP_SECONDS="$wrapup_seconds"
    if [[ -n "$stdin_file" ]]; then
      "$@" <"$stdin_file" &
    else
      "$@" &
    fi
    _watchdog_child_pid=$!
    _watchdog_child_identity="$(_process_identity_snapshot "$_watchdog_child_pid" 2>/dev/null || true)"
    wait "$_watchdog_child_pid"
  ) >"$stdout_file" 2>"$stderr_file" &
  pid=$!
  if ! record_ref="$(_register_watchdog_process "$pid" "" "$stdout_file" "$stderr_file" "$@")"; then
    if ! _watchdog_job_is_running "$pid"; then
      wait "$pid"
      return $?
    fi
    process_identity="$(_process_identity_snapshot "$pid" 2>/dev/null || true)"
    [[ -z "$process_identity" ]] || _signal_pid_tree "$pid" TERM "$process_identity" || true
    wait "$pid" 2>/dev/null || true
    _error "Could not create authoritative cancellation state for cancellable work."
  fi
  IFS=$'\t' read -r record_file record_id auth_file process_identity <<< "$record_ref"
  deadline_epoch=$(( $(date +%s) + timeout_seconds ))

  if _wait_for_pid_until "$pid" "$deadline_epoch"; then
    wait "$pid"
    rc=$?
    _unregister_watchdog_process "$record_file" "$record_id" "$auth_file"
    return $rc
  fi

  _signal_pid_tree "$pid" TERM "$process_identity" || true
  if _timeout_is_positive_integer "$wrapup_seconds"; then
    wrapup_deadline_epoch=$(( $(date +%s) + wrapup_seconds ))
    if _wait_for_pid_until "$pid" "$wrapup_deadline_epoch"; then
      wait "$pid" 2>/dev/null || true
      _unregister_watchdog_process "$record_file" "$record_id" "$auth_file"
      return 124
    fi
  fi

  _process_identity_matches "$pid" "$process_identity" && _signal_pid_tree "$pid" KILL "$process_identity" || true
  wait "$pid" 2>/dev/null || true
  _unregister_watchdog_process "$record_file" "$record_id" "$auth_file"
  return 124
}

_pipeline_stage_cmd() {
  local stage="$1"
  shift
  local log_dir="${RUN_DIR:-${LH_DIR:?}/runtime}/logs"
  local log_file="${log_dir}/${stage}.log"
  local separator='==============================='
  local stage_status=0
  local timeout_seconds=""
  local command_timeout_seconds=""
  local wrapup_seconds=""
  local -a stage_args=("$@")

  mkdir -p "$log_dir"
  printf '%s\n' "$separator" "[stage=${stage}] started at $(date -u +%Y-%m-%dT%H:%M:%SZ)" "[run=${RUN_ID:-unknown}]" "" >> "$log_file"
  timeout_seconds=$(_pipeline_stage_timeout_seconds "$stage")
  command_timeout_seconds=$(_pipeline_stage_command_timeout_seconds "$stage")
  wrapup_seconds=$(_pipeline_stage_wrapup_seconds "$stage")

  if [[ "$timeout_seconds" =~ ^[0-9]+$ && "$timeout_seconds" -gt 0 ]]; then
    printf '%s\n' "[soft-timeout=${timeout_seconds}s]" >> "$log_file"
  fi
  if [[ "$wrapup_seconds" =~ ^[0-9]+$ && "$wrapup_seconds" -gt 0 ]]; then
    printf '%s\n' "[wrap-up-window=${wrapup_seconds}s]" >> "$log_file"
  fi

  if [[ "${LUMBERHACK_OUTPUT_QUIET:-0}" == "1" ]]; then
    stage_args=(--quiet "${stage_args[@]}")
  fi

  if _timeout_is_positive_integer "$command_timeout_seconds"; then
    printf '%s\n' "[cmd=${LUMBERHACK_DIR}/${stage}.sh $*]" "[watchdog-timeout=${command_timeout_seconds}s]" >> "$log_file"
  else
    printf '%s\n' "[cmd=${LUMBERHACK_DIR}/${stage}.sh $*]" >> "$log_file"
  fi

  set +e
  if _pipeline_stage_progress_enabled; then
    _PIPELINE_STAGE_SHOW_PROGRESS=1
    trap '_pipeline_stage_progress_stop; trap - INT TERM; kill -s INT $$' INT
    trap '_pipeline_stage_progress_stop; trap - INT TERM; kill -s TERM $$' TERM
    _spinner_start "$(_pipeline_stage_progress_message "$stage")"
  fi
  LH_PROJECT_LOCK_HANDOFF_TOKEN="${LH_PROJECT_LOCK_TOKEN:-}" LUMBERHACK_WATCHDOG_STAGE="$stage" \
    _watchdog_run_to_log "$command_timeout_seconds" "$wrapup_seconds" "$log_file" \
    "${BASH:-bash}" "$LUMBERHACK_DIR/${stage}.sh" "${stage_args[@]}"
  stage_status=$?
  _pipeline_stage_progress_stop
  trap - INT TERM
  set -e

  printf '%s\n' "" "[stage=${stage}] finished with status ${stage_status} at $(date -u +%Y-%m-%dT%H:%M:%SZ)" "${separator}" >> "$log_file"
  _PIPELINE_LAST_STAGE_LOG="$log_file"
  return "${stage_status}"
}

# Stage timeout values are visible project config, not hidden environment
# overrides. Command watchdogs add the wrap-up window around the soft timeout.
_pipeline_stage_timeout_seconds() {
  local stage="$1"
  local custom_timeout=""
  local custom_key

  custom_key="PIPELINE_TIMEOUT_${stage^^}"
  custom_timeout="${!custom_key:-}"

  if [[ -n "$custom_timeout" ]]; then
    printf '%s' "$custom_timeout"
    return 0
  fi

  case "$stage" in
    scan)
      printf '%s' "${PIPELINE_TIMEOUT_SCAN:-1800}"
      ;;
    assess)
      printf '%s' "${PIPELINE_TIMEOUT_ASSESS:-900}"
      ;;
    delegate)
      printf '%s' "${PIPELINE_TIMEOUT_DELEGATE:-1200}"
      ;;
    slice)
      printf '%s' "${PIPELINE_TIMEOUT_SLICE:-900}"
      ;;
    ticket)
      printf '%s' "${PIPELINE_TIMEOUT_TICKET:-900}"
      ;;
    realign)
      printf '%s' "${PIPELINE_TIMEOUT_REALIGN:-900}"
      ;;
    apply)
      printf '%s' "${PIPELINE_TIMEOUT_APPLY:-1200}"
      ;;
    *)
      printf '%s' "${PIPELINE_TIMEOUT_GENERAL:-900}"
      ;;
  esac
}

_pipeline_wrapup_timeout_seconds() {
  printf '%s' "${PIPELINE_WRAPUP_TIMEOUT_SECONDS:-120}"
}

_pipeline_stage_supports_wrapup() {
  local stage="$1"

  case "$stage" in
    scan|assess|slice|realign|apply)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

_pipeline_stage_wrapup_seconds() {
  local stage="$1"
  local wrapup_seconds

  if ! _pipeline_stage_supports_wrapup "$stage"; then
    printf '0'
    return 0
  fi

  wrapup_seconds=$(_pipeline_wrapup_timeout_seconds)
  if [[ "$wrapup_seconds" =~ ^[0-9]+$ ]]; then
    printf '%s' "$wrapup_seconds"
    return 0
  fi

  printf '0'
}

_pipeline_stage_command_timeout_seconds() {
  local stage="$1"
  local soft_timeout_seconds=""
  local wrapup_seconds=""

  soft_timeout_seconds=$(_pipeline_stage_timeout_seconds "$stage")
  if [[ ! "$soft_timeout_seconds" =~ ^[0-9]+$ ]]; then
    printf '%s' "$soft_timeout_seconds"
    return 0
  fi

  wrapup_seconds=$(_pipeline_stage_wrapup_seconds "$stage")
  if [[ ! "$wrapup_seconds" =~ ^[0-9]+$ || "$wrapup_seconds" -le 0 ]]; then
    printf '%s' "$soft_timeout_seconds"
    return 0
  fi

  printf '%s' "$((soft_timeout_seconds + wrapup_seconds))"
}

_pipeline_json_file_value() {
  local path="$1"
  if [[ -f "$path" ]]; then
    printf '"%s"' "$path"
  else
    printf 'null'
  fi
}

_pipeline_json_expected_label() {
  case "${1:-}" in
    array)
      printf 'JSON array'
      ;;
    object)
      printf 'JSON object'
      ;;
    *)
      printf 'valid JSON %s' "$1"
      ;;
  esac
}

_pipeline_json_file_has_type() {
  local path="$1"
  local expected_type="$2"

  [[ -f "$path" ]] || return 1
  jq -e --arg expected_type "$expected_type" 'type == $expected_type' "$path" >/dev/null 2>&1
}

_pipeline_require_json_artifact() {
  local filename="$1"
  local producer_cmd="$2"
  local expected_type="$3"
  local path

  path=$(_require_run_artifact "$filename" "$producer_cmd")
  if ! _pipeline_json_file_has_type "$path" "$expected_type"; then
    _error "Invalid ${filename} in run ${RUN_ID}: expected $(_pipeline_json_expected_label "$expected_type"). Run: ${producer_cmd}"
  fi

  printf '%s' "$path"
}

_pipeline_require_ticket_flags_artifact() {
  local json_path md_path

  json_path=$(_get_run_file "ticket-flags.json")
  md_path=$(_get_run_file "ticket-flags.md")

  if [[ -f "$json_path" ]]; then
    if ! _pipeline_json_file_has_type "$json_path" "array"; then
      _error "Invalid ticket-flags.json in run ${RUN_ID}: expected $(_pipeline_json_expected_label "array"). Continue with: lumberhack resume ${RUN_ID}"
    fi
    return 0
  fi

  if [[ -f "$md_path" ]]; then
    return 0
  fi

  _error "Missing ticket-flags.md (or ticket-flags.json) in run ${RUN_ID}. Continue with: lumberhack resume ${RUN_ID}"
}

_pipeline_has_valid_draft_queue() {
  local path

  path=$(_get_draft_tickets_file)
  _pipeline_json_file_has_type "$path" "array"
}

_require_run_artifact() {
  local filename="$1"
  local producer_cmd="$2"
  local path

  path=$(_get_run_file "$filename")
  if [[ ! -f "$path" ]]; then
    _error "Missing ${filename} in run ${RUN_ID}. Run: ${producer_cmd}"
  fi

  printf '%s' "$path"
}

_pipeline_require_assess_inputs() {
  _require_run_artifact "project_context.md" "lumberhack resume ${RUN_ID}" > /dev/null
}

_pipeline_require_delegate_inputs() {
  local assessment_file

  _require_run_artifact "project_context.md" "lumberhack resume ${RUN_ID}" > /dev/null
  assessment_file=$(_require_run_artifact "development_plan.md" "lumberhack resume ${RUN_ID}")

  if ! _assessment_is_delegatable "$assessment_file"; then
    local unanswered
    unanswered=$(_assessment_unanswered_count "$assessment_file")
    if [[ "$unanswered" -gt 0 ]]; then
      printf 'Hint: run "lumberhack resume" interactively. To change assumption mode, start a fresh run with "lumberhack run --assume".\n' >&2
      _error "Cannot delegate: $unanswered questions unanswered in development_plan.md"
    fi
    _error "Assessment is not ready for delegation. Continue with: lumberhack resume ${RUN_ID}"
  fi
  _delivery_target_require_validated "$RUN_DIR" > /dev/null
}

_pipeline_require_validated_assessment() {
  local assessment_file

  assessment_file=$(_require_run_artifact "development_plan.md" "lumberhack resume ${RUN_ID}")
  if ! _assessment_is_delegatable "$assessment_file"; then
    _error "Assessment is not ready for downstream planning. Continue with: lumberhack resume ${RUN_ID}"
  fi
  _delivery_target_require_validated "$RUN_DIR" > /dev/null
}

_pipeline_require_slice_inputs() {
  _require_run_artifact "project_context.md" "lumberhack resume ${RUN_ID}" > /dev/null
  _pipeline_require_validated_assessment
  _pipeline_require_json_artifact "disciplines.json" "lumberhack resume ${RUN_ID}" "array" > /dev/null
}

_pipeline_require_ticket_inputs() {
  _require_run_artifact "project_context.md" "lumberhack resume ${RUN_ID}" > /dev/null
  _pipeline_require_validated_assessment
  _pipeline_require_json_artifact "disciplines.json" "lumberhack resume ${RUN_ID}" "array" > /dev/null
  _pipeline_require_json_artifact "slices.json" "lumberhack resume ${RUN_ID}" "array" > /dev/null
  _pipeline_require_json_artifact "slice-flags.json" "lumberhack resume ${RUN_ID}" "array" > /dev/null
  _slices_graph_artifacts_valid "$RUN_DIR" || _error "Slice graph artifacts are incomplete or inconsistent. Continue with: lumberhack resume ${RUN_ID}"
}

_pipeline_require_realign_inputs() {
  local draft_queue_path=""

  _require_run_artifact "project_context.md" "lumberhack resume ${RUN_ID}" > /dev/null
  _pipeline_require_validated_assessment
  _pipeline_require_json_artifact "disciplines.json" "lumberhack resume ${RUN_ID}" "array" > /dev/null
  _pipeline_require_json_artifact "slices.json" "lumberhack resume ${RUN_ID}" "array" > /dev/null
  _slices_graph_artifacts_valid "$RUN_DIR" || _error "Slice graph artifacts are incomplete or inconsistent. Continue with: lumberhack resume ${RUN_ID}"
  draft_queue_path=$(_get_draft_tickets_file)
  if _pipeline_has_valid_draft_queue; then
    :
  elif [[ -f "$draft_queue_path" ]]; then
    _error "Invalid $(basename "$draft_queue_path") in run ${RUN_ID}: expected $(_pipeline_json_expected_label "array"). Continue with: lumberhack resume ${RUN_ID}"
  else
    _error "Missing unapproved_tickets.json in run ${RUN_ID}. Continue with: lumberhack resume ${RUN_ID}"
  fi
  _pipeline_require_ticket_flags_artifact
}

_pipeline_require_apply_inputs() {
  _pipeline_require_validated_assessment
  _pipeline_require_json_artifact "tickets.json" "lumberhack resume ${RUN_ID}" "array" > /dev/null
}

_pipeline_next_steps() {
  local pipeline_status="$1"
  local run_dir="$2"

  if [[ "$pipeline_status" == "assessment_needs_answers" ]]; then
    printf 'Answer questions with lumberhack resume %s or save answers.json before resuming; start a fresh run with --assume to change answer mode' "$RUN_ID"
  elif [[ "$pipeline_status" == "assessment_budget_reached" ]]; then
    printf 'Review saved questions, then run lumberhack resume %s' "${RUN_ID}"
  elif [[ "$pipeline_status" == "assessment_not_ready" ]]; then
    printf 'Continue with lumberhack resume %s' "${RUN_ID}"
  elif [[ "$pipeline_status" == "assessment_needs_decision" ]]; then
    printf 'Review development_plan.md, then run lumberhack resume %s' "${RUN_ID}"
  elif [[ -f "${run_dir}/slices.json" && ! -f "$(_get_draft_tickets_file "$RUN_ID")" ]]; then
    printf 'Review slices in %s/slices.json, then run lumberhack resume %s' "$run_dir" "${RUN_ID}"
  elif [[ -f "${run_dir}/unapproved_tickets.json" && ! -f "${run_dir}/tickets.json" ]]; then
    printf 'Review draft queue in %s/unapproved_tickets.json, then run lumberhack resume %s' "$run_dir" "${RUN_ID}"
  elif [[ -f "${run_dir}/tickets.json" ]]; then
    printf 'Review tickets in %s/tickets.json' "$run_dir"
  else
    printf 'Review generated artifacts in %s' "$run_dir"
  fi
}
