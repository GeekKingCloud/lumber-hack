#!/usr/bin/env bash
# retry.sh - create a validated planning-lineage retry run
#
# Usage:
#   lumberhack retry [latest|RUN_ID] [options]
#
# Aliases: salvage, stim
#
# Options:
#   --assume           Let assessment resolve unanswered questions with a coding agent
#
# Options (Output):
#   --json             Output machine-readable retry and pipeline state
#   --quiet|-q         Suppress human-readable output
#   --help|-h          Show retry usage help and exit

# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

LUMBERHACK_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
source "$LUMBERHACK_DIR/funcs/helpers.sh"

_retry_normalize_selector() {
  case "${1:-latest}" in
    latest) printf 'latest\n' ;;
    ''|*[!0-9]*) return 1 ;;
    *) printf '%03d\n' "$((10#$1))" ;;
  esac
}

selector="latest"
selector_seen=0
assume=0
json=0
quiet=0
retry_destination_pending=0
destination_id=""
destination_dir=""

_retry_exit_cleanup() {
  local exit_status=$?
  local classification archive_result
  trap - EXIT
  if [[ "$retry_destination_pending" == "1" && -n "$destination_id" && -d "$destination_dir" ]]; then
    _release_run_lock
    classification="$(_cleanup_run_classification "$destination_dir")"
    archive_result="$(_cleanup_archive_run "$destination_id" "$classification")"
    if ! jq -e '.ok == true' <<< "$archive_result" >/dev/null 2>&1; then
      printf 'Error: Retry destination %s could not be archived after preparation failed.\n' "$destination_id" >&2
    fi
  fi
  _release_project_command_lock
  exit "$exit_status"
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h) _show_help "$0"; exit 0 ;;
    --assume) assume=1; shift ;;
    --json) json=1; shift ;;
    --quiet|-q) quiet=1; shift ;;
    -j|--skip|--fix|--no-fix|--scan-from|--assess-from|--run)
      _error "unknown option for retry: $1" ;;
    -*) _error "unknown option for retry: $1" ;;
    *)
      [[ "$selector_seen" -eq 0 ]] || _error "Only one run id may be provided. Use: lumberhack retry [latest|RUN_ID]."
      selector="$(_retry_normalize_selector "$1")" || _error "Unknown run id: $1. Use 'latest' or a numeric run ID."
      selector_seen=1
      shift ;;
  esac
done

_setup
_ensure_dirs
_configure_output_mode "$quiet" "$json"
_acquire_project_command_lock "retry" false
trap _retry_exit_cleanup EXIT
_run_retry_validate_runs_root

if [[ "$selector" == "latest" ]]; then
  source_id="$(_latest_existing_run_id)"
  [[ -n "$source_id" ]] || _error "No previous runs found."
else
  source_id="$selector"
fi
source_dir="${RUNS_DIR}/${source_id}"
[[ -d "$source_dir" ]] || _error "Run id not found: $source_id"

_run_retry_validate_source_path "$source_dir"
first_stage="$(_run_retry_first_incomplete_stage "$source_dir")"
apply_state="$(_run_retry_classify_apply "$source_dir")"
if [[ "$first_stage" == "retry_blocked_partial_apply" ]]; then
  if [[ "$json" == "1" ]]; then
    jq -n --arg run_id "$source_id" --arg status "$first_stage" --arg apply_state "$apply_state" \
      '{run_id:$run_id,status:$status,apply_state:$apply_state}'
    exit 1
  fi
  _error "Run ${source_id} has an ambiguous or partial apply attempt. Record apply-reconciliation.json before retry; apply will not be replayed."
fi

if ! source_hash_before="$(_run_retry_tree_hash "$source_dir")"; then
  _error "Retry source run ${source_id} could not be hashed safely."
fi
_setup_run
destination_id="$RUN_ID"
destination_dir="$RUN_DIR"
retry_destination_pending=1

_run_retry_copy_prefix "$source_dir" "$destination_dir" "$first_stage"
if retry_link_path="$(_run_retry_validate_tree_no_links "$destination_dir")"; then
  :
else
  _error "Retry destination contains a symbolic link and cannot be launched: ${retry_link_path:-unknown path}"
fi
_run_retry_write_meta "$source_dir" "$destination_dir" "$source_id" "$destination_id" "$first_stage" "$source_hash_before" "$apply_state"

if [[ "$first_stage" == "pipeline_complete" ]]; then
  inherited_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  if [[ -f "$source_dir/apply-receipt.json" ]]; then
    jq --arg source_run_id "$source_id" --arg inherited_at "$inherited_at" \
      '.origin_run_id = (.origin_run_id // $source_run_id)
       | .origin_attempt_id = (.origin_attempt_id // .attempt_id)
       | .origin_evidence_type = (.origin_evidence_type // "receipt")
       | .inheritance_chain = ((.inheritance_chain // []) + [$source_run_id])
       | . + {inherited_from_run:$source_run_id,inherited_at:$inherited_at}' \
      "$source_dir/apply-receipt.json" > "$destination_dir/apply-receipt.json"
    inherited_apply="$(cat "$destination_dir/apply-receipt.json")"
  else
    jq --arg source_run_id "$source_id" --arg inherited_at "$inherited_at" \
      '.origin_run_id = (.origin_run_id // $source_run_id)
       | .origin_attempt_id = (.origin_attempt_id // .attempt_id)
       | .origin_evidence_type = (.origin_evidence_type // "reconciliation")
       | .inheritance_chain = ((.inheritance_chain // []) + [$source_run_id])
       | . + {inherited_from_run:$source_run_id,inherited_at:$inherited_at}' \
      "$source_dir/apply-reconciliation.json" > "$destination_dir/apply-reconciliation.json"
    inherited_apply="$(jq -c --arg source_run_id "$source_id" --arg inherited_at "$inherited_at" \
      '.apply
       | .origin_run_id = (.origin_run_id // $source_run_id)
       | .origin_attempt_id = (.origin_attempt_id // .attempt_id)
       | .origin_evidence_type = (.origin_evidence_type // "reconciliation")
       | .inheritance_chain = ((.inheritance_chain // []) + [$source_run_id])
       | . + {status:"completed",inherited_from_run:$source_run_id,inherited_at:$inherited_at,reconciled:true}' \
      "$source_dir/meta.json")"
  fi
  meta_tmp="$(mktemp)"
  jq --argjson apply "$inherited_apply" \
    '.status = "pipeline_complete" | .apply = $apply' \
    "$destination_dir/meta.json" > "$meta_tmp" && mv "$meta_tmp" "$destination_dir/meta.json"
fi

_write_execution_memory "$destination_dir"
if ! source_hash_after="$(_run_retry_tree_hash "$source_dir")"; then
  source_hash_after="unreadable"
fi
_run_retry_validate_source_path "$source_dir"
jq -n \
  --arg source_run_id "$source_id" --arg retry_run_id "$destination_id" \
  --arg first_incomplete_stage "$first_stage" --arg apply_state "$apply_state" \
  --arg source_hash_before "$source_hash_before" --arg source_hash_after "$source_hash_after" \
  --arg created_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  '{source_run_id:$source_run_id,retry_run_id:$retry_run_id,first_incomplete_stage:$first_incomplete_stage,
    apply_state:$apply_state,source_hash_before:$source_hash_before,source_hash_after:$source_hash_after,
    source_immutable:($source_hash_before == $source_hash_after),created_at:$created_at}' \
  > "$destination_dir/retry-lineage.json"

if [[ "$source_hash_before" != "$source_hash_after" ]]; then
  meta_tmp="$(mktemp)"
  jq '.status = "retry_source_drift"' "$destination_dir/meta.json" > "$meta_tmp" && mv "$meta_tmp" "$destination_dir/meta.json"
  drift_classification="$(_cleanup_run_classification "$destination_dir")"
  drift_archive="$(_cleanup_archive_run "$destination_id" "$drift_classification")"
  if jq -e '.ok == true' <<< "$drift_archive" >/dev/null 2>&1; then
    retry_destination_pending=0
    _error "Retry source run ${source_id} changed while it was being copied; rejected destination ${destination_id} was archived and not launched."
  fi
  _error "Retry source run ${source_id} changed while it was being copied; destination ${destination_id} was not launched and could not be archived safely."
fi

_release_run_lock
retry_destination_pending=0
if [[ "$first_stage" == "pipeline_complete" ]]; then
  if [[ "$json" == "1" ]]; then
    jq -n --arg run_id "$destination_id" --arg source_run_id "$source_id" --arg status "pipeline_complete" \
      --arg first_incomplete_stage "$first_stage" --arg lineage "$destination_dir/retry-lineage.json" \
      '{run_id:$run_id,source_run_id:$source_run_id,status:$status,first_incomplete_stage:$first_incomplete_stage,lineage:$lineage,executed_steps:[]}'
  else
    _outf 'Retry run %s created from run %s. Pipeline already complete; no stages executed.\n' "$destination_id" "$source_id"
  fi
  exit 0
fi

run_args=(--lumberhack-internal-target-run "$destination_id" --lumberhack-internal-start-stage "$first_stage")
[[ "$assume" -eq 1 ]] && run_args+=(--assume)
[[ "$quiet" -eq 1 ]] && run_args+=(--quiet)
if [[ "$json" -eq 1 ]]; then
  pipeline_output="$("${BASH:-bash}" "$LUMBERHACK_DIR/run.sh" "${run_args[@]}" --json --quiet)"
  printf '%s\n' "$pipeline_output" | jq \
    --arg source_run_id "$source_id" --arg first_incomplete_stage "$first_stage" \
    --arg lineage "$destination_dir/retry-lineage.json" \
    '. + {source_run_id:$source_run_id,first_incomplete_stage:$first_incomplete_stage,lineage:$lineage}'
else
  "${BASH:-bash}" "$LUMBERHACK_DIR/run.sh" "${run_args[@]}"
fi
