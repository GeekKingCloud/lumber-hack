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
LH_PROJECT_LOCK_CONTENTION_FILE=""
LH_PROJECT_LOCK_ERROR=""
LH_PROJECT_LOCK_ADOPTED_PID=""
LH_PROJECT_LOCK_TOKEN_HASH=""
LH_PROJECT_LOCK_AUTH_FILE=""

_project_lock_dir() {
  printf '%s\n' "${LH_DIR:?}/.lock/command"
}

_project_lock_file() {
  printf '%s\n' "$(_project_lock_dir)/owner"
}

_project_lock_validate_ancestors() {
  local state_dir="${LH_DIR:-}" lock_root lock_dir lock_file
  local state_real="" project_real="" path_real=""

  LH_PROJECT_LOCK_ERROR=""
  if [[ -z "$state_dir" || ! -d "$state_dir" || -L "$state_dir" ]]; then
    LH_PROJECT_LOCK_ERROR="Project command lock state path is missing or linked: ${state_dir:-<unset>}"
    return 1
  fi
  state_real="$(cd -P -- "$state_dir" 2>/dev/null && pwd -P)" || {
    LH_PROJECT_LOCK_ERROR="Project command lock state path cannot be resolved: $state_dir"
    return 1
  }
  if [[ -n "${PROJECT_ROOT:-}" ]]; then
    if [[ ! -d "$PROJECT_ROOT" || -L "$PROJECT_ROOT" ]]; then
      LH_PROJECT_LOCK_ERROR="Project command lock root is missing or linked: $PROJECT_ROOT"
      return 1
    fi
    project_real="$(cd -P -- "$PROJECT_ROOT" 2>/dev/null && pwd -P)" || return 1
    if [[ "$state_real" != "$project_real/.lumber-hack" ]]; then
      LH_PROJECT_LOCK_ERROR="Project command lock state resolves outside the project root: $state_real"
      return 1
    fi
  fi

  lock_root="$state_dir/.lock"
  lock_dir="$lock_root/command"
  lock_file="$lock_dir/owner"
  if [[ -e "$lock_root" || -L "$lock_root" ]]; then
    if [[ ! -d "$lock_root" || -L "$lock_root" ]]; then
      LH_PROJECT_LOCK_ERROR="Project command lock ancestor is not a link-free directory: $lock_root"
      return 1
    fi
    path_real="$(cd -P -- "$lock_root" 2>/dev/null && pwd -P)" || return 1
    if [[ "$path_real" != "$state_real/.lock" ]]; then
      LH_PROJECT_LOCK_ERROR="Project command lock ancestor resolves outside project state: $lock_root"
      return 1
    fi
  fi
  if [[ -e "$lock_dir" || -L "$lock_dir" ]]; then
    if [[ ! -d "$lock_dir" || -L "$lock_dir" ]]; then
      LH_PROJECT_LOCK_ERROR="Project command lock ancestor is not a link-free directory: $lock_dir"
      return 1
    fi
    path_real="$(cd -P -- "$lock_dir" 2>/dev/null && pwd -P)" || return 1
    if [[ "$path_real" != "$state_real/.lock/command" ]]; then
      LH_PROJECT_LOCK_ERROR="Project command lock directory resolves outside project state: $lock_dir"
      return 1
    fi
  fi
  if [[ -e "$lock_file" || -L "$lock_file" ]]; then
    if [[ ! -f "$lock_file" || -L "$lock_file" ]]; then
      LH_PROJECT_LOCK_ERROR="Project command lock owner is not a link-free file: $lock_file"
      return 1
    fi
    [[ -d "$lock_dir" && ! -L "$lock_dir" ]] || return 1
    path_real="$(cd -P -- "$lock_dir" 2>/dev/null && pwd -P)" || return 1
    if [[ "$path_real/owner" != "$state_real/.lock/command/owner" ]]; then
      LH_PROJECT_LOCK_ERROR="Project command lock owner resolves outside project state: $lock_file"
      return 1
    fi
  fi
}

_project_lock_prepare_parent() {
  local lock_root="${LH_DIR:?}/.lock"

  _project_lock_validate_ancestors || return 1
  if [[ ! -d "$lock_root" ]]; then
    mkdir "$lock_root" 2>/dev/null || return 1
  fi
  _project_lock_validate_ancestors
}

_project_lock_owner_pid() {
  local lock_file="$1"
  _project_lock_validate_ancestors || return 1
  [[ "$lock_file" == "$(_project_lock_file)" ]] || return 1
  sed -n 's/^pid=\([0-9][0-9]*\).*/\1/p' "$lock_file" 2>/dev/null | head -n 1
}

_project_lock_owner_field() {
  local lock_file="$1"
  local field="$2"
  _project_lock_validate_ancestors || return 1
  [[ "$lock_file" == "$(_project_lock_file)" ]] || return 1
  sed -n "s/^.*${field}=\\([^ ]*\\).*$/\\1/p" "$lock_file" 2>/dev/null | head -n 1
}

_project_lock_is_stale() {
  local lock_file="$1"
  local owner_pid="" owner_identity="" identity_state=""

  _project_lock_validate_ancestors || return 1
  [[ "$lock_file" == "$(_project_lock_file)" ]] || return 1
  # mkdir is the atomic reservation. A contender may observe it just before the
  # owner file is written, so an ownerless directory must never be stolen.
  [[ -f "$lock_file" ]] || return 1
  owner_pid="$(_project_lock_owner_pid "$lock_file")"
  [[ -n "$owner_pid" ]] || return 1
  owner_identity="$(_project_lock_owner_field "$lock_file" process_identity)"
  identity_state="$(_process_identity_state "$owner_pid" "$owner_identity")"
  [[ "$identity_state" == "dead" || "$identity_state" == "mismatch" ]]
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
    if [[ -z "$parent_pid" ]]; then
      parent_pid="$(ps -p "$current_pid" 2>/dev/null | awk '
        NR == 1 {
          for (i = 1; i <= NF; i++) {
            if ($i == "PPID") column = i
          }
          next
        }
        NR == 2 && column { print $column }
      ')"
    fi
    [[ -n "$parent_pid" && "$parent_pid" != "$current_pid" ]] || break
    current_pid="$parent_pid"
  done

  return 1
}

# Nested run/resume invocations are allowed only when the recorded owner is in
# the caller's verified process ancestry. Process-group membership is not an
# authorization boundary: unrelated siblings commonly share a PGID.
_project_lock_is_owned_by_related_process() {
  local lock_file="$1"
  local owner_command=""
  local expected_hash="" supplied_hash=""

  owner_command="$(_project_lock_owner_field "$lock_file" command)"
  [[ "$owner_command" == "run" || "$owner_command" == "resume" || "$owner_command" == "retry" ]] || return 1
  _project_lock_is_owned_by_ancestor "$lock_file" || return 1
  [[ -n "${LH_PROJECT_LOCK_HANDOFF_TOKEN:-}" ]] || return 1
  expected_hash="$(_project_lock_owner_field "$lock_file" handoff_hash)"
  supplied_hash="$(_runtime_token_hash "$LH_PROJECT_LOCK_HANDOFF_TOKEN")" || return 1
  [[ -n "$expected_hash" && "$supplied_hash" == "$expected_hash" ]] || return 1
  _project_lock_authenticated_owner_matches "$lock_file" "$supplied_hash"
}

_project_lock_authenticated_owner_matches() {
  local lock_file="$1" supplied_hash="$2"
  local owner_pid="" owner_identity="" lock_id="" recorded_hash="" auth_file=""

  owner_pid="$(_project_lock_owner_pid "$lock_file")"
  owner_identity="$(_project_lock_owner_field "$lock_file" process_identity)"
  lock_id="$(_project_lock_owner_field "$lock_file" lock_id)"
  recorded_hash="$(_project_lock_owner_field "$lock_file" handoff_hash)"
  [[ -n "$owner_pid" && -n "$owner_identity" && -n "$lock_id" && -n "$recorded_hash" ]] || return 1
  [[ "$supplied_hash" == "$recorded_hash" ]] || return 1
  _process_identity_matches "$owner_pid" "$owner_identity" || return 1
  auth_file="$(_runtime_auth_record_for_generation project_lock "$owner_pid" "$lock_id")" || return 1
  jq -e --arg identity "$owner_identity" --arg token_hash "$recorded_hash" --arg lock_id "$lock_id" '
    .process_identity == $identity and .token_hash == $token_hash and .lock_id == $lock_id
  ' "$auth_file" >/dev/null 2>&1
}

_project_lock_retained_reentry_matches() {
  local lock_file="$1" retained_hash="" owner_pid=""

  [[ -n "${LH_PROJECT_LOCK_TOKEN:-}" && -n "${LH_PROJECT_LOCK_TOKEN_HASH:-}" ]] || return 1
  retained_hash="$(_runtime_token_hash "$LH_PROJECT_LOCK_TOKEN")" || return 1
  [[ "$retained_hash" == "$LH_PROJECT_LOCK_TOKEN_HASH" ]] || return 1
  [[ "$(_project_lock_owner_field "$lock_file" lock_id)" == "${LH_PROJECT_LOCK_ID:-}" ]] || return 1
  owner_pid="$(_project_lock_owner_pid "$lock_file")"
  [[ -n "$owner_pid" && "$owner_pid" == "${LH_PROJECT_LOCK_OWNER_PID:-}" ]] || return 1
  _project_lock_authenticated_owner_matches "$lock_file" "$retained_hash"
}

_project_lock_terminal_text() {
  local value="$1"

  printf '%s' "$value" | jq -Rrs '
    gsub("\u001b\\][^\u0007]*(\u0007|\u001b\\\\)"; "")
    | gsub("\u001b\\[[0-?]*[ -/]*[@-~]"; "")
    | gsub("\u001b[P_X^][^\u001b]*(\u001b\\\\)"; "")
    | gsub("[\u0000-\u001f\u007f-\u009f]"; " ")
  ' | tr -d '\r'
}

_clear_project_lock_dir() {
  local lock_dir="$1"
  local lock_file="${lock_dir}/owner" owner_pid="" lock_id="" auth_file=""
  [[ "$lock_dir" == "$(_project_lock_dir)" ]] || return 1
  _project_lock_validate_ancestors || return 1
  if [[ -f "$lock_file" ]]; then
    owner_pid="$(_project_lock_owner_pid "$lock_file")"
    lock_id="$(_project_lock_owner_field "$lock_file" lock_id)"
    if [[ -n "$owner_pid" && -n "$lock_id" ]]; then
      auth_file="$(_runtime_auth_record_for_generation project_lock "$owner_pid" "$lock_id" 2>/dev/null || true)"
      [[ -z "$auth_file" ]] || _runtime_auth_record_remove "$auth_file" project_lock "$owner_pid" "$lock_id" 2>/dev/null || true
    fi
  fi
  rm -f "$lock_file"
  _project_lock_validate_ancestors || return 1
  rmdir "$lock_dir" 2>/dev/null || true
  _project_lock_validate_ancestors || return 1
  rmdir "$(dirname "$lock_dir")" 2>/dev/null || true
}

_release_project_command_lock() {
  local lock_dir="${LH_PROJECT_LOCK_DIR:-}"
  local lock_file="${LH_PROJECT_LOCK_FILE:-}"
  local owner_pid="${LH_PROJECT_LOCK_OWNER_PID:-}"
  local lock_id="${LH_PROJECT_LOCK_ID:-}"
  local auth_file="${LH_PROJECT_LOCK_AUTH_FILE:-}"

  [[ -n "$lock_dir" || -n "$lock_file" ]] || return 0
  [[ -n "$owner_pid" && "$owner_pid" != "$$" ]] && return 0
  [[ -z "$lock_dir" || "$lock_dir" == "$(_project_lock_dir)" ]] || return 1
  [[ -z "$lock_file" || "$lock_file" == "$(_project_lock_file)" ]] || return 1
  _project_lock_validate_ancestors || return 1

  if [[ -n "$lock_file" && -f "$lock_file" ]]; then
    _project_lock_retained_reentry_matches "$lock_file" || return 1
    rm -f "$lock_file"
  fi
  [[ -z "$auth_file" ]] || _runtime_auth_record_remove "$auth_file" project_lock "$owner_pid" "$lock_id" 2>/dev/null || true
  if [[ -n "$lock_dir" ]]; then
    _project_lock_validate_ancestors || return 1
    rmdir "$lock_dir" 2>/dev/null || true
    _project_lock_validate_ancestors || return 1
    rmdir "$(dirname "$lock_dir")" 2>/dev/null || true
  fi

  LH_PROJECT_LOCK_DIR=""
  LH_PROJECT_LOCK_FILE=""
  LH_PROJECT_LOCK_OWNER_PID=""
  LH_PROJECT_LOCK_COMMAND=""
  LH_PROJECT_LOCK_ID=""
  LH_PROJECT_LOCK_TOKEN=""
  LH_PROJECT_LOCK_TOKEN_HASH=""
  LH_PROJECT_LOCK_AUTH_FILE=""
}

_project_lock_holder_message() {
  local lock_file="$1"
  local owner_pid=""
  local owner_command=""
  local owner_started=""
  local owner_cwd=""

  if ! _project_lock_validate_ancestors; then
    _project_lock_terminal_text "${LH_PROJECT_LOCK_ERROR:-Project command lock path is unsafe}"
    return 0
  fi
  owner_pid="$(_project_lock_owner_pid "$lock_file")"
  owner_command="$(_project_lock_owner_field "$lock_file" command)"
  owner_started="$(_project_lock_owner_field "$lock_file" started)"
  owner_cwd="$(_project_lock_owner_field "$lock_file" cwd)"
  owner_command="$(_project_lock_terminal_text "$owner_command")"
  owner_started="$(_project_lock_terminal_text "$owner_started")"
  owner_cwd="$(_project_lock_terminal_text "$owner_cwd")"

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
  local lock_id="${LH_PROJECT_LOCK_ID:-}"
  local handoff_token="${LH_PROJECT_LOCK_TOKEN:-}"
  local handoff_hash="" process_identity="" auth_file=""

  [[ "$lock_dir" == "$(_project_lock_dir)" && "$lock_file" == "$(_project_lock_file)" ]] || return 1
  _project_lock_validate_ancestors || return 1
  [[ -n "$lock_id" ]] || lock_id="$(_runtime_random_token)" || return 1
  [[ -n "$handoff_token" ]] || handoff_token="$(_runtime_random_token)" || return 1
  handoff_hash="$(_runtime_token_hash "$handoff_token")" || return 1
  process_identity="$(_process_identity_snapshot "$$")" || return 1
  auth_file="$(_runtime_auth_record_for_generation project_lock "$$" "$lock_id" 2>/dev/null || true)"
  if [[ -z "$auth_file" ]]; then
    auth_file="$(_runtime_auth_record_create project_lock "$$" "$process_identity" "$lock_id" "$handoff_hash" "$lock_id" "$command_name")" || return 1
  else
    jq -e --arg identity "$process_identity" --arg token_hash "$handoff_hash" --arg lock_id "$lock_id" '
      .process_identity == $identity and .token_hash == $token_hash and .lock_id == $lock_id
    ' "$auth_file" >/dev/null 2>&1 || return 1
  fi
  printf 'pid=%s command=%s started=%s cwd=%s lock_id=%s handoff_hash=%s process_identity=%s credential_id=%s\n' \
    "$$" "$command_name" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$PWD" "$lock_id" "$handoff_hash" "$process_identity" "$lock_id" > "$lock_file"
  _project_lock_validate_ancestors || return 1
  LH_PROJECT_LOCK_DIR="$lock_dir"
  LH_PROJECT_LOCK_FILE="$lock_file"
  LH_PROJECT_LOCK_OWNER_PID="$$"
  LH_PROJECT_LOCK_COMMAND="$command_name"
  LH_PROJECT_LOCK_ID="$lock_id"
  LH_PROJECT_LOCK_TOKEN="$handoff_token"
  LH_PROJECT_LOCK_TOKEN_HASH="$handoff_hash"
  LH_PROJECT_LOCK_AUTH_FILE="$auth_file"
  trap _release_project_command_lock EXIT
}

_try_acquire_project_command_lock() {
  local command_name="${1:-unknown}"
  local allow_related_process="${2:-true}"
  local lock_dir=""
  local lock_file=""
  local acquired_lock=0

  LH_PROJECT_LOCK_CONTENTION_FILE=""
  [[ -n "${LH_DIR:-}" ]] || return 2

  lock_dir="$(_project_lock_dir)"
  lock_file="$(_project_lock_file)"
  _project_lock_prepare_parent || return 3

  # A child that already consumed a valid one-time handoff may re-enter within
  # that same shell process. Revalidate the lock generation on every use so an
  # inherited or forged variable cannot authorize a successor lock.
  if [[ "${LH_PROJECT_LOCK_ADOPTED_PID:-}" == "$$" && -f "$lock_file" ]] &&
      _project_lock_retained_reentry_matches "$lock_file"; then
    LH_PROJECT_LOCK_COMMAND="$command_name"
    return 0
  fi

  if [[ "$allow_related_process" == "true" && -f "$lock_file" ]] && _project_lock_is_owned_by_related_process "$lock_file"; then
    if [[ "$(_project_lock_owner_pid "$lock_file")" == "$$" ]]; then
      _project_lock_record_owner "$lock_dir" "$lock_file" "$command_name"
      return 0
    fi
    LH_PROJECT_LOCK_DIR="$lock_dir"
    LH_PROJECT_LOCK_FILE="$lock_file"
    LH_PROJECT_LOCK_OWNER_PID="$(_project_lock_owner_pid "$lock_file")"
    LH_PROJECT_LOCK_COMMAND="$command_name"
    LH_PROJECT_LOCK_ID="$(_project_lock_owner_field "$lock_file" lock_id)"
    LH_PROJECT_LOCK_TOKEN="$LH_PROJECT_LOCK_HANDOFF_TOKEN"
    LH_PROJECT_LOCK_TOKEN_HASH="$(_runtime_token_hash "$LH_PROJECT_LOCK_TOKEN")"
    LH_PROJECT_LOCK_AUTH_FILE="$(_runtime_auth_record_for_generation project_lock "$LH_PROJECT_LOCK_OWNER_PID" "$LH_PROJECT_LOCK_ID")"
    LH_PROJECT_LOCK_ADOPTED_PID="$$"
    unset LH_PROJECT_LOCK_HANDOFF_TOKEN
    return 0
  fi

  if [[ -n "${LH_PROJECT_LOCK_OWNER_PID:-}" && "${LH_PROJECT_LOCK_OWNER_PID}" == "$$" && -f "$lock_file" ]] &&
      _project_lock_retained_reentry_matches "$lock_file"; then
    _project_lock_record_owner "$lock_dir" "$lock_file" "$command_name"
    return $?
  fi

  if [[ -d "$lock_dir" ]] && _project_lock_is_stale "$lock_file"; then
    _clear_project_lock_dir "$lock_dir" || return 3
    _project_lock_prepare_parent || return 3
  fi

  if mkdir "$lock_dir" 2>/dev/null; then
    _project_lock_validate_ancestors || return 3
    acquired_lock=1
  elif _project_lock_is_stale "$lock_file"; then
    _clear_project_lock_dir "$lock_dir" || return 3
    _project_lock_prepare_parent || return 3
    if mkdir "$lock_dir" 2>/dev/null; then
      _project_lock_validate_ancestors || return 3
      acquired_lock=1
    fi
  fi

  if [[ "$acquired_lock" -ne 1 ]]; then
    LH_PROJECT_LOCK_CONTENTION_FILE="$lock_file"
    return 1
  fi

  _project_lock_record_owner "$lock_dir" "$lock_file" "$command_name" || return 3
}

_acquire_project_command_lock() {
  local command_name="${1:-unknown}"
  local allow_related_process="${2:-true}"
  local acquire_status=0

  if _try_acquire_project_command_lock "$command_name" "$allow_related_process"; then
    return 0
  else
    acquire_status=$?
  fi
  [[ "$acquire_status" -ne 2 ]] || _error "Cannot lock project command: missing .lumber-hack directory"
  [[ "$acquire_status" -ne 3 ]] || _error "$(_project_lock_terminal_text "${LH_PROJECT_LOCK_ERROR:-Project command lock path is unsafe}")"
  _error "$(_project_lock_holder_message "${LH_PROJECT_LOCK_CONTENTION_FILE:-$(_project_lock_file)}")"
}
