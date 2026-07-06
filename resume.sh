#!/usr/bin/env bash
# resume.sh — Repair clear run corruption, then resume the lumber-hack pipeline
#
# Usage:
#   lumberhack resume [latest|RUN_ID] [options]
#
# Aliases: redouble, unpause
#
# Options:
#   --fix              Always run `lumberhack check --fix` before resuming
#   --no-fix           Do not auto-repair clear corruption before resuming
#   --skip <stages>    Skip existing stages; accepts comma and space separated stage names
#   --scan-from <path> Add local current-state source material for scan
#   --assess-from <path>
#                      Add local future-state source material for assess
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
    (.status == "invalid_meta" or .status == "missing_meta")
    or any(.issues[]?; .reason == "invalid_meta" or .reason == "missing_meta" or .reason == "invalid_json")
  ' >/dev/null
}

_resume_run_check_fix() {
  local run_id="$1"
  local output_file="$2"

  if ! "${BASH:-bash}" "$LUMBERHACK_DIR/check.sh" "$run_id" --fix --quiet --json > "$output_file"; then
    _error "check --fix failed for run ${run_id}. Inspect the latest check report under .lumber-hack/runs/${run_id}/check_reports/."
  fi
}

_resume_cancel_recorded_work() {
  local output_file="$1"

  if ! "${BASH:-bash}" "$LUMBERHACK_DIR/cancel.sh" --quiet --json > "$output_file"; then
    _error "cancel preflight failed before resume. Run 'lumberhack cancel' and inspect the output before resuming."
  fi
}

# ── Parse Flags ───────────────────────────────────────────────────────────────
json=0
quiet=0
assume=0
fix_mode="auto"
run_requested="latest"
run_selector_seen=false
run_passthrough_args=()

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
    --skip)
      run_passthrough_args+=("$1")
      shift
      consumed=0
      while [[ $# -gt 0 && "${1:-}" != --* ]]; do
        run_passthrough_args+=("$1")
        consumed=$((consumed + 1))
        shift
      done
      [[ "$consumed" -gt 0 ]] || _error "--skip requires at least one stage" ;;
    --scan-from|--assess-from)
      [[ $# -ge 2 && "${2:-}" != --* ]] || _error "Missing value for $1"
      run_passthrough_args+=("$1" "$2")
      shift 2 ;;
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

cancel_output_file="${RUN_DIR}/resume-cancel.json"
_resume_cancel_recorded_work "$cancel_output_file"

# `resume` holds the project lock while any optional repair runs, then execs the
# normal pipeline. Related child processes can re-enter the lock, but the owner
# remains visibly `resume` until run.sh takes over.
_acquire_project_command_lock "resume"

CHECK_REPORT_JSON="$(_check_report_json "$RUN_ID")"
repair_output_file="${RUN_DIR}/resume-check-fix.json"

if [[ "$fix_mode" == "always" ]] || { [[ "$fix_mode" == "auto" ]] && _resume_report_needs_auto_fix "$CHECK_REPORT_JSON"; }; then
  _outf '  Repairing run %s with check --fix before resume\n' "$RUN_ID"
  _resume_run_check_fix "$RUN_ID" "$repair_output_file"
elif [[ "$fix_mode" == "auto" ]]; then
  _outf '  Preflight found no clear artifact corruption for run %s\n' "$RUN_ID"
fi

run_args=(--lumberhack-internal-resume "$RUN_ID")
[[ "$assume" == "1" ]] && run_args+=(--assume)
if [[ "${#run_passthrough_args[@]}" -gt 0 ]]; then
  run_args+=("${run_passthrough_args[@]}")
fi
[[ "$json" == "1" ]] && run_args+=(--json)
[[ "$quiet" == "1" ]] && run_args+=(--quiet)

exec "${BASH:-bash}" "$LUMBERHACK_DIR/run.sh" "${run_args[@]}"
