#!/usr/bin/env bash
# project_lock.sh — project-scoped command lock helpers for lumberhack
#
# Project workflow commands share one foreground lock so two stage-changing
# commands cannot mutate the same .lumberhack state at the same time. `cancel`
# intentionally bypasses this lock so it can stop the current owner.

if [[ -n "${_PROJECT_LOCK_SH_LOADED:-}" ]]; then
  return 0
fi
_PROJECT_LOCK_SH_LOADED=1

LH_PROJECT_LOCK_DIR="${LH_PROJECT_LOCK_DIR:-}"
LH_PROJECT_LOCK_FILE="${LH_PROJECT_LOCK_FILE:-}"
LH_PROJECT_LOCK_OWNER_PID="${LH_PROJECT_LOCK_OWNER_PID:-}"
LH_PROJECT_LOCK_COMMAND="${LH_PROJECT_LOCK_COMMAND:-}"
LH_PROJECT_LOCK_REENTRY_TOKEN="${LH_PROJECT_LOCK_REENTRY_TOKEN:-}"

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

  [[ -f "$lock_file" ]] || return 0
  owner_pid="$(_project_lock_owner_pid "$lock_file")"
  [[ -n "$owner_pid" ]] || return 0
  if kill -0 "$owner_pid" >/dev/null 2>&1; then
    return 1
  fi
  return 0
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

# Nested stage invocations are allowed when they inherit the run-owned reentry
# token or are direct descendants of the run owner; independent commands get a
# clear holder message instead.
_project_lock_is_owned_by_related_process() {
  local lock_file="$1"
  local owner_command=""
  local owner_token=""

  owner_command="$(_project_lock_owner_field "$lock_file" command)"
  [[ "$owner_command" == "run" ]] || return 1

  owner_token="$(_project_lock_owner_field "$lock_file" token)"
  if [[ -n "${LH_PROJECT_LOCK_REENTRY_TOKEN:-}" && -n "$owner_token" && "$LH_PROJECT_LOCK_REENTRY_TOKEN" == "$owner_token" ]]; then
    return 0
  fi

  _project_lock_is_owned_by_ancestor "$lock_file" && return 0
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

  printf 'Another lumberhack command is already active for this project'
  [[ -n "$owner_pid" ]] && printf ' (pid %s' "$owner_pid" || printf ' (pid unknown'
  [[ -n "$owner_command" ]] && printf ', command %s' "$owner_command"
  [[ -n "$owner_started" ]] && printf ', started %s' "$owner_started"
  [[ -n "$owner_cwd" ]] && printf ', cwd %s' "$owner_cwd"
  printf '). Wait for it to finish before starting another lumberhack command.'
}

_acquire_project_command_lock() {
  local command_name="${1:-unknown}"
  local lock_dir=""
  local lock_file=""
  local acquired_lock=0

  [[ -n "${LH_DIR:-}" ]] || _error "Cannot lock project command: missing .lumberhack directory"

  lock_dir="$(_project_lock_dir)"
  lock_file="$(_project_lock_file)"
  mkdir -p "$(dirname "$lock_dir")"

  if [[ -f "$lock_file" ]] && _project_lock_is_owned_by_related_process "$lock_file"; then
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

  if [[ "$command_name" == "run" && -z "${LH_PROJECT_LOCK_REENTRY_TOKEN:-}" ]]; then
    LH_PROJECT_LOCK_REENTRY_TOKEN="lh-lock-${$}-${RANDOM:-0}-$(date +%s)"
    export LH_PROJECT_LOCK_REENTRY_TOKEN
  fi

  printf 'pid=%s command=%s started=%s cwd=%s token=%s\n' "$$" "$command_name" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$PWD" "${LH_PROJECT_LOCK_REENTRY_TOKEN:-}" > "$lock_file"
  LH_PROJECT_LOCK_DIR="$lock_dir"
  LH_PROJECT_LOCK_FILE="$lock_file"
  LH_PROJECT_LOCK_OWNER_PID="$$"
  LH_PROJECT_LOCK_COMMAND="$command_name"
  trap _release_project_command_lock EXIT
}
