#!/usr/bin/env bash
# resume.sh — Reconstruct bounded lifecycle metadata, then resume the pipeline
#
# Usage:
#   lumberhack resume [latest|RUN_ID] [options]
#
# Aliases: redouble, unpause
#
# Options:
#   --fix              Always run `lumberhack check --fix` before resuming
#   --no-fix           Do not reconstruct missing or malformed metadata
#   --assume           Let assess auto-answer its own questions during resume
#
# Options (Output):
#   --json             Emit the resumed `run` command's machine-readable output
#   --quiet|-q         Suppress human-readable output
#   --help|-h          Show resume usage help and exit

# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

LUMBERHACK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=funcs/helpers.sh
source "$LUMBERHACK_DIR/funcs/helpers.sh"

# ── Helpers ───────────────────────────────────────────────────────────────────
_resume_normalize_selector() {
  local selector="${1:-latest}"

  case "$selector" in
    latest)
      printf 'latest\n' ;;
    ''|*[!0-9]*)
      return 1 ;;
    *)
      printf '%03d\n' "$((10#$selector))" ;;
  esac
}

_resume_report_needs_auto_fix() {
  local report_json="$1"

  printf '%s\n' "$report_json" | jq -e '
    any(.issues[]?; .auto_fixable == true and (.reason == "missing_meta" or .reason == "invalid_meta"))
  ' >/dev/null
}

_resume_run_check_fix() {
  local run_id="$1"
  local output_file="$2"

  if ! LH_PROJECT_LOCK_HANDOFF_TOKEN="${LH_PROJECT_LOCK_TOKEN:-}" \
    "${BASH:-bash}" "$LUMBERHACK_DIR/check.sh" "$run_id" --fix --quiet --json > "$output_file"; then
    _error "check --fix failed for run ${run_id}. Inspect the latest check report under .lumber-hack/runs/${run_id}/check_reports/."
  fi
  if jq -e '.fix.outcome == "blocked"' "$output_file" >/dev/null 2>&1; then
    _error "check --fix refused an unsafe repair for run ${run_id}. Inspect ${output_file} and follow its exact next command."
  fi
  if jq -e '(.fix.outcome != "repaired" and .fix.outcome != "not_needed") and .auto_fixable_count > 0' "$output_file" >/dev/null 2>&1; then
    _error "check --fix left auto-fixable issues unresolved for run ${run_id}. Inspect ${output_file} before resuming."
  fi
}

_resume_cancel_recorded_work() {
  local output_file="$1"

  if ! "${BASH:-bash}" "$LUMBERHACK_DIR/cancel.sh" --quiet --json > "$output_file"; then
    _error "cancel preflight failed before resume. Run 'lumberhack cancel' and inspect the output before resuming."
  fi
}

# ── Parse flags ───────────────────────────────────────────────────────────────
json=0
quiet=0
assume=0
fix_mode="auto"
run_requested="latest"
run_selector_seen=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --fix)
      fix_mode="always"
      shift ;;
    --no-fix)
      fix_mode="never"
      shift ;;
    --assume)
      assume=1
      shift ;;
    --json)
      json=1
      shift ;;
    -j)
      _error "unknown option for resume: $1" ;;
    --quiet|-q)
      quiet=1
      shift ;;
    --run)
      _error "unknown option for resume: --run. Use 'lumberhack resume latest' or 'lumberhack resume RUN_ID'." ;;
    --help|-h)
      _show_help "$0"
      exit 0 ;;
    -*)
      _error "unknown option for resume: $1" ;;
    *)
      if [[ "$run_selector_seen" == "true" ]]; then
        _error "Only one run id may be provided. Use: lumberhack resume [latest|RUN_ID]."
      fi
      if ! run_requested="$(_resume_normalize_selector "$1")"; then
        _error "Unknown run id: $1. Use 'lumberhack resume', 'lumberhack resume latest', or 'lumberhack resume RUN_ID'."
      fi
      run_selector_seen=true
      shift ;;
  esac
done

_configure_output_mode "$quiet" "$json"
_setup
_ensure_dirs

if [[ "$run_requested" == "latest" && -z "$(_latest_existing_run_id)" ]]; then
  _error "No previous runs found."
elif [[ "$run_requested" != "latest" && ! -d "${LH_DIR}/runs/${run_requested}" ]]; then
  _error "Run id not found: $run_requested"
fi

RUN_ID="$(_check_select_run_readonly "$run_requested")"
RUN_DIR="${RUNS_DIR}/${RUN_ID}"
export RUN_ID RUN_DIR
_run_retry_validate_selected_run_paths "$RUN_DIR"

cancel_output_file="${RUN_DIR}/resume-cancel.json"
_run_retry_require_path_within_run "$RUN_DIR" "$cancel_output_file" || _error "Resume cancellation report resolves outside run ${RUN_ID}"
_resume_cancel_recorded_work "$cancel_output_file"

# Hold resume ownership across diagnosis, optional child repair, and the exec
# handoff into run.sh. The child check process re-enters this related lock.
_acquire_project_command_lock "resume"

CHECK_REPORT_JSON="$(_check_report_json "$RUN_ID")"
repair_output_file="${RUN_DIR}/resume-check-fix.json"
_run_retry_require_path_within_run "$RUN_DIR" "$repair_output_file" || _error "Resume repair report resolves outside run ${RUN_ID}"

if [[ "$fix_mode" == "always" ]] || { [[ "$fix_mode" == "auto" ]] && _resume_report_needs_auto_fix "$CHECK_REPORT_JSON"; }; then
  _outf '  Repairing run %s with check --fix before resume\n' "$RUN_ID"
  _resume_run_check_fix "$RUN_ID" "$repair_output_file"
elif [[ "$fix_mode" == "auto" ]]; then
  _outf '  Preflight found no clear artifact corruption for run %s\n' "$RUN_ID"
fi

first_incomplete_stage="$(_run_retry_first_incomplete_stage "$RUN_DIR" 1)"
if [[ "$first_incomplete_stage" == "retry_blocked_partial_apply" ]]; then
  _error "Run ${RUN_ID} has an ambiguous or partial apply attempt. Record apply-reconciliation.json before resume; apply will not be replayed."
fi
if [[ "$first_incomplete_stage" == "pipeline_complete" ]]; then
  _run_retry_reconcile_completed_apply_metadata "$RUN_DIR" "pipeline_complete" ||
    _error "Run ${RUN_ID} has completed apply evidence but its metadata could not be reconciled safely."
  if [[ "$json" == "1" ]]; then
    jq -n --arg run_id "$RUN_ID" --arg run_dir "$RUN_DIR" \
      '{run_id:$run_id,run_dir:$run_dir,status:"pipeline_complete",executed_steps:[],skipped_steps:[]}'
  else
    _outf 'Run %s is already pipeline complete; no stages executed.\n' "$RUN_ID"
  fi
  exit 0
fi

run_args=(--lumberhack-internal-target-run "$RUN_ID" --lumberhack-internal-start-stage "$first_incomplete_stage")
[[ "$assume" == "1" ]] && run_args+=(--assume)
[[ "$json" == "1" ]] && run_args+=(--json)
[[ "$quiet" == "1" ]] && run_args+=(--quiet)

LH_PROJECT_LOCK_HANDOFF_TOKEN="${LH_PROJECT_LOCK_TOKEN:-}" \
  exec "${BASH:-bash}" "$LUMBERHACK_DIR/run.sh" "${run_args[@]}"
