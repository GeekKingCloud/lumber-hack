#!/usr/bin/env bash
# clean.sh — Archive inactive lumber-hack runs
#
# Usage:
#   lumberhack clean [--completed] [--keep SELECTOR...] [--dangerous] [--json|-j] [--quiet|-q]
#
# Aliases: mulch, sweep
#
# Options:
#   --completed  Include conservatively completed runs as cleanup candidates
#   --keep       Keep repeated, comma-separated, or space-separated run selectors
#   --dangerous  Archive selected candidates without interactive prompts
#   --json|-j    Output one machine-readable summary object
#   --quiet|-q   Suppress human-readable output
#   --help|-h    Show clean usage help and exit

# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/helpers.sh"

include_completed=0
dangerous=0
json=0
quiet=0
keep_selectors=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h) _show_help "${BASH_SOURCE[0]}"; exit 0 ;;
    --completed)
      include_completed=1
      shift ;;
    --dangerous)
      dangerous=1
      shift ;;
    --json|-j)
      json=1
      shift ;;
    --quiet|-q)
      quiet=1
      shift ;;
    --keep)
      shift
      [[ $# -gt 0 && "$1" != -* ]] || _error "--keep requires at least one selector"
      while [[ $# -gt 0 && "$1" != -* ]]; do
        [[ "$1" != ,* && "$1" != *, && "$1" != *,,* ]] || _error "--keep contains an empty selector"
        IFS=',' read -r -a selector_parts <<< "$1"
        for selector in "${selector_parts[@]}"; do
          [[ -n "$selector" ]] || _error "--keep contains an empty selector"
          keep_selectors+=("$selector")
        done
        shift
      done
      ;;
    -*) _error "unknown option for clean: $1" ;;
    *) _error "unexpected argument for clean: $1" ;;
  esac
done

_setup
_configure_output_mode "$quiet" "$json"

if [[ "$dangerous" != "1" ]] && ! _stdin_is_tty; then
  _error "clean requires an interactive TTY. Pass --dangerous for non-interactive cleanup."
fi

_acquire_project_command_lock "clean" false

all_runs_json="$(_cleanup_candidates_json 1)"
if [[ "$include_completed" == "1" ]]; then
  candidates_json="$all_runs_json"
else
  candidates_json="$(jq -c '[.[] | select(.completed | not)]' <<< "$all_runs_json")"
fi
kept_json='[]'
if [[ "${#keep_selectors[@]}" -gt 0 ]]; then
  if ! kept_json="$(_cleanup_resolve_keep_selectors "$all_runs_json" "${keep_selectors[@]}")"; then
    _error "invalid --keep selector. Select an existing active run with latest or a run number from 1 to 999."
  fi
fi

conflicts_json="$(_cleanup_live_conflicts_json)"
failures_json='[]'
archived_json='[]'
declined_json='[]'

if [[ "$(jq 'length' <<< "$conflicts_json")" -gt 0 ]]; then
  failures_json="$(jq -nc --argjson conflicts "$conflicts_json" \
    '[{kind:"live_work_detected",message:"Live lumber-hack work must be cancelled before cleanup. Run lumberhack cancel, then retry clean.",conflicts:$conflicts}]')"
else
  decisions_json="$(_cleanup_collect_decisions "$candidates_json" "$kept_json" "$dangerous")"
  archive_json="$(jq -c '.archive' <<< "$decisions_json")"
  declined_json="$(jq -c '.declined' <<< "$decisions_json")"

  while IFS=$'\t' read -r run_id expected_classification; do
    run_id="${run_id//$'\r'/}"
    expected_classification="${expected_classification//$'\r'/}"
    [[ -n "$run_id" ]] || continue
    conflicts_json="$(_cleanup_live_conflicts_json)"
    if [[ "$(jq 'length' <<< "$conflicts_json")" -gt 0 ]]; then
      failures_json="$(jq -nc --argjson existing "$failures_json" --arg run_id "$run_id" --argjson conflicts "$conflicts_json" \
        '$existing + [{kind:"live_work_detected",run_id:$run_id,message:"Live lumber-hack work appeared before archival. Run lumberhack cancel, then retry clean.",conflicts:$conflicts}]')"
      continue
    fi
    archive_result="$(_cleanup_archive_run "$run_id" "$expected_classification")"
    if [[ "$(jq -r '.ok' <<< "$archive_result")" == "true" ]]; then
      archive_path="$(jq -r '.path' <<< "$archive_result")"
      archive_path="${archive_path//$'\r'/}"
      relative_path="$(jq -r '.relative_path' <<< "$archive_result")"
      relative_path="${relative_path//$'\r'/}"
      archived_json="$(jq -nc --argjson existing "$archived_json" --arg run_id "$run_id" --arg path "$relative_path" \
        '$existing + [{run_id:$run_id,path:$path}]')"
    else
      failure_reason="$(jq -r '.reason' <<< "$archive_result")"
      failures_json="$(jq -nc --argjson existing "$failures_json" --arg run_id "$run_id" --arg message "$failure_reason" \
        '$existing + [{kind:"archive_failed",run_id:$run_id,message:$message}]')"
    fi
  done < <(jq -r --argjson selected "$archive_json" '.[] | select(.run_id as $id | $selected | index($id) != null) | [.run_id,.classification] | @tsv' <<< "$candidates_json")
fi

status="nothing_to_clean"
if [[ "$(jq 'length' <<< "$failures_json")" -gt 0 ]]; then
  status="partial_failure"
elif [[ "$(jq 'length' <<< "$archived_json")" -gt 0 ]]; then
  status="cleaned"
fi

summary_json="$(jq -n \
  --arg status "$status" \
  --arg project_root "$PROJECT_ROOT" \
  --argjson candidates "$candidates_json" \
  --argjson kept "$kept_json" \
  --argjson declined "$declined_json" \
  --argjson archived "$archived_json" \
  --argjson failures "$failures_json" \
  '{
    ok:($status != "partial_failure"),
    status:$status,
    project_root:$project_root,
    candidates:$candidates,
    classifications:($candidates | map({run_id,classification,completed})),
    kept_runs:$kept,
    declined_runs:$declined,
    archived:$archived,
    archived_paths:($archived | map(.path)),
    failures:$failures
  }')"

if [[ "$json" == "1" ]]; then
  printf '%s\n' "$summary_json"
elif [[ "$status" == "partial_failure" ]]; then
  _outf 'Cleanup refused or partially failed. No live work is stopped by clean. Run "lumberhack cancel", then retry.\n'
  while IFS=$'\t' read -r run_id path; do
    run_id="${run_id//$'\r'/}"
    path="${path//$'\r'/}"
    _outf 'Archived run %s: %s\n' "$run_id" "$path"
  done < <(jq -r '.[] | [.run_id,.path] | @tsv' <<< "$archived_json")
  while IFS=$'\t' read -r run_id reason; do
    run_id="${run_id//$'\r'/}"
    reason="${reason//$'\r'/}"
    if [[ -n "$run_id" ]]; then
      _outf 'Failed run %s: %s\n' "$run_id" "$reason"
    else
      _outf 'Failed cleanup: %s\n' "$reason"
    fi
  done < <(jq -r '.[] | [(.run_id // ""),.message] | @tsv' <<< "$failures_json")
elif [[ "$status" == "nothing_to_clean" ]]; then
  _outf 'No runs were archived.\n'
else
  _outf 'Archived %s run(s) under .lumber-hack/aborted-runs/.\n' "$(jq 'length' <<< "$archived_json")"
fi

[[ "$status" != "partial_failure" ]]
