#!/usr/bin/env bash
# cancel.sh — Stop live lumber-hack work recorded for this project
#
# Usage:
#   lumberhack cancel [--json|-j] [--quiet|-q]
#
# Aliases: stump, terminate
#
# Options (Output):
#   --json|-j   Output one machine-readable summary object
#   --quiet|-q  Suppress human-readable output
#   --help|-h   Show cancel usage help and exit

# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/helpers.sh"

json=0
quiet=0
stale_only=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h) _show_help "${BASH_SOURCE[0]}"; exit 0 ;;
    --lumberhack-internal-stale-only)
      stale_only=1
      shift ;;
    --json|-j)
      json=1
      shift ;;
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
CANCEL_PROJECT_REAL=""
CANCEL_STATE_REAL=""
CANCEL_REGISTRY_ROOT_REAL=""
CANCEL_REGISTRY_FILES=()
CANCEL_AUTH_ROOT_REAL=""
CANCEL_AUTH_FILES=()
CANCEL_RUN_LOCK_FILES=()

_cancel_canonical_dir() {
  (cd -P -- "$1" 2>/dev/null && pwd -P)
}

_cancel_require_link_free_dir() {
  local path="$1" expected="$2" label="$3" actual=""

  [[ -e "$path" || -L "$path" ]] || return 1
  [[ -d "$path" && ! -L "$path" ]] || _error "${label} must be a link-free directory: $path"
  actual="$(_cancel_canonical_dir "$path")" || _error "${label} cannot be resolved: $path"
  [[ "$actual" == "$expected" ]] || _error "${label} resolves outside project state: $path"
}

_cancel_require_link_free_file() {
  local path="$1" expected_parent="$2" label="$3" parent_real=""

  [[ -e "$path" || -L "$path" ]] || return 1
  [[ -f "$path" && ! -L "$path" ]] || _error "${label} must be a link-free file: $path"
  parent_real="$(_cancel_canonical_dir "$(dirname "$path")")" || _error "${label} parent cannot be resolved: $path"
  [[ "$parent_real" == "$expected_parent" ]] || _error "${label} resolves outside project state: $path"
}

_cancel_validate_registry_file() {
  local record_file="$1" name=""

  name="$(basename "$record_file")"
  [[ "$name" =~ ^[0-9]+\.json$ ]] || _error "Runtime registry record has an unsafe name: $record_file"
  _cancel_require_link_free_file "$record_file" "$CANCEL_REGISTRY_ROOT_REAL" "Runtime registry record"
}

_cancel_validate_run_lock_dir() {
  local lock_dir="$1" run_dir run_id runs_real

  run_dir="$(dirname "$lock_dir")"
  run_id="$(basename "$run_dir")"
  runs_real="$(_cancel_canonical_dir "$RUNS_DIR")" || _error "Project runs cannot be resolved: $RUNS_DIR"
  _cancel_require_link_free_dir "$run_dir" "$runs_real/$run_id" "Run lock ancestor"
  _cancel_require_link_free_dir "$lock_dir" "$runs_real/$run_id/.lock" "Run lock directory"
}

_cancel_validate_run_lock_file() {
  local lock_file="$1" lock_dir runs_real run_id

  lock_dir="$(dirname "$lock_file")"
  _cancel_validate_run_lock_dir "$lock_dir"
  run_id="$(basename "$(dirname "$lock_dir")")"
  runs_real="$(_cancel_canonical_dir "$RUNS_DIR")" || _error "Project runs cannot be resolved: $RUNS_DIR"
  _cancel_require_link_free_file "$lock_file" "$runs_real/$run_id/.lock" "Run lock owner"
}

_cancel_prepare_boundaries() {
  local project_real="" runtime_dir registry_root record_file auth_root auth_file run_dir lock_dir lock_file run_id runs_real

  [[ -d "$PROJECT_ROOT" && ! -L "$PROJECT_ROOT" ]] || _error "Project root must be a link-free directory: $PROJECT_ROOT"
  project_real="$(_cancel_canonical_dir "$PROJECT_ROOT")" || _error "Project root cannot be resolved: $PROJECT_ROOT"
  CANCEL_PROJECT_REAL="$project_real"
  _cancel_require_link_free_dir "$LH_DIR" "$project_real/.lumber-hack" "Project state"
  CANCEL_STATE_REAL="$(_cancel_canonical_dir "$LH_DIR")"

  runtime_dir="$(_runtime_dir)"
  registry_root="$(_process_registry_root)"
  if [[ -e "$runtime_dir" || -L "$runtime_dir" ]]; then
    _cancel_require_link_free_dir "$runtime_dir" "$CANCEL_STATE_REAL/runtime" "Runtime directory"
  fi
  if [[ -e "$registry_root" || -L "$registry_root" ]]; then
    _cancel_require_link_free_dir "$registry_root" "$CANCEL_STATE_REAL/runtime/processes" "Runtime registry"
    CANCEL_REGISTRY_ROOT_REAL="$(_cancel_canonical_dir "$registry_root")"
    for record_file in "$registry_root"/*.json; do
      [[ -e "$record_file" || -L "$record_file" ]] || continue
      _cancel_validate_registry_file "$record_file"
      CANCEL_REGISTRY_FILES+=("$record_file")
    done
  fi

  auth_root="$(_authenticated_process_registry_root)" || _error "Per-user cancellation state is unavailable or unsafe"
  CANCEL_AUTH_ROOT_REAL="$auth_root"
  for auth_file in "$auth_root"/*.json; do
    [[ -e "$auth_file" || -L "$auth_file" ]] || continue
    [[ -f "$auth_file" && ! -L "$auth_file" ]] || _error "Authenticated process record must be a link-free file: $auth_file"
    _runtime_auth_record_valid "$auth_file" || _error "Authenticated process record failed integrity validation: $auth_file"
    CANCEL_AUTH_FILES+=("$auth_file")
  done

  _project_lock_validate_ancestors || _error "${LH_PROJECT_LOCK_ERROR:-Project command lock path is unsafe}"
  _run_retry_validate_runs_root
  runs_real="$(_cancel_canonical_dir "$RUNS_DIR")"
  for run_dir in "${RUNS_DIR}"/[0-9][0-9][0-9]; do
    [[ -e "$run_dir" || -L "$run_dir" ]] || continue
    run_id="$(basename "$run_dir")"
    _cancel_require_link_free_dir "$run_dir" "$runs_real/$run_id" "Run lock ancestor"
    lock_dir="$run_dir/.lock"
    [[ -e "$lock_dir" || -L "$lock_dir" ]] || continue
    _cancel_require_link_free_dir "$lock_dir" "$runs_real/$run_id/.lock" "Run lock directory"
    lock_file="$lock_dir/owner"
    [[ -e "$lock_file" || -L "$lock_file" ]] || continue
    _cancel_require_link_free_file "$lock_file" "$runs_real/$run_id/.lock" "Run lock owner"
    CANCEL_RUN_LOCK_FILES+=("$lock_file")
  done
}

_cancel_sanitize_terminal_stream() {
  jq -Rr '
    gsub("\u001b\\][^\u0007]*(\u0007|\u001b\\\\)"; "")
    | gsub("\u001b\\[[0-?]*[ -/]*[@-~]"; "")
    | gsub("\u001b[P_X^][^\u001b]*(\u001b\\\\)"; "")
    | gsub("[\u0000-\u0008\u000b\u000c\u000e-\u001f\u007f-\u009f]"; "")
  ' | tr -d '\r'
}

_cancel_terminal_json() {
  local input_json="$1"

  printf '%s\n' "$input_json" | jq -c '
    def terminal_safe:
      gsub("\u001b\\][^\u0007]*(\u0007|\u001b\\\\)"; "")
      | gsub("\u001b\\[[0-?]*[ -/]*[@-~]"; "")
      | gsub("\u001b[P_X^][^\u001b]*(\u001b\\\\)"; "")
      | gsub("[\u0000-\u001f\u007f-\u009f]"; " ");
    def sanitize:
      if type == "object" then with_entries(.value |= sanitize)
      elif type == "array" then map(sanitize)
      elif type == "string" then terminal_safe
      else .
      end;
    sanitize
  ' | tr -d '\r'
}

_cancel_term_grace_seconds() {
  printf '5'
}

_cancel_add_item() {
  local kind="$1" pid="$2" action="$3" command="$4" stage="$5" run_id="$6" log_path="$7" record_path="$8"
  local detail="${9:-}"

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
    --arg detail "$detail" \
    '$existing + [{
      kind: $kind,
      pid: (if $pid == "" then null else ($pid | tonumber) end),
      command: (if $command == "" then null else $command end),
      stage: (if $stage == "" then null else $stage end),
      run_id: (if $run_id == "" then null else $run_id end),
      action: $action,
      detail: (if $detail == "" then null else $detail end),
      log_path: (if $log_path == "" then null else $log_path end),
      record_path: (if $record_path == "" then null else $record_path end)
    }]')"
}

_cancel_stop_pid() {
  local pid="$1" expected_identity="$2"
  local action="stale_record_removed"
  local term_deadline=0

  if _pid_is_live "$pid" && _process_identity_matches "$pid" "$expected_identity"; then
    action="terminated"
    _signal_pid_tree "$pid" TERM "$expected_identity" || {
      printf 'identity_mismatch_ignored'
      return 0
    }
    term_deadline=$(( $(date +%s) + $(_cancel_term_grace_seconds) ))
    if ! _wait_for_pid_until "$pid" "$term_deadline"; then
      if _process_identity_matches "$pid" "$expected_identity"; then
        _signal_pid_tree "$pid" KILL "$expected_identity" || {
          printf 'identity_mismatch_ignored'
          return 0
        }
        action="killed"
      fi
    fi
  fi

  printf '%s' "$action"
}

_cancel_file_hash() {
  local path="$1"
  [[ -f "$path" && ! -L "$path" ]] || return 1
  git hash-object "$path" 2>/dev/null
}

_cancel_remove_file_if_same() {
  local path="$1" expected_hash="$2"
  local actual_hash=""

  [[ -n "$expected_hash" && -f "$path" && ! -L "$path" ]] || return 1
  actual_hash="$(_cancel_file_hash "$path")" || return 1
  [[ "$actual_hash" == "$expected_hash" ]] || return 1
  rm -f "$path" 2>/dev/null
}

_cancel_registry_records() {
  local auth_file="" auth_hash="" pid="" kind="" generation="" process_identity="" identity_state="" command="" stage="" run_id="" log_path="" action=""
  local record_file="" record_hash="" credential_id="" paired_auth_file="" detail=""

  for auth_file in "${CANCEL_AUTH_FILES[@]+"${CANCEL_AUTH_FILES[@]}"}"; do
    [[ -f "$auth_file" && ! -L "$auth_file" ]] || continue
    _runtime_auth_record_valid "$auth_file" || _error "Authenticated process record changed during cancellation: $auth_file"
    auth_hash="$(_cancel_file_hash "$auth_file")" || _error "Authenticated process record could not be fingerprinted safely: $auth_file"
    pid="$(jq -r '.pid' "$auth_file")"
    kind="$(jq -r '.kind' "$auth_file")"
    generation="$(jq -r '.generation' "$auth_file")"
    process_identity="$(jq -r '.process_identity' "$auth_file")"
    command="$(jq -r '.command // empty' "$auth_file")"
    stage="$(jq -r '.stage // empty' "$auth_file")"
    run_id="$(jq -r '.run_id // empty' "$auth_file")"
    log_path="$(jq -r '.log_file // empty' "$auth_file")"
    detail=""

    identity_state="$(_process_identity_state "$pid" "$process_identity")"
    if (( stale_only )) && [[ "$identity_state" == match || "$identity_state" == unknown ]]; then
      _error "Project work may still be active. Wait for it to finish or explicitly run lumberhack cancel."
    fi
    case "$identity_state" in
      dead)
        action="stale_record_removed"
        ;;
      mismatch)
        action="stale_identity_record_removed"
        detail="authenticated process start identity no longer matches; no signal was sent"
        ;;
      unknown)
        action="identity_unavailable_ignored"
        detail="live process identity could not be verified; record retained and no signal was sent"
        ;;
      match)
        action="$(_cancel_stop_pid "$pid" "$process_identity")"
        if [[ "$action" == "identity_mismatch_ignored" ]]; then
          action="stale_identity_record_removed"
          detail="process identity changed before signaling; stale records were removed without sending a signal"
        fi
        ;;
    esac

    if [[ "$kind" == "watchdog" && -n "$CANCEL_REGISTRY_ROOT_REAL" ]]; then
      record_file="$(_process_registry_root)/${pid}.json"
      if [[ -e "$record_file" || -L "$record_file" ]]; then
        _cancel_validate_registry_file "$record_file"
        record_hash="$(_cancel_file_hash "$record_file")" || _error "Runtime registry record could not be fingerprinted safely: $record_file"
        credential_id="$(jq -r '.credential_id // empty' "$record_file" 2>/dev/null || true)"
        if [[ "$credential_id" == "$generation" && "$action" != "identity_unavailable_ignored" ]]; then
          _cancel_remove_file_if_same "$record_file" "$record_hash" || true
        fi
      fi
    fi
    if [[ "$action" != "identity_mismatch_ignored" && "$action" != "identity_unavailable_ignored" ]]; then
      _runtime_auth_record_valid "$auth_file" "$kind" "$pid" "$generation" &&
        _cancel_remove_file_if_same "$auth_file" "$auth_hash" || true
    fi
    _cancel_add_item "$kind" "$pid" "$action" "$command" "$stage" "$run_id" "$log_path" "$auth_file" "$detail"
  done

  if [[ -n "$CANCEL_REGISTRY_ROOT_REAL" ]]; then
    for record_file in "${CANCEL_REGISTRY_FILES[@]+"${CANCEL_REGISTRY_FILES[@]}"}"; do
      [[ -e "$record_file" || -L "$record_file" ]] || continue
      _cancel_validate_registry_file "$record_file"
      pid="$(jq -r '.pid // empty' "$record_file" 2>/dev/null || true)"
      credential_id="$(jq -r '.credential_id // empty' "$record_file" 2>/dev/null || true)"
      paired_auth_file="$(_runtime_watchdog_auth_record_for_project_record "$record_file" 2>/dev/null || true)"
      [[ -z "$paired_auth_file" ]] || continue
      action="unauthenticated_record_removed"
      detail="project-local process metadata had no matching external credential; it was removed without signaling any PID"
      record_hash="$(_cancel_file_hash "$record_file")" || continue
      _cancel_remove_file_if_same "$record_file" "$record_hash" || true
      _cancel_add_item "registry" "$pid" "$action" "" "" "" "" "$record_file" "$detail"
    done
    _cancel_require_link_free_dir "$(_process_registry_root)" "$CANCEL_STATE_REAL/runtime/processes" "Runtime registry"
    rmdir "$(_process_registry_root)" 2>/dev/null || true
  fi
}

_cancel_lock_field() {
  local lock_file="$1" field="$2"
  sed -n "s/^.*${field}=\\([^ ]*\\).*$/\\1/p" "$lock_file" 2>/dev/null | head -n 1
}

_cancel_lock_file() {
  local kind="$1" lock_file="$2" run_id="${3:-}"
  local pid="" command="" action="" lock_dir="" process_identity="" identity_state="" lock_hash=""

  [[ -e "$lock_file" || -L "$lock_file" ]] || return 0
  lock_hash="$(_cancel_file_hash "$lock_file")" || _error "Lock owner could not be fingerprinted safely: $lock_file"
  if [[ "$kind" == "project_lock" ]]; then
    _project_lock_validate_ancestors || _error "${LH_PROJECT_LOCK_ERROR:-Project command lock path is unsafe}"
    pid="$(_project_lock_owner_pid "$lock_file")"
    command="$(_project_lock_owner_field "$lock_file" command)"
    process_identity="$(_project_lock_owner_field "$lock_file" process_identity)"
  else
    _cancel_validate_run_lock_file "$lock_file"
    pid="$(_cancel_lock_field "$lock_file" pid)"
    command="$(_cancel_lock_field "$lock_file" command)"
    process_identity="$(_cancel_lock_field "$lock_file" process_identity)"
  fi
  if [[ "$pid" =~ ^[0-9]+$ ]]; then
    if [[ "$kind" == "project_lock" ]]; then
      _project_lock_validate_ancestors || _error "${LH_PROJECT_LOCK_ERROR:-Project command lock path is unsafe}"
    else
      _cancel_validate_run_lock_file "$lock_file"
    fi
    identity_state="$(_process_identity_state "$pid" "$process_identity")"
    case "$identity_state" in
      dead) action="stale_record_removed" ;;
      mismatch|match|unknown) action="unauthenticated_lock_ignored" ;;
    esac
  else
    action="stale_record_removed"
  fi

  if (( stale_only )) && [[ "$action" == unauthenticated_lock_ignored ]]; then
    _error "Project lock still in use. Wait for the owner to finish or inspect lumberhack cancel."
  fi
  if [[ "$action" == "stale_record_removed" ]]; then
    lock_dir="$(dirname "$lock_file")"
    if [[ -e "$lock_file" || -L "$lock_file" ]]; then
      if [[ "$kind" == "project_lock" ]]; then
        _project_lock_validate_ancestors || _error "${LH_PROJECT_LOCK_ERROR:-Project command lock path is unsafe}"
      else
        _cancel_validate_run_lock_file "$lock_file"
      fi
      _cancel_remove_file_if_same "$lock_file" "$lock_hash" || return 0
    fi
    if [[ "$kind" == "project_lock" ]]; then
      _project_lock_validate_ancestors || _error "${LH_PROJECT_LOCK_ERROR:-Project command lock path is unsafe}"
    elif [[ -e "$lock_dir" || -L "$lock_dir" ]]; then
      _cancel_validate_run_lock_dir "$lock_dir"
    fi
    rmdir "$lock_dir" 2>/dev/null || true
    if [[ "$kind" == "project_lock" ]]; then
      _project_lock_validate_ancestors || _error "${LH_PROJECT_LOCK_ERROR:-Project command lock path is unsafe}"
      rmdir "$(dirname "$lock_dir")" 2>/dev/null || true
    fi
  fi

  _cancel_add_item "$kind" "$pid" "$action" "$command" "" "$run_id" "" "$lock_file"
}

_cancel_ownerless_project_lock() {
  local lock_dir="" lock_file="" attempt=0

  lock_dir="$(_project_lock_dir)"
  lock_file="$(_project_lock_file)"
  _project_lock_validate_ancestors || _error "${LH_PROJECT_LOCK_ERROR:-Project command lock path is unsafe}"
  [[ -d "$lock_dir" && ! -f "$lock_file" ]] || return 0

  # mkdir reserves the lock immediately before its owner file is written. Wait
  # briefly, then remove only a reservation that remains ownerless and empty.
  while [[ "$attempt" -lt 20 && ! -f "$lock_file" ]]; do
    sleep 0.05
    attempt=$((attempt + 1))
  done
  [[ ! -f "$lock_file" ]] || return 0
  _project_lock_validate_ancestors || _error "${LH_PROJECT_LOCK_ERROR:-Project command lock path is unsafe}"
  if rmdir "$lock_dir" 2>/dev/null; then
    rmdir "$(dirname "$lock_dir")" 2>/dev/null || true
    _cancel_add_item "project_lock" "" "stale_record_removed" "" "" "" "" "$lock_file"
  fi
}

_cancel_locks() {
  local run_lock_file="" run_id=""

  _cancel_ownerless_project_lock
  _cancel_lock_file "project_lock" "$(_project_lock_file)"
  for run_lock_file in "${CANCEL_RUN_LOCK_FILES[@]+"${CANCEL_RUN_LOCK_FILES[@]}"}"; do
    [[ -e "$run_lock_file" || -L "$run_lock_file" ]] || continue
    run_id="$(basename "$(dirname "$(dirname "$run_lock_file")")")"
    _cancel_lock_file "run_lock" "$run_lock_file" "$run_id"
  done
}

_cancel_prepare_boundaries
_cancel_registry_records
_cancel_locks

cancelled_count="$(jq '[.[] | select(.action == "terminated" or .action == "killed")] | length' <<< "$CANCEL_ITEMS_JSON")"
stale_count="$(jq '[.[] | select(.action == "stale_record_removed" or .action == "stale_identity_record_removed" or .action == "unauthenticated_record_removed" or .action == "not_live")] | length' <<< "$CANCEL_ITEMS_JSON")"
ignored_count="$(jq '[.[] | select(.action == "identity_mismatch_ignored" or .action == "identity_unavailable_ignored" or .action == "unauthenticated_lock_ignored")] | length' <<< "$CANCEL_ITEMS_JSON")"
status="idle"
if [[ "$cancelled_count" -gt 0 ]]; then
  status="cancelled"
elif [[ "$ignored_count" -gt 0 ]]; then
  status="identity_mismatch"
elif [[ "$stale_count" -gt 0 ]]; then
  status="cleaned"
fi

if [[ "$json" == "1" ]]; then
  jq -n \
    --arg status "$status" \
    --arg project_root "$PROJECT_ROOT" \
    --argjson cancelled_count "$cancelled_count" \
    --argjson stale_count "$stale_count" \
    --argjson ignored_count "$ignored_count" \
    --argjson items "$CANCEL_ITEMS_JSON" \
    '{
      ok: true,
      status: $status,
      cancelled_count: $cancelled_count,
      stale_count: $stale_count,
      ignored_count: $ignored_count,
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
        + (if .detail then ", detail \(.detail)" else "" end)
        + (if .log_path then ", log \(.log_path)" else "" end)
    ' <<< "$(_cancel_terminal_json "$CANCEL_ITEMS_JSON")" | _cancel_sanitize_terminal_stream)
  fi
fi
