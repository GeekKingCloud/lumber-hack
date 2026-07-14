#!/usr/bin/env bash
# runs.sh — run directory and run-lock helpers
#
# Run IDs are monotonic across active and aborted runs. Run locks are narrower
# than the project command lock: they protect one run directory while allowing
# read-only commands or other run selection logic to reason about state.

if [[ -n "${_RUNS_SH_LOADED:-}" ]]; then return 0; fi
_RUNS_SH_LOADED=1

LH_RUN_LOCK_DIR=""
LH_RUN_LOCK_FILE=""
LH_RUN_LOCK_OWNER_PID=""
LH_RUN_LOCKED_RUN_ID=""
LH_RUN_LOCK_ID=""
LH_RUN_LOCK_TOKEN=""
LH_RUN_LOCK_TOKEN_HASH=""
LH_RUN_LOCK_AUTH_FILE=""

_runs_validate_or_create_root() {
  local project_root="${PROJECT_ROOT:-}" project_real="" state_real="" runs_real=""

  [[ -n "${LH_DIR:-}" && -n "${RUNS_DIR:-}" ]] || return 1
  [[ -n "$project_root" ]] || project_root="$(dirname "$LH_DIR")"
  [[ -d "$project_root" ]] && ! _runtime_path_is_link "$project_root" || _error "Project root must be a link-free directory: $project_root"
  project_real="$(cd -P -- "$project_root" 2>/dev/null && pwd -P)" || _error "Project root is unavailable: $project_root"
  [[ -d "$LH_DIR" ]] && ! _runtime_path_is_link "$LH_DIR" || _error "Project state must be a link-free directory: $LH_DIR"
  state_real="$(cd -P -- "$LH_DIR" 2>/dev/null && pwd -P)" || _error "Project state is unavailable: $LH_DIR"
  [[ "$state_real" == "$project_real/.lumber-hack" ]] || _error "Project state resolves outside the project root: $state_real"
  if [[ ! -e "$RUNS_DIR" ]] && ! _runtime_path_is_link "$RUNS_DIR"; then
    mkdir "$RUNS_DIR" 2>/dev/null || _error "Project runs could not be created safely: $RUNS_DIR"
  fi
  [[ -d "$RUNS_DIR" ]] && ! _runtime_path_is_link "$RUNS_DIR" || _error "Project runs must be a link-free directory: $RUNS_DIR"
  runs_real="$(cd -P -- "$RUNS_DIR" 2>/dev/null && pwd -P)" || _error "Project runs are unavailable: $RUNS_DIR"
  [[ "$runs_real" == "$state_real/runs" ]] || _error "Project runs resolve outside project state: $runs_real"
}

_runs_validate_run_write_target() {
  local run_dir="$1" runs_real="" run_real="" run_id=""

  _runs_validate_or_create_root
  run_id="$(basename "$run_dir")"
  [[ "$run_id" =~ ^[0-9]{3}$ ]] || _error "Run write target has a non-canonical id: $run_dir"
  [[ -d "$run_dir" ]] && ! _runtime_path_is_link "$run_dir" || _error "Run write target must be a link-free directory: $run_dir"
  runs_real="$(cd -P -- "$RUNS_DIR" 2>/dev/null && pwd -P)" || _error "Project runs are unavailable: $RUNS_DIR"
  run_real="$(cd -P -- "$run_dir" 2>/dev/null && pwd -P)" || _error "Run write target is unavailable: $run_dir"
  [[ "$run_real" == "$runs_real/$run_id" ]] || _error "Run write target resolves outside project runs: $run_real"
}

# ── Run ID generation ─────────────────────────────────────────────────────────
# Existing and aborted run IDs both reserve their number so retries never reuse
# a run ID that already appeared in user-visible history.
_existing_run_ids() {
  local path=""
  local run_name=""

  _runs_validate_or_create_root

  for path in "${LH_DIR}/runs"/[0-9][0-9][0-9]; do
    [[ -d "$path" ]] || continue
    run_name="$(basename "$path")"
    [[ "$run_name" =~ ^[0-9]{3}$ ]] || continue
    printf '%s\n' "$run_name"
  done | sort -n
}

_latest_existing_run_id() {
  _existing_run_ids | tail -1
}

_run_has_completed_apply_evidence() {
  local meta_file="$1"

  [[ -f "$meta_file" ]] || return 1
  jq -e '
    ((.status // "") == "adapter_apply_complete" or (.status // "") == "pipeline_complete")
    and (.apply.status // "") == "completed"
  ' "$meta_file" >/dev/null 2>&1
}

_archived_run_ids() {
  local path=""
  local archive_name=""
  local run_id=""

  [[ -d "${LH_DIR}/aborted-runs" ]] || return 0

  for path in "${LH_DIR}/aborted-runs"/*; do
    [[ -d "$path" ]] || continue
    archive_name="$(basename "$path")"
    [[ "$archive_name" =~ ^([0-9]+)- ]] || continue
    run_id="${BASH_REMATCH[1]}"
    printf '%03d\n' "$((10#$run_id))"
  done | sort -n
}

_reserved_run_ids() {
  {
    _existing_run_ids
    _archived_run_ids
  } | sort -n
}

_latest_reserved_run_id() {
  _reserved_run_ids | tail -1
}

_generate_run_id() {
  local last_id path run_name

  _runs_validate_or_create_root
  for path in "${LH_DIR}/runs"/[0-9]*; do
    [[ -d "$path" ]] || continue
    run_name="$(basename "$path")"
    if [[ "$run_name" =~ ^[0-9]+$ ]] && (( 10#$run_name > 999 )); then
      _error "Run ID space exhausted: non-canonical run ${run_name} exists beyond 999. Migrate project run history before starting another run."
    fi
  done

  last_id="$(_latest_reserved_run_id)"
  
  if [[ -z "$last_id" ]]; then
    # No runs yet, start at 001
    printf "001"
  else
    if (( 10#$last_id >= 999 )); then
      _error "Run ID space exhausted at 999. Archive or migrate project run history before starting another run."
    fi
    # Run IDs are intentionally fixed-width until the whole persistence contract
    # can be migrated atomically.
    printf "%03d" $((10#$last_id + 1))
  fi
}

_run_lock_file() {
  local run_id="${1:-${RUN_ID:-}}"
  local run_dir="${2:-}"

  if [[ -z "$run_dir" ]]; then
    if [[ -n "$run_id" ]]; then
      run_dir="${RUNS_DIR}/${run_id}"
    elif [[ -n "${RUN_DIR:-}" ]]; then
      run_dir="${RUN_DIR}"
    else
      return 1
    fi
  fi

  printf '%s\n' "${run_dir}/.lock/owner"
}

_run_lock_dir() {
  local lock_file
  lock_file="$(_run_lock_file "$@")" || return 1
  dirname "$lock_file"
}

_run_lock_validate_paths() {
  local run_dir="$1"
  local lock_dir="${run_dir}/.lock"
  local lock_file="${lock_dir}/owner"
  local run_real="" lock_real="" parent_real=""

  _runs_validate_run_write_target "$run_dir"
  run_real="$(cd -P -- "$run_dir" 2>/dev/null && pwd -P)" || return 1
  if [[ -e "$lock_dir" || -L "$lock_dir" ]]; then
    [[ -d "$lock_dir" ]] && ! _runtime_path_is_link "$lock_dir" || return 1
    lock_real="$(cd -P -- "$lock_dir" 2>/dev/null && pwd -P)" || return 1
    [[ "$lock_real" == "$run_real/.lock" ]] || return 1
  fi
  if [[ -e "$lock_file" || -L "$lock_file" ]]; then
    [[ -f "$lock_file" ]] && ! _runtime_path_is_link "$lock_file" || return 1
    parent_real="$(cd -P -- "$(dirname "$lock_file")" 2>/dev/null && pwd -P)" || return 1
    [[ "$parent_real" == "$run_real/.lock" ]] || return 1
  fi
}

# Stale lock cleanup requires both the PID and its recorded start identity.
_run_lock_is_stale() {
  local lock_file="$1"
  local run_dir="" owner_pid="" owner_identity="" identity_state=""

  run_dir="$(dirname "$(dirname "$lock_file")")"
  _run_lock_validate_paths "$run_dir" || return 1
  [[ -f "$lock_file" ]] || return 0
  owner_pid="$(sed -n 's/^pid=\([0-9][0-9]*\).*/\1/p' "$lock_file" | head -n 1)"
  [[ -n "$owner_pid" ]] || return 0
  owner_identity="$(_run_lock_owner_field "$lock_file" process_identity)"
  identity_state="$(_process_identity_state "$owner_pid" "$owner_identity")"
  [[ "$identity_state" == "dead" || "$identity_state" == "mismatch" ]]
}

_run_lock_owner_pid() {
  local lock_file="$1"
  _run_lock_validate_paths "$(dirname "$(dirname "$lock_file")")" || return 1
  sed -n 's/^pid=\([0-9][0-9]*\).*/\1/p' "$lock_file" 2>/dev/null | head -n 1
}

_run_lock_is_owned_by_ancestor() {
  local lock_file="$1"
  local owner_pid=""
  local current_pid="$$"
  local parent_pid=""

  owner_pid="$(_run_lock_owner_pid "$lock_file")"
  [[ -n "$owner_pid" ]] || return 1

  while [[ -n "$current_pid" && "$current_pid" != "0" && "$current_pid" != "1" ]]; do
    [[ "$current_pid" == "$owner_pid" ]] && return 0
    parent_pid="$(ps -p "$current_pid" -o ppid= 2>/dev/null | tr -d '[:space:]' || true)"
    [[ -n "$parent_pid" && "$parent_pid" != "$current_pid" ]] || break
    current_pid="$parent_pid"
  done

  return 1
}

_run_process_group_id() {
  local pid="$1"
  ps -p "$pid" 2>/dev/null | awk 'NR == 2 {print $3}'
}

_run_lock_is_owned_by_related_process() {
  local lock_file="$1"
  local owner_pid=""

  owner_pid="$(_run_lock_owner_pid "$lock_file")"
  [[ -n "$owner_pid" ]] || return 1
  [[ "$owner_pid" == "$$" ]]
}

_run_lock_retained_reentry_matches() {
  local lock_file="$1" owner_pid="" process_identity="" lock_id="" recorded_hash="" retained_hash="" auth_file=""

  [[ -n "${LH_RUN_LOCK_TOKEN:-}" && -n "${LH_RUN_LOCK_TOKEN_HASH:-}" ]] || return 1
  retained_hash="$(_runtime_token_hash "$LH_RUN_LOCK_TOKEN")" || return 1
  [[ "$retained_hash" == "$LH_RUN_LOCK_TOKEN_HASH" ]] || return 1
  owner_pid="$(_run_lock_owner_pid "$lock_file")"
  process_identity="$(_run_lock_owner_field "$lock_file" process_identity)"
  lock_id="$(_run_lock_owner_field "$lock_file" lock_id)"
  recorded_hash="$(_run_lock_owner_field "$lock_file" token_hash)"
  [[ "$owner_pid" == "$$" && "$owner_pid" == "${LH_RUN_LOCK_OWNER_PID:-}" ]] || return 1
  [[ -n "$process_identity" && "$lock_id" == "${LH_RUN_LOCK_ID:-}" ]] || return 1
  [[ -n "$recorded_hash" && "$recorded_hash" == "$retained_hash" ]] || return 1
  _process_identity_matches "$owner_pid" "$process_identity" || return 1
  auth_file="$(_runtime_auth_record_for_generation run_lock "$owner_pid" "$lock_id")" || return 1
  jq -e --arg identity "$process_identity" --arg token_hash "$recorded_hash" --arg lock_id "$lock_id" '
    .process_identity == $identity and .token_hash == $token_hash and .lock_id == $lock_id
  ' "$auth_file" >/dev/null 2>&1
}

_clear_run_lock_dir() {
  local lock_dir="$1"
  local lock_file="${lock_dir}/owner"
  local owner_pid="" lock_id="" auth_file=""

  _run_lock_validate_paths "$(dirname "$lock_dir")" || return 1
  if [[ -f "$lock_file" ]]; then
    owner_pid="$(_run_lock_owner_pid "$lock_file")"
    lock_id="$(_run_lock_owner_field "$lock_file" lock_id)"
    if [[ -n "$owner_pid" && -n "$lock_id" ]]; then
      auth_file="$(_runtime_auth_record_for_generation run_lock "$owner_pid" "$lock_id" 2>/dev/null || true)"
      [[ -z "$auth_file" ]] || _runtime_auth_record_remove "$auth_file" run_lock "$owner_pid" "$lock_id" 2>/dev/null || true
    fi
  fi
  _run_lock_validate_paths "$(dirname "$lock_dir")" || return 1
  rm -f "$lock_file"
  _run_lock_validate_paths "$(dirname "$lock_dir")" || return 1
  rmdir "$lock_dir" 2>/dev/null || true
}

_release_run_lock() {
  local lock_dir="${LH_RUN_LOCK_DIR:-}"
  local lock_file="${LH_RUN_LOCK_FILE:-}"
  local lock_id="${LH_RUN_LOCK_ID:-}"
  local owner_pid="${LH_RUN_LOCK_OWNER_PID:-}"
  local auth_file="${LH_RUN_LOCK_AUTH_FILE:-}"

  [[ -n "$lock_dir" || -n "$lock_file" ]] || return 0
  [[ -n "$lock_dir" && "$lock_file" == "$lock_dir/owner" ]] || return 1
  _run_lock_validate_paths "$(dirname "$lock_dir")" || return 1

  if [[ -n "$lock_file" && -f "$lock_file" ]]; then
    _run_lock_retained_reentry_matches "$lock_file" || return 1
    _run_lock_validate_paths "$(dirname "$lock_dir")" || return 1
    rm -f "$lock_file"
  fi
  [[ -z "$auth_file" ]] || _runtime_auth_record_remove "$auth_file" run_lock "$owner_pid" "$lock_id" 2>/dev/null || true
  if [[ -n "$lock_dir" ]]; then
    rmdir "$lock_dir" 2>/dev/null || true
  fi

  LH_RUN_LOCK_DIR=""
  LH_RUN_LOCK_FILE=""
  LH_RUN_LOCK_OWNER_PID=""
  LH_RUN_LOCKED_RUN_ID=""
  LH_RUN_LOCK_ID=""
  LH_RUN_LOCK_TOKEN=""
  LH_RUN_LOCK_TOKEN_HASH=""
  LH_RUN_LOCK_AUTH_FILE=""
}

# Acquire a lock for the current run directory. Re-entrant calls from the same
# process are allowed, but switching runs releases the old lock first.
_acquire_run_lock() {
  local run_id="${1:-${RUN_ID:-}}"
  local run_dir="${2:-${RUN_DIR:-}}"
  local lock_file
  local lock_dir
  local holder_info=""
  local acquired_lock=0
  local lock_id="" lock_token="" token_hash="" process_identity="" auth_file=""
  local holder_pid="" holder_started="" holder_cwd=""

  [[ -n "$run_id" ]] || _error "Cannot lock run: missing run id"
  [[ -n "$run_dir" ]] || _error "Cannot lock run ${run_id}: missing run directory"

  _runs_validate_or_create_root

  lock_file="$(_run_lock_file "$run_id" "$run_dir")"
  lock_dir="$(_run_lock_dir "$run_id" "$run_dir")"
  _runs_validate_run_write_target "$run_dir"
  _run_lock_validate_paths "$run_dir" || _error "Run ${run_id} lock path is unsafe."

  if [[ -f "$lock_file" ]] && _run_lock_is_owned_by_related_process "$lock_file" &&
      _run_lock_retained_reentry_matches "$lock_file"; then
    LH_RUN_LOCK_DIR="$lock_dir"
    LH_RUN_LOCK_FILE="$lock_file"
    LH_RUN_LOCK_OWNER_PID="$(_run_lock_owner_pid "$lock_file")"
    LH_RUN_LOCKED_RUN_ID="$run_id"
    LH_RUN_LOCK_ID="$(_run_lock_owner_field "$lock_file" lock_id)"
    return 0
  fi

  if [[ "${LH_RUN_LOCKED_RUN_ID:-}" == "$run_id" && -f "$lock_file" ]] &&
      _run_lock_retained_reentry_matches "$lock_file"; then
    return 0
  fi

  if [[ -n "${LH_RUN_LOCKED_RUN_ID:-}" && "${LH_RUN_LOCKED_RUN_ID}" != "$run_id" ]]; then
    _release_run_lock
  fi

  if [[ -d "$lock_dir" ]] && _run_lock_is_stale "$lock_file"; then
    _clear_run_lock_dir "$lock_dir"
  fi

  if mkdir "$lock_dir" 2>/dev/null; then
    _run_lock_validate_paths "$run_dir" || _error "Run ${run_id} lock path is unsafe."
    acquired_lock=1
  elif _run_lock_is_stale "$lock_file"; then
    _clear_run_lock_dir "$lock_dir"
    if mkdir "$lock_dir" 2>/dev/null; then
      _run_lock_validate_paths "$run_dir" || _error "Run ${run_id} lock path is unsafe."
      acquired_lock=1
    fi
  fi

  if [[ "$acquired_lock" -ne 1 ]]; then
    holder_pid="$(_project_lock_terminal_text "$(_run_lock_owner_pid "$lock_file")")"
    holder_started="$(_project_lock_terminal_text "$(_run_lock_owner_field "$lock_file" started)")"
    holder_cwd="$(_project_lock_terminal_text "$(_run_lock_owner_field "$lock_file" cwd)")"
    holder_info="pid ${holder_pid:-unknown}"
    [[ -n "$holder_started" ]] && holder_info+=", started ${holder_started}"
    [[ -n "$holder_cwd" ]] && holder_info+=", cwd ${holder_cwd}"
    _error "Run ${run_id} is already active in another lumber-hack process (${holder_info})."
  fi

  lock_id="$(_runtime_random_token)" || _error "Could not create a secure run-lock identity."
  lock_token="$(_runtime_random_token)" || _error "Could not create a secure run-lock token."
  token_hash="$(_runtime_token_hash "$lock_token")" || _error "Could not hash the run-lock token."
  process_identity="$(_process_identity_snapshot "$$")" || _error "Could not identify the run-lock owner process safely."
  auth_file="$(_runtime_auth_record_create run_lock "$$" "$process_identity" "$lock_id" "$token_hash" "$lock_id" "run-lock" "" "$run_id")" ||
    _error "Could not create authoritative cancellation state for run ${run_id}."
  _run_lock_validate_paths "$run_dir" || _error "Run ${run_id} lock path is unsafe."
  printf 'pid=%s started=%s cwd=%s lock_id=%s token_hash=%s process_identity=%s credential_id=%s\n' \
    "$$" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$PWD" "$lock_id" "$token_hash" "$process_identity" "$lock_id" > "$lock_file"
  _run_lock_validate_paths "$run_dir" || _error "Run ${run_id} lock path is unsafe."
  LH_RUN_LOCK_DIR="$lock_dir"
  LH_RUN_LOCK_FILE="$lock_file"
  LH_RUN_LOCK_OWNER_PID="$$"
  LH_RUN_LOCKED_RUN_ID="$run_id"
  LH_RUN_LOCK_ID="$lock_id"
  LH_RUN_LOCK_TOKEN="$lock_token"
  LH_RUN_LOCK_TOKEN_HASH="$token_hash"
  LH_RUN_LOCK_AUTH_FILE="$auth_file"
}

# ── Run Setup ─────────────────────────────────────────────────────────────────
# Create run directory structure and metadata
# Sets RUN_ID and RUN_DIR environment variables
_run_invocation_validate_json() {
  jq -e '
    type == "object"
    and .schema_version == "1"
    and (.concept | type == "string")
    and (.scan_sources | type == "array" and all(.[]; type == "string" and test("[^[:space:]]")))
    and (.spec_sources | type == "array" and all(.[]; type == "string" and test("[^[:space:]]")))
    and (.assume | type == "boolean")
  ' >/dev/null 2>&1
}

_run_invocation_validate_resumable_json() {
  jq -e '
    type == "object"
    and .schema_version == "1"
    and (.concept | type == "string" and test("[^[:space:]]"))
    and (.scan_sources | type == "array" and all(.[]; type == "string" and test("[^[:space:]]")))
    and (.spec_sources | type == "array" and all(.[]; type == "string" and test("[^[:space:]]")))
    and (.assume | type == "boolean")
  ' >/dev/null 2>&1
}

_run_invocation_json() {
  local run_dir="$1"
  local invocation_file="$run_dir/invocation.json"
  local meta_file="$run_dir/meta.json" expected_digest="" actual_digest=""

  [[ -f "$invocation_file" && ! -L "$invocation_file" ]] || return 1
  [[ -f "$meta_file" && ! -L "$meta_file" ]] || return 1
  jq -e '.' "$invocation_file" 2>/dev/null | _run_invocation_validate_resumable_json || return 1
  expected_digest="$(jq -r '.invocation_digest // empty' "$meta_file" 2>/dev/null)"
  [[ "$expected_digest" =~ ^[0-9a-f]{40}$ ]] || return 1
  actual_digest="$(git hash-object -- "$invocation_file" 2>/dev/null)" || return 1
  [[ "$actual_digest" == "$expected_digest" ]] || return 1
  jq -c '.' "$invocation_file"
}

_run_record_invocation_json() {
  local run_dir="$1" invocation_json="$2" meta_file="$1/meta.json" invocation_file="$1/invocation.json"
  local tmp="" invocation_tmp="" invocation_digest="" existing_json=""

  printf '%s\n' "$invocation_json" | _run_invocation_validate_json || _error "Run invocation metadata is invalid."
  [[ -f "$meta_file" && ! -L "$meta_file" ]] || _error "Run metadata is unavailable while recording invocation settings."
  [[ ! -L "$invocation_file" ]] || _error "Run invocation path is unsafe."
  if [[ -f "$invocation_file" ]]; then
    existing_json="$(jq -c '.' "$invocation_file" 2>/dev/null)" || _error "Existing run invocation metadata is invalid."
    if [[ "$existing_json" != "$(printf '%s\n' "$invocation_json" | jq -c '.')" ]]; then
      jq -en --argjson old "$existing_json" --argjson new "$invocation_json" '
        ($old | del(.spec_sources)) == ($new | del(.spec_sources))
        and ($old.spec_sources | length) == 0
        and ($new.spec_sources | length) > 0
      ' >/dev/null || _error "Run invocation settings are immutable after capture."
    else
      _run_invocation_json "$run_dir" >/dev/null \
        || _error "Existing run invocation metadata does not match its recorded digest."
      return 0
    fi
  fi
  invocation_tmp="$(mktemp "$run_dir/.invocation.XXXXXX")"
  printf '%s\n' "$invocation_json" | jq '.' > "$invocation_tmp" \
    || { rm -f "$invocation_tmp"; _error "Run invocation metadata could not be written."; }
  invocation_digest="$(git hash-object -- "$invocation_tmp")" \
    || { rm -f "$invocation_tmp"; _error "Run invocation metadata could not be hashed."; }
  mv "$invocation_tmp" "$invocation_file"
  tmp="$(mktemp "$run_dir/.meta.XXXXXX")"
  jq --argjson invocation "$invocation_json" --arg digest "$invocation_digest" \
    '.concept = $invocation.concept | .invocation_digest = $digest' "$meta_file" > "$tmp" \
    || { rm -f "$tmp"; _error "Run invocation metadata could not be recorded."; }
  mv "$tmp" "$meta_file"
}

_setup_run() {
  local invocation_json="${LUMBERHACK_INVOCATION_JSON:-}"
  RUN_ID="$(_generate_run_id)"
  RUN_DIR="${LH_DIR}/runs/${RUN_ID}"

  [[ ! -e "$RUN_DIR" && ! -L "$RUN_DIR" ]] || _error "Run ${RUN_ID} already exists and cannot be allocated"
  mkdir "${RUN_DIR}" || _error "Run ${RUN_ID} could not be allocated safely"
  _runs_validate_run_write_target "$RUN_DIR"
  
  if [[ -z "$invocation_json" ]]; then
    invocation_json='{"schema_version":"1","concept":"","scan_sources":[],"spec_sources":[],"assume":false}'
  fi
  printf '%s\n' "$invocation_json" | _run_invocation_validate_json || _error "Run invocation metadata is invalid."
  jq -n \
    --arg run_id "$RUN_ID" \
    --arg timestamp "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    --arg git_hash "$(git rev-parse HEAD 2>/dev/null || printf 'null')" \
    --argjson invocation "$invocation_json" \
    '{run_id:$run_id,timestamp:$timestamp,concept:$invocation.concept,git_hash:$git_hash}' \
    > "${RUN_DIR}/meta.json"
  _run_record_invocation_json "$RUN_DIR" "$invocation_json"
  
  # Export for use by caller
  export RUN_ID
  export RUN_DIR
  _acquire_run_lock "$RUN_ID" "$RUN_DIR"
  
}

_run_lock_owner_field() {
  local lock_file="$1" field="$2"
  _run_lock_validate_paths "$(dirname "$(dirname "$lock_file")")" || return 1
  sed -n "s/^.*${field}=\\([^ ]*\\).*$/\\1/p" "$lock_file" 2>/dev/null | head -n 1
}

# ── Greenfield Run Setup ──────────────────────────────────────────────────────
# Interactive greenfield runs still need scan-equivalent artifacts so downstream
# assessment and planning stages can consume one stable run directory.
_setup_greenfield_run() {
  local concept="${1:-}"
  local findings=""
  local tmp=""

  findings='### Repo Classification

- **Classification**: greenfield
- **Evidence**: Interactive run was started without an existing project/source path to scan.
- **Planning Implication**: Treat this as a new project with no current implementation to preserve.

### Repository Snapshot

- **Files scanned**: none; the user left the current project/source path blank.

### Missing Foundations

- **Foundation gap**: No existing codebase was provided for scan.'

  _write_project_context "$findings" "${RUN_DIR}/project_context.md"
  _write_scan_metadata "$findings" "${RUN_DIR}/scan_metadata.json"
  _write_project_context_bundle "$RUN_DIR"

  tmp="$(mktemp)"
  jq \
    --arg concept "$concept" \
    --arg run_id "$RUN_ID" \
    '.run_id = $run_id
      | .status = "scan_complete"
      | .concept = $concept
      | .scan = {
          status: "greenfield",
          skipped_existing_project_scan: true,
          reason: "Interactive run was started without an existing project/source path."
        }' \
    "${RUN_DIR}/meta.json" > "$tmp" && mv "$tmp" "${RUN_DIR}/meta.json"

  _write_execution_memory "$RUN_DIR"
  _release_run_lock
}

# ── Use Latest Run ────────────────────────────────────────────────────────────
# Find and use the latest run directory
# Sets RUN_ID and RUN_DIR to the latest run
_use_latest_run() {
  local latest_id

  latest_id="$(_latest_existing_run_id)"
  
  if [[ -z "$latest_id" ]]; then
    _error "No runs found. Run 'lumberhack run' first."
    exit 1
  fi
  
  RUN_ID="$latest_id"
  RUN_DIR="${LH_DIR}/runs/${RUN_ID}"
  
}

_select_run() {
  local selector="${1:-latest}"
  local run_path

  case "$selector" in
    ""|latest)
      _use_latest_run
      ;;
    [0-9][0-9][0-9])
      run_path=$(_get_run_dir "$selector") || _error "Run ${selector} not found. Use 'lumberhack run' or choose an existing run."
      RUN_ID="$selector"
      RUN_DIR="$run_path"
      ;;
    *)
      _error "Invalid run selector '${selector}'. Use 'latest' or a 3-digit run ID."
      ;;
  esac

  export RUN_ID
  export RUN_DIR
}

_use_run() {
  _select_run "${1:-latest}"
  _acquire_run_lock "$RUN_ID" "$RUN_DIR"
}

# ── Get Run Directory ─────────────────────────────────────────────────────────
# Resolve path to a specific run
# Usage: _get_run_dir <run_id>
# Returns: absolute path to run directory
_get_run_dir() {
  local id="${1}"
  
  # Specific run ID required
  local run_path="${LH_DIR}/runs/${id}"
  if [[ -d "$run_path" ]]; then
    echo "$run_path"
  else
    return 1
  fi
}

_get_run_file() {
  local filename="$1"
  local run_id="${2:-}"

  if [[ -n "$run_id" ]]; then
    printf '%s\n' "${RUNS_DIR}/${run_id}/${filename}"
  elif [[ -n "${RUN_DIR:-}" ]]; then
    printf '%s\n' "${RUN_DIR}/${filename}"
  else
    return 1
  fi
}

_get_draft_tickets_file() {
  local run_id="${1:-}"
  local unapproved_path

  unapproved_path=$(_get_run_file "unapproved_tickets.json" "$run_id")
  printf '%s\n' "$unapproved_path"
}

_require_run_file() {
  local filename="$1"
  local producer_cmd="$2"
  local path

  path=$(_get_run_file "$filename")
  if [[ ! -f "$path" ]]; then
    _error "Missing ${filename} in run ${RUN_ID}. Run: ${producer_cmd}"
  fi

  printf '%s\n' "$path"
}
