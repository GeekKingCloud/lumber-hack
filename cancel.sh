#!/usr/bin/env bash
# cancel.sh — Stop live lumber-hack work recorded for this project
#
# Usage:
#   lumberhack cancel [--json] [--quiet|-q]
#
# Aliases: stump, terminate
#
# Options (Output):
#   --json      Output one machine-readable summary object
#   --quiet|-q  Suppress human-readable output
#   --help|-h   Show cancel usage help and exit

# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/helpers.sh"

json=0
quiet=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h) _show_help "${BASH_SOURCE[0]}"; exit 0 ;;
    --json)
      json=1
      shift ;;
    -j)
      _error "unknown option for cancel: $1" ;;
    --quiet|-q)
      quiet=1
      shift ;;
    -*)
      _error "unknown option for cancel: $1" ;;
    *)
      _error "unexpected argument for cancel: $1" ;;
  esac
done

_setup
_configure_output_mode "$quiet" "$json"

CANCEL_ITEMS_JSON='[]'

_cancel_term_grace_seconds() {
  printf '5'
}

_cancel_add_item() {
  local kind="$1" pid="$2" action="$3" command="$4" stage="$5" run_id="$6" log_path="$7" record_path="$8"

  CANCEL_ITEMS_JSON="$(jq -nc \
    --argjson existing "$CANCEL_ITEMS_JSON" \
    --arg kind "$kind" \
    --arg pid "$pid" \
    --arg action "$action" \
    --arg command "$command" \
    --arg stage "$stage" \
    --arg run_id "$run_id" \
    --arg log_path "$log_path" \
    --arg record_path "$record_path" \
    '$existing + [{
      kind: $kind,
      pid: (if $pid == "" then null else ($pid | tonumber) end),
      command: (if $command == "" then null else $command end),
      stage: (if $stage == "" then null else $stage end),
      run_id: (if $run_id == "" then null else $run_id end),
      action: $action,
      log_path: (if $log_path == "" then null else $log_path end),
      record_path: (if $record_path == "" then null else $record_path end)
    }]')"
}

_cancel_stop_pid() {
  local pid="$1"
  local action="stale_record_removed"
  local term_deadline=0

  if _pid_is_live "$pid"; then
    action="terminated"
    _signal_pid_tree "$pid" TERM
    term_deadline=$(( $(date +%s) + $(_cancel_term_grace_seconds) ))
    if ! _wait_for_pid_until "$pid" "$term_deadline"; then
      _signal_pid_tree "$pid" KILL
      action="killed"
    fi
  fi

  printf '%s' "$action"
}

_cancel_registry_records() {
  local registry_root="" record_file="" pid="" command="" stage="" run_id="" log_path="" action=""

  registry_root="$(_process_registry_root)"
  [[ -d "$registry_root" ]] || return 0

  for record_file in "$registry_root"/*.json; do
    [[ -f "$record_file" ]] || continue
    pid="$(jq -r '.pid // empty' "$record_file" 2>/dev/null || true)"
    command="$(jq -r '.command // empty' "$record_file" 2>/dev/null || true)"
    stage="$(jq -r '.stage // empty' "$record_file" 2>/dev/null || true)"
    run_id="$(jq -r '.run_id // empty' "$record_file" 2>/dev/null || true)"
    log_path="$(jq -r '.log_file // .stdout_file // empty' "$record_file" 2>/dev/null || true)"
    if [[ "$pid" =~ ^[0-9]+$ ]]; then
      action="$(_cancel_stop_pid "$pid")"
    else
      action="stale_record_removed"
    fi
    rm -f "$record_file" 2>/dev/null || true
    _cancel_add_item "registry" "$pid" "$action" "$command" "$stage" "$run_id" "$log_path" "$record_file"
  done
  rmdir "$registry_root" 2>/dev/null || true
  rmdir "$(_runtime_dir)" 2>/dev/null || true
}

_cancel_lock_field() {
  local lock_file="$1" field="$2"
  sed -n "s/^.*${field}=\\([^ ]*\\).*$/\\1/p" "$lock_file" 2>/dev/null | head -n 1
}

_cancel_lock_file() {
  local kind="$1" lock_file="$2" run_id="${3:-}"
  local pid="" command="" action="" lock_dir=""

  [[ -f "$lock_file" ]] || return 0
  pid="$(_cancel_lock_field "$lock_file" pid)"
  command="$(_cancel_lock_field "$lock_file" command)"
  if [[ "$pid" =~ ^[0-9]+$ ]]; then
    action="$(_cancel_stop_pid "$pid")"
  else
    action="stale_record_removed"
  fi

  if [[ ! "$pid" =~ ^[0-9]+$ ]] || ! _pid_is_live "$pid"; then
    lock_dir="$(dirname "$lock_file")"
    rm -f "$lock_file" 2>/dev/null || true
    rmdir "$lock_dir" 2>/dev/null || true
    if [[ "$kind" == "project_lock" ]]; then
      rmdir "$(dirname "$lock_dir")" 2>/dev/null || true
    fi
  fi

  _cancel_add_item "$kind" "$pid" "$action" "$command" "" "$run_id" "" "$lock_file"
}

_cancel_ownerless_project_lock() {
  local lock_dir="" lock_file="" attempt=0

  lock_dir="$(_project_lock_dir)"
  lock_file="$(_project_lock_file)"
  [[ -d "$lock_dir" && ! -f "$lock_file" ]] || return 0

  # mkdir reserves the lock immediately before its owner file is written. Wait
  # briefly, then remove only a reservation that remains ownerless and empty.
  while [[ "$attempt" -lt 20 && ! -f "$lock_file" ]]; do
    sleep 0.05
    attempt=$((attempt + 1))
  done
  [[ ! -f "$lock_file" ]] || return 0
  if rmdir "$lock_dir" 2>/dev/null; then
    rmdir "$(dirname "$lock_dir")" 2>/dev/null || true
    _cancel_add_item "project_lock" "" "stale_record_removed" "" "" "" "" "$lock_file"
  fi
}

_cancel_locks() {
  local run_lock_file="" run_id=""

  _cancel_ownerless_project_lock
  _cancel_lock_file "project_lock" "$(_project_lock_file)"
  if [[ -d "${RUNS_DIR:-}/" ]]; then
    for run_lock_file in "${RUNS_DIR}"/[0-9][0-9][0-9]/.lock/owner; do
      [[ -f "$run_lock_file" ]] || continue
      run_id="$(basename "$(dirname "$(dirname "$run_lock_file")")")"
      _cancel_lock_file "run_lock" "$run_lock_file" "$run_id"
    done
  fi
}

_cancel_registry_records
_cancel_locks

cancelled_count="$(jq '[.[] | select(.action == "terminated" or .action == "killed")] | length' <<< "$CANCEL_ITEMS_JSON")"
stale_count="$(jq '[.[] | select(.action == "stale_record_removed" or .action == "not_live")] | length' <<< "$CANCEL_ITEMS_JSON")"
status="idle"
if [[ "$cancelled_count" -gt 0 ]]; then
  status="cancelled"
elif [[ "$stale_count" -gt 0 ]]; then
  status="cleaned"
fi

if [[ "$json" == "1" ]]; then
  jq -n \
    --arg status "$status" \
    --arg project_root "$PROJECT_ROOT" \
    --argjson cancelled_count "$cancelled_count" \
    --argjson stale_count "$stale_count" \
    --argjson items "$CANCEL_ITEMS_JSON" \
    '{
      ok: true,
      status: $status,
      cancelled_count: $cancelled_count,
      stale_count: $stale_count,
      items: $items,
      project_root: $project_root
    }'
else
  if [[ "$(jq 'length' <<< "$CANCEL_ITEMS_JSON")" -eq 0 ]]; then
    _outf 'No live or stale lumber-hack work found for this project.\n'
  else
    while IFS= read -r line; do
      _outf '%s\n' "$line"
    done < <(jq -r '
      .[]
      | "- \(.kind): pid \(.pid // "unknown"), command \(.command // .stage // "unknown"), run \(.run_id // "none"), action \(.action)"
        + (if .log_path then ", log \(.log_path)" else "" end)
    ' <<< "$CANCEL_ITEMS_JSON")
  fi
fi
