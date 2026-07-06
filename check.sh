#!/usr/bin/env bash
# check.sh — Report lumber-hack run status, issues, and recommended next steps
#
# Usage:
#   lumberhack check [latest|RUN_ID] [options]
#
# Aliases: inspect, ping
#
# Options:
#   --fix              Reuse or create the check report, then ask the coding agent to attempt a fix
#
# Options (Output):
#   --json             Emit machine-readable output
#   --quiet|-q         Suppress human-readable output
#   --help|-h          Show check usage help and exit

# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

LUMBERHACK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=funcs/helpers.sh
source "$LUMBERHACK_DIR/funcs/helpers.sh"

json=0
quiet=0
fix=0
run_requested="latest"
run_selector_seen=false

while [[ $# -gt 0 ]]; do
  case "$1" in
    --json)
      json=1
      shift ;;
    -j)
      _error "unknown option for check: $1" ;;
    --quiet|-q)
      quiet=1
      shift ;;
    --fix)
      fix=1
      shift ;;
    --help|-h)
      _show_help "$0"
      exit 0 ;;
    -*)
      _error "unknown option for check: $1" ;;
    *)
      if [[ "$run_selector_seen" == "true" ]]; then
        _error "Only one run id may be provided. Use: lumberhack check [latest|RUN_ID]."
      fi
      if ! run_requested="$(_check_normalize_run_selector "$1")"; then
        _error "Unknown run id: $1. Use 'lumberhack check', 'lumberhack check latest', or 'lumberhack check RUN_ID'."
      fi
      run_selector_seen=true
      shift ;;
  esac
done

_configure_output_mode "$quiet" "$json"
_setup
_ensure_dirs

RUN_ID="$(_check_select_run_readonly "$run_requested")"
RUN_DIR="${RUNS_DIR}/${RUN_ID}"
export RUN_ID RUN_DIR

CHECK_REPORT_JSON="$(_check_report_json "$RUN_ID")"
CHECK_REPORT_META_JSON="$(_check_ensure_agent_report_json "$RUN_ID" "$CHECK_REPORT_JSON" "$([[ "$fix" == "1" ]] && printf true || printf false)")"
CHECK_REPORT_JSON="$(jq -nc --argjson report "$CHECK_REPORT_JSON" --argjson check_report "$CHECK_REPORT_META_JSON" '$report + {check_report:$check_report}')"

if [[ "$fix" == "1" ]]; then
  CHECK_FIX_JSON="$(_check_run_agent_fix_json "$RUN_ID" "$CHECK_REPORT_JSON" "$CHECK_REPORT_META_JSON")"
  CHECK_REPORT_JSON="$(jq -nc --argjson report "$CHECK_REPORT_JSON" --argjson fix "$CHECK_FIX_JSON" '$report + {fix:$fix}')"
fi

if [[ "$json" == "1" ]]; then
  printf '%s\n' "$CHECK_REPORT_JSON"
else
  _print_check_report "$CHECK_REPORT_JSON"
fi
