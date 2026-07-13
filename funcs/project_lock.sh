#!/usr/bin/env bash
# project_lock.sh — project-scoped command lock helpers for lumber-hack
#
# Project lifecycle commands, including retry, share one foreground lock so two
# state-changing commands cannot mutate the same .lumber-hack state at the same
# time. `cancel` intentionally bypasses this lock so it can stop the owner.

if [[ -n "${_PROJECT_LOCK_SH_LOADED:-}" ]]; then
  return 0
fi
_PROJECT_LOCK_SH_LOADED=1

LH_PROJECT_LOCK_DIR=""
LH_PROJECT_LOCK_FILE=""
LH_PROJECT_LOCK_OWNER_PID=""
LH_PROJECT_LOCK_COMMAND=""

_project_lock_dir() {
  printf '%s\n' "${LH_DIR:?}/.lock/command"
}

_project_lock_file() {
  printf '%s\n' "$(_project_lock_dir)/owner"
}

_project_lock_owner_pid() {
  local lock_file="$1"
  sed -n 's/^pid=\([0-9][0-9]*\).*/\1/p' "$lock_file" 2>/dev/null | head -n 1
}

_project_lock_owner_field() {
  local lock_file="$1"
  local field="$2"
  sed -n "s/^.*${field}=\\([^ ]*\\).*$/\\1/p" "$lock_file" 2>/dev/null | head -n 1
}

_project_lock_is_stale() {
  local lock_file="$1"
  local owner_pid=""

  # mkdir is the atomic reservation. A contender may observe it just before the
  # owner file is written, so an ownerless directory must never be stolen.
  [[ -f "$lock_file" ]] || return 1
  owner_pid="$(_project_lock_owner_pid "$lock_file")"
  [[ -n "$owner_pid" ]] || return 1
  if kill -0 "$owner_pid" >/dev/null 2>&1; then
    return 1
  fi
  return 0
}

_project_lock_process_group_id() {
  local pid="$1"
  ps -p "$pid" 2>/dev/null | awk 'NR == 2 {print $3}'
}

_project_lock_is_owned_by_ancestor() {
  local lock_file="$1"
  local owner_pid=""
  local current_pid="$$"
  local parent_pid=""

  owner_pid="$(_project_lock_owner_pid "$lock_file")"
  [[ -n "$owner_pid" ]] || return 1

  while [[ -n "$current_pid" && "$current_pid" != "0" && "$current_pid" != "1" ]]; do
    [[ "$current_pid" == "$owner_pid" ]] && return 0
    parent_pid="$(ps -p "$current_pid" -o ppid= 2>/dev/null | tr -d '[:space:]' || true)"
    [[ -n "$parent_pid" && "$parent_pid" != "$current_pid" ]] || break
    current_pid="$parent_pid"
  done

  return 1
}

# Nested run/resume invocations are allowed when they belong to the same process
# family; independent commands get a clear holder message instead.
_project_lock_is_owned_by_related_process() {
  local lock_file="$1"
  local owner_pid=""
  local owner_command=""
  local owner_pgid=""
  local current_pgid=""

  owner_command="$(_project_lock_owner_field "$lock_file" command)"
  [[ "$owner_command" == "run" || "$owner_command" == "resume" || "$owner_command" == "retry" ]] || return 1

  _project_lock_is_owned_by_ancestor "$lock_file" && return 0

  owner_pid="$(_project_lock_owner_pid "$lock_file")"
  [[ -n "$owner_pid" ]] || return 1
  owner_pgid="$(_project_lock_process_group_id "$owner_pid")"
  current_pgid="$(_project_lock_process_group_id "$$")"
  [[ -n "$owner_pgid" && -n "$current_pgid" && "$owner_pgid" == "$current_pgid" ]]
}

_clear_project_lock_dir() {
  local lock_dir="$1"
  rm -f "${lock_dir}/owner"
  rmdir "$lock_dir" 2>/dev/null || true
  rmdir "$(dirname "$lock_dir")" 2>/dev/null || true
}

_release_project_command_lock() {
  local lock_dir="${LH_PROJECT_LOCK_DIR:-}"
  local lock_file="${LH_PROJECT_LOCK_FILE:-}"
  local owner_pid="${LH_PROJECT_LOCK_OWNER_PID:-}"

  [[ -n "$lock_dir" || -n "$lock_file" ]] || return 0
  [[ -n "$owner_pid" && "$owner_pid" != "$$" ]] && return 0

  if [[ -n "$lock_file" && -f "$lock_file" ]]; then
    rm -f "$lock_file"
  fi
  if [[ -n "$lock_dir" ]]; then
    rmdir "$lock_dir" 2>/dev/null || true
    rmdir "$(dirname "$lock_dir")" 2>/dev/null || true
  fi

  LH_PROJECT_LOCK_DIR=""
  LH_PROJECT_LOCK_FILE=""
  LH_PROJECT_LOCK_OWNER_PID=""
  LH_PROJECT_LOCK_COMMAND=""
}

_project_lock_holder_message() {
  local lock_file="$1"
  local owner_pid=""
  local owner_command=""
  local owner_started=""
  local owner_cwd=""

  owner_pid="$(_project_lock_owner_pid "$lock_file")"
  owner_command="$(_project_lock_owner_field "$lock_file" command)"
  owner_started="$(_project_lock_owner_field "$lock_file" started)"
  owner_cwd="$(_project_lock_owner_field "$lock_file" cwd)"

  printf 'Another lumber-hack command is already active for this project'
  [[ -n "$owner_pid" ]] && printf ' (pid %s' "$owner_pid" || printf ' (pid unknown'
  [[ -n "$owner_command" ]] && printf ', command %s' "$owner_command"
  [[ -n "$owner_started" ]] && printf ', started %s' "$owner_started"
  [[ -n "$owner_cwd" ]] && printf ', cwd %s' "$owner_cwd"
  printf '). Wait for it to finish before starting another lumber-hack command.'
}

_project_lock_record_owner() {
  local lock_dir="$1"
  local lock_file="$2"
  local command_name="$3"

  printf 'pid=%s command=%s started=%s cwd=%s\n' "$$" "$command_name" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$PWD" > "$lock_file"
  LH_PROJECT_LOCK_DIR="$lock_dir"
  LH_PROJECT_LOCK_FILE="$lock_file"
  LH_PROJECT_LOCK_OWNER_PID="$$"
  LH_PROJECT_LOCK_COMMAND="$command_name"
  trap _release_project_command_lock EXIT
}

_acquire_project_command_lock() {
  local command_name="${1:-unknown}"
  local allow_related_process="${2:-true}"
  local lock_dir=""
  local lock_file=""
  local acquired_lock=0

  [[ -n "${LH_DIR:-}" ]] || _error "Cannot lock project command: missing .lumber-hack directory"

  lock_dir="$(_project_lock_dir)"
  lock_file="$(_project_lock_file)"
  mkdir -p "$(dirname "$lock_dir")"

  if [[ "$allow_related_process" == "true" && -f "$lock_file" ]] && _project_lock_is_owned_by_related_process "$lock_file"; then
    if [[ "$(_project_lock_owner_pid "$lock_file")" == "$$" ]]; then
      _project_lock_record_owner "$lock_dir" "$lock_file" "$command_name"
      return 0
    fi
    LH_PROJECT_LOCK_DIR="$lock_dir"
    LH_PROJECT_LOCK_FILE="$lock_file"
    LH_PROJECT_LOCK_OWNER_PID="$(_project_lock_owner_pid "$lock_file")"
    LH_PROJECT_LOCK_COMMAND="$command_name"
    return 0
  fi

  if [[ -n "${LH_PROJECT_LOCK_OWNER_PID:-}" && "${LH_PROJECT_LOCK_OWNER_PID}" == "$$" ]]; then
    return 0
  fi

  if [[ -d "$lock_dir" ]] && _project_lock_is_stale "$lock_file"; then
    _clear_project_lock_dir "$lock_dir"
    mkdir -p "$(dirname "$lock_dir")"
  fi

  if mkdir "$lock_dir" 2>/dev/null; then
    acquired_lock=1
  elif _project_lock_is_stale "$lock_file"; then
    _clear_project_lock_dir "$lock_dir"
    mkdir -p "$(dirname "$lock_dir")"
    if mkdir "$lock_dir" 2>/dev/null; then
      acquired_lock=1
    fi
  fi

  if [[ "$acquired_lock" -ne 1 ]]; then
    _error "$(_project_lock_holder_message "$lock_file")"
  fi

  _project_lock_record_owner "$lock_dir" "$lock_file" "$command_name"
}
