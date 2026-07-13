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

# ── Run ID generation ─────────────────────────────────────────────────────────
# Existing and aborted run IDs both reserve their number so retries never reuse
# a run ID that already appeared in user-visible history.
_existing_run_ids() {
  local path=""
  local run_name=""

  [[ -d "${LH_DIR}/runs" ]] || return 0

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

# Stale lock cleanup is pid-based only. We never infer ownership from command
# names because that can stop unrelated user processes.
_run_lock_is_stale() {
  local lock_file="$1"
  local owner_pid=""

  [[ -f "$lock_file" ]] || return 0
  owner_pid="$(sed -n 's/^pid=\([0-9][0-9]*\).*/\1/p' "$lock_file" | head -n 1)"
  [[ -n "$owner_pid" ]] || return 0
  if kill -0 "$owner_pid" >/dev/null 2>&1; then
    return 1
  fi
  return 0
}

_run_lock_owner_pid() {
  local lock_file="$1"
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

_clear_run_lock_dir() {
  local lock_dir="$1"
  local lock_file="${lock_dir}/owner"

  rm -f "$lock_file"
  rmdir "$lock_dir" 2>/dev/null || true
}

_release_run_lock() {
  local lock_dir="${LH_RUN_LOCK_DIR:-}"
  local lock_file="${LH_RUN_LOCK_FILE:-}"

  [[ -n "$lock_dir" || -n "$lock_file" ]] || return 0

  if [[ -n "$lock_file" && -f "$lock_file" ]]; then
    rm -f "$lock_file"
  fi
  if [[ -n "$lock_dir" ]]; then
    rmdir "$lock_dir" 2>/dev/null || true
  fi

  LH_RUN_LOCK_DIR=""
  LH_RUN_LOCK_FILE=""
  LH_RUN_LOCK_OWNER_PID=""
  LH_RUN_LOCKED_RUN_ID=""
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

  [[ -n "$run_id" ]] || _error "Cannot lock run: missing run id"
  [[ -n "$run_dir" ]] || _error "Cannot lock run ${run_id}: missing run directory"

  lock_file="$(_run_lock_file "$run_id" "$run_dir")"
  lock_dir="$(_run_lock_dir "$run_id" "$run_dir")"
  mkdir -p "$run_dir"

  if [[ -f "$lock_file" ]] && _run_lock_is_owned_by_related_process "$lock_file"; then
    LH_RUN_LOCK_DIR="$lock_dir"
    LH_RUN_LOCK_FILE="$lock_file"
    LH_RUN_LOCK_OWNER_PID="$(_run_lock_owner_pid "$lock_file")"
    LH_RUN_LOCKED_RUN_ID="$run_id"
    return 0
  fi

  if [[ "${LH_RUN_LOCKED_RUN_ID:-}" == "$run_id" ]]; then
    return 0
  fi

  if [[ -n "${LH_RUN_LOCKED_RUN_ID:-}" && "${LH_RUN_LOCKED_RUN_ID}" != "$run_id" ]]; then
    _release_run_lock
  fi

  if [[ -d "$lock_dir" ]] && _run_lock_is_stale "$lock_file"; then
    _clear_run_lock_dir "$lock_dir"
  fi

  if mkdir "$lock_dir" 2>/dev/null; then
    acquired_lock=1
  elif _run_lock_is_stale "$lock_file"; then
    _clear_run_lock_dir "$lock_dir"
    if mkdir "$lock_dir" 2>/dev/null; then
      acquired_lock=1
    fi
  fi

  if [[ "$acquired_lock" -ne 1 ]]; then
    holder_info=$(cat "$lock_file" 2>/dev/null || true)
    if [[ -n "$holder_info" ]]; then
      _error "Run ${run_id} is already active in another lumber-hack process. ${holder_info}"
    fi
    _error "Run ${run_id} is already active in another lumber-hack process."
  fi

  printf 'pid=%s started=%s cwd=%s\n' "$$" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$PWD" > "$lock_file"
  LH_RUN_LOCK_DIR="$lock_dir"
  LH_RUN_LOCK_FILE="$lock_file"
  LH_RUN_LOCK_OWNER_PID="$$"
  LH_RUN_LOCKED_RUN_ID="$run_id"
}

# ── Run Setup ─────────────────────────────────────────────────────────────────
# Create run directory structure and metadata
# Sets RUN_ID and RUN_DIR environment variables
_setup_run() {
  RUN_ID="$(_generate_run_id)"
  RUN_DIR="${LH_DIR}/runs/${RUN_ID}"
  
  # Create run directory
  mkdir -p "${RUN_DIR}"
  
  # Create initial meta.json with metadata
  cat > "${RUN_DIR}/meta.json" <<EOF
{
  "run_id": "${RUN_ID}",
  "timestamp": "$(date -u +%Y-%m-%dT%H:%M:%SZ)",
  "concept": null,
  "git_hash": "$(git rev-parse HEAD 2>/dev/null || echo 'null')"
}
EOF
  
  # Export for use by caller
  export RUN_ID
  export RUN_DIR
  _acquire_run_lock "$RUN_ID" "$RUN_DIR"
  
}

# ── Greenfield Run Setup ──────────────────────────────────────────────────────
# Interactive greenfield runs still need scan-equivalent artifacts so downstream
# assessment and planning stages can consume one stable run directory.
_setup_greenfield_run() {
  local concept="${1:-}"
  local findings=""
  local tmp=""

  _setup_run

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
