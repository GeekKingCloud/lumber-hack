#!/usr/bin/env bash
# process_registry.sh — live process registry and cancellation helpers
#
# Project records are descriptive and may be written by project workers. The
# authoritative cancellation credential lives under a canonical per-user
# runtime root and binds project, PID, start identity, kind, and generation.

if [[ -n "${_PROCESS_REGISTRY_SH_LOADED:-}" ]]; then
  return 0
fi
_PROCESS_REGISTRY_SH_LOADED=1

_pid_is_live() {
  local pid="$1"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  kill -0 "$pid" >/dev/null 2>&1
}

_runtime_random_token() {
  local token=""

  [[ -r /dev/urandom ]] || return 1
  token="$(od -An -N32 -tx1 /dev/urandom 2>/dev/null | tr -d '[:space:]')"
  [[ "$token" =~ ^[0-9a-fA-F]{64}$ ]] || return 1
  printf '%s' "$token"
}

_runtime_token_hash() {
  local token="$1"
  [[ -n "$token" ]] || return 1
  printf '%s' "$token" | git hash-object --stdin 2>/dev/null
}

_runtime_path_is_link() {
  [[ -L "$1" ]] || readlink "$1" >/dev/null 2>&1
}

_runtime_project_root() {
  local project_root="${PROJECT_ROOT:-}"

  [[ -n "$project_root" ]] || project_root="$(dirname "${LH_DIR:?}")"
  (
    cd -P -- "$project_root" 2>/dev/null || exit 1
    # MSYS rewrites POSIX path arguments passed to native Windows tools such as
    # jq. Canonicalize before signing so the serialized path and proof bind the
    # same bytes on Windows; other shells fall back to their physical path.
    pwd -W 2>/dev/null || pwd -P
  )
}

_runtime_user_base() {
  local base=""

  if [[ -n "${XDG_RUNTIME_DIR:-}" ]]; then
    base="$XDG_RUNTIME_DIR"
  elif [[ -n "${XDG_STATE_HOME:-}" ]]; then
    base="$XDG_STATE_HOME"
  else
    base="${HOME:?}/.local/state"
  fi
  mkdir -p "$base" 2>/dev/null || return 1
  [[ -d "$base" && ! -L "$base" ]] || return 1
  (cd -P -- "$base" 2>/dev/null && pwd -P)
}

_runtime_require_managed_dir() {
  local path="$1" expected_parent="$2" mode="${3:-700}"
  local parent_real="" path_real=""

  [[ ! -e "$path" && ! -L "$path" ]] && mkdir "$path" 2>/dev/null
  [[ -d "$path" ]] && ! _runtime_path_is_link "$path" || return 1
  parent_real="$(cd -P -- "$(dirname "$path")" 2>/dev/null && pwd -P)" || return 1
  path_real="$(cd -P -- "$path" 2>/dev/null && pwd -P)" || return 1
  [[ "$parent_real" == "$expected_parent" && "$path_real" == "$expected_parent/$(basename "$path")" ]] || return 1
  chmod "$mode" "$path" 2>/dev/null || true
  printf '%s\n' "$path_real"
}

_runtime_user_root() {
  local base_real="" product_real="" runtime_real="" project_real=""

  base_real="$(_runtime_user_base)" || return 1
  product_real="$(_runtime_require_managed_dir "$base_real/lumber-hack" "$base_real")" || return 1
  runtime_real="$(_runtime_require_managed_dir "$product_real/runtime" "$product_real")" || return 1
  project_real="$(_runtime_project_root)" || return 1
  case "$runtime_real/" in
    "$project_real/"*) return 1 ;;
  esac
  printf '%s\n' "$runtime_real"
}

_runtime_project_id() {
  local project_real=""
  project_real="$(_runtime_project_root)" || return 1
  printf '%s' "$project_real" | git hash-object --stdin 2>/dev/null
}

_authenticated_process_registry_root() {
  local runtime_real="" processes_real="" project_real="" project_id=""

  runtime_real="$(_runtime_user_root)" || return 1
  processes_real="$(_runtime_require_managed_dir "$runtime_real/processes" "$runtime_real")" || return 1
  project_id="$(_runtime_project_id)" || return 1
  project_real="$(_runtime_require_managed_dir "$processes_real/$project_id" "$processes_real")" || return 1
  printf '%s\n' "$project_real"
}

_runtime_auth_proof() {
  local secret="$1" project_root="$2" pid="$3" process_identity="$4" kind="$5" generation="$6"
  local token_hash="$7" lock_id="$8"

  [[ -n "$secret" && -n "$project_root" && "$pid" =~ ^[0-9]+$ && -n "$process_identity" ]] || return 1
  printf '%s\0%s\0%s\0%s\0%s\0%s\0%s\0%s' \
    "$secret" "$project_root" "$pid" "$process_identity" "$kind" "$generation" "$token_hash" "$lock_id" |
    git hash-object --stdin 2>/dev/null
}

_runtime_auth_record_create() {
  local kind="$1" pid="$2" process_identity="$3" generation="$4" token_hash="${5:-}" lock_id="${6:-}"
  local command="${7:-}" stage="${8:-}" run_id="${9:-}" log_file="${10:-}"
  local root="" project_root="" project_id="" secret="" proof="" file="" tmp="" created_at=""

  [[ "$kind" =~ ^(watchdog|project_lock|run_lock)$ ]] || return 1
  [[ "$generation" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || return 1
  root="$(_authenticated_process_registry_root)" || return 1
  project_root="$(_runtime_project_root)" || return 1
  project_id="$(_runtime_project_id)" || return 1
  secret="$(_runtime_random_token)" || return 1
  proof="$(_runtime_auth_proof "$secret" "$project_root" "$pid" "$process_identity" "$kind" "$generation" "$token_hash" "$lock_id")" || return 1
  file="$root/${kind}-${pid}-${generation}.json"
  tmp="$root/.${kind}-${pid}-${generation}.$$.tmp"
  [[ ! -e "$file" && ! -L "$file" ]] || return 1
  created_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  (
    umask 077
    jq -n \
      --arg version "1" --arg kind "$kind" --arg pid "$pid" \
      --arg project_root "$project_root" --arg project_id "$project_id" \
      --arg process_identity "$process_identity" --arg generation "$generation" \
      --arg token_hash "$token_hash" --arg lock_id "$lock_id" \
      --arg command "$command" --arg stage "$stage" --arg run_id "$run_id" \
      --arg log_file "$log_file" --arg secret "$secret" --arg proof "$proof" \
      --arg created_at "$created_at" '
        {version:($version|tonumber),kind:$kind,pid:($pid|tonumber),project_root:$project_root,project_id:$project_id,
         process_identity:$process_identity,generation:$generation,
         token_hash:(if $token_hash == "" then null else $token_hash end),
         lock_id:(if $lock_id == "" then null else $lock_id end),
         command:(if $command == "" then null else $command end),
         stage:(if $stage == "" then null else $stage end),run_id:(if $run_id == "" then null else $run_id end),
         log_file:(if $log_file == "" then null else $log_file end),credential_secret:$secret,proof:$proof,created_at:$created_at}' \
      > "$tmp"
  ) || { rm -f "$tmp"; return 1; }
  chmod 600 "$tmp" 2>/dev/null || true
  mv "$tmp" "$file" || { rm -f "$tmp"; return 1; }
  printf '%s\n' "$file"
}

_runtime_auth_record_valid() {
  local file="$1" expected_kind="${2:-}" expected_pid="${3:-}" expected_generation="${4:-}"
  local root="" parent_real="" project_root="" project_id="" kind="" pid="" process_identity="" generation=""
  local token_hash="" lock_id="" secret="" proof="" expected_proof=""

  root="$(_authenticated_process_registry_root)" || return 1
  [[ -f "$file" && ! -L "$file" ]] || return 1
  parent_real="$(cd -P -- "$(dirname "$file")" 2>/dev/null && pwd -P)" || return 1
  [[ "$parent_real" == "$root" ]] || return 1
  project_root="$(_runtime_project_root)" || return 1
  project_id="$(_runtime_project_id)" || return 1
  kind="$(jq -r '.kind // empty' "$file" 2>/dev/null || true)"
  pid="$(jq -r '.pid // empty' "$file" 2>/dev/null || true)"
  process_identity="$(jq -r '.process_identity // empty' "$file" 2>/dev/null || true)"
  generation="$(jq -r '.generation // empty' "$file" 2>/dev/null || true)"
  token_hash="$(jq -r '.token_hash // empty' "$file" 2>/dev/null || true)"
  lock_id="$(jq -r '.lock_id // empty' "$file" 2>/dev/null || true)"
  secret="$(jq -r '.credential_secret // empty' "$file" 2>/dev/null || true)"
  proof="$(jq -r '.proof // empty' "$file" 2>/dev/null || true)"
  [[ "$(jq -r '.version // empty' "$file" 2>/dev/null || true)" == "1" ]] || return 1
  [[ "$(jq -r '.project_root // empty' "$file" 2>/dev/null || true)" == "$project_root" ]] || return 1
  [[ "$(jq -r '.project_id // empty' "$file" 2>/dev/null || true)" == "$project_id" ]] || return 1
  [[ -z "$expected_kind" || "$kind" == "$expected_kind" ]] || return 1
  [[ -z "$expected_pid" || "$pid" == "$expected_pid" ]] || return 1
  [[ -z "$expected_generation" || "$generation" == "$expected_generation" ]] || return 1
  expected_proof="$(_runtime_auth_proof "$secret" "$project_root" "$pid" "$process_identity" "$kind" "$generation" "$token_hash" "$lock_id")" || return 1
  [[ -n "$proof" && "$proof" == "$expected_proof" ]]
}

_runtime_auth_record_remove() {
  local file="$1" kind="$2" pid="$3" generation="$4"
  _runtime_auth_record_valid "$file" "$kind" "$pid" "$generation" || return 1
  rm -f "$file"
}

_runtime_auth_record_for_generation() {
  local kind="$1" pid="$2" generation="$3" root="" file=""
  root="$(_authenticated_process_registry_root)" || return 1
  file="$root/${kind}-${pid}-${generation}.json"
  _runtime_auth_record_valid "$file" "$kind" "$pid" "$generation" || return 1
  printf '%s\n' "$file"
}

_runtime_watchdog_auth_record_for_project_record() {
  local record_file="$1" registry_root="" registry_real="" parent_real=""
  local pid="" generation="" auth_file=""

  registry_root="$(_process_registry_root)"
  [[ -f "$record_file" && ! -L "$record_file" ]] || return 1
  registry_real="$(cd -P -- "$registry_root" 2>/dev/null && pwd -P)" || return 1
  parent_real="$(cd -P -- "$(dirname "$record_file")" 2>/dev/null && pwd -P)" || return 1
  [[ "$parent_real" == "$registry_real" ]] || return 1
  pid="$(jq -r '.pid // empty' "$record_file" 2>/dev/null || true)"
  generation="$(jq -r '.credential_id // empty' "$record_file" 2>/dev/null || true)"
  [[ "$pid" =~ ^[0-9]+$ && "$generation" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]] || return 1
  [[ "$(basename "$record_file")" == "${pid}.json" ]] || return 1
  auth_file="$(_runtime_auth_record_for_generation watchdog "$pid" "$generation")" || return 1
  printf '%s\n' "$auth_file"
}

# A PID alone is not process identity: operating systems reuse it. Pair it with
# the stable process start time and executable name exposed by ps. Callers must
# fail closed when the host cannot provide both fields.
_process_identity_snapshot() {
  local pid="$1" started="" executable="" process_row=""

  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  started="$(ps -p "$pid" -o lstart= 2>/dev/null | tr -d '\r' | awk '{$1=$1; print; exit}')"
  executable="$(ps -p "$pid" -o comm= 2>/dev/null | tr -d '\r' | awk '{$1=$1; print; exit}')"
  if [[ -n "$started" && -n "$executable" ]]; then
    printf '%s\n%s\n%s' "$pid" "$started" "$executable" | git hash-object --stdin 2>/dev/null
    return $?
  fi

  # MSYS ps does not implement GNU lstart/comm format selectors. Its default
  # row includes the stable start field and Windows process id, so hash that
  # complete row only on hosts where the portable selector is unavailable.
  process_row="$(ps -p "$pid" 2>/dev/null | tr -d '\r' | awk '
    NR == 1 {
      for (i = 1; i <= NF; i++) {
        if ($i == "PID") pid_col = i
        else if ($i == "WINPID") winpid_col = i
        else if ($i == "STIME") stime_col = i
        else if ($i == "COMMAND" || $i == "CMD") command_col = i
      }
      next
    }
    NR == 2 && pid_col && winpid_col && stime_col && command_col {
      print $pid_col "|" $winpid_col "|" $stime_col "|" $command_col
      exit
    }
  ')"
  [[ -n "$process_row" ]] || return 1
  printf '%s\n%s' "$pid" "$process_row" | git hash-object --stdin 2>/dev/null
}

_process_identity_stable_snapshot() {
  local pid="$1" previous="" current="" attempt=0

  # A freshly spawned MSYS process may still be replacing its shell image.
  # Require two consecutive observations so cancellation never authenticates
  # the transient executable identity under a reusable PID.
  for ((attempt = 0; attempt < 20; attempt++)); do
    current="$(_process_identity_snapshot "$pid" 2>/dev/null || true)"
    if [[ -n "$current" && "$current" == "$previous" ]]; then
      printf '%s' "$current"
      return 0
    fi
    previous="$current"
    sleep 0.05
  done
  return 1
}

_process_identity_matches() {
  local pid="$1" expected="$2" actual=""
  [[ -n "$expected" ]] || return 1
  actual="$(_process_identity_snapshot "$pid")" || return 1
  [[ "$actual" == "$expected" ]]
}

_process_identity_state() {
  local pid="$1" expected="$2" actual=""

  if ! _pid_is_live "$pid"; then
    printf 'dead'
    return 0
  fi
  if [[ -z "$expected" ]]; then
    printf 'unknown'
    return 0
  fi
  actual="$(_process_identity_snapshot "$pid" 2>/dev/null || true)"
  if [[ -z "$actual" ]]; then
    printf 'unknown'
  elif [[ -n "$expected" && "$actual" == "$expected" ]]; then
    printf 'match'
  else
    printf 'mismatch'
  fi
}

_runtime_dir() {
  printf '%s/runtime' "${LH_DIR:?}"
}

_process_registry_root() {
  printf '%s/processes' "$(_runtime_dir)"
}

_watchdog_process_stage() {
  local command_path="${2:-${1:-command}}"
  local stage="${LUMBERHACK_WATCHDOG_STAGE:-}"

  if [[ -z "$stage" && "$command_path" == *.sh ]]; then
    stage="$(basename "$command_path" .sh)"
  fi
  [[ -n "$stage" ]] || stage="command"
  printf '%s' "$stage"
}

_shell_join_command() {
  local arg="" joined=""
  for arg in "$@"; do
    if [[ -n "$joined" ]]; then
      joined+=" "
    fi
    printf -v joined '%s%q' "$joined" "$arg"
  done
  printf '%s' "$joined"
}

_register_watchdog_process() {
  local pid="$1" log_file="$2" stdout_file="$3" stderr_file="$4"
  shift 4
  local registry_root="" record_file="" tmp_file="" auth_file="" stage="" command=""
  local record_id="" process_identity=""

  [[ -n "${LH_DIR:-}" && "$pid" =~ ^[0-9]+$ ]] || return 1
  registry_root="$(_process_registry_root)"
  mkdir -p "$registry_root"
  record_file="${registry_root}/${pid}.json"
  tmp_file="${record_file}.tmp.$$"
  stage="$(_watchdog_process_stage "$@")"
  command="$(_shell_join_command "$@")"
  record_id="$(_runtime_random_token)" || return 1
  process_identity="$(_process_identity_stable_snapshot "$pid")" || return 1
  auth_file="$(_runtime_auth_record_create watchdog "$pid" "$process_identity" "$record_id" "" "" "$command" "$stage" "${RUN_ID:-}" "$log_file")" || return 1

  jq -n \
    --arg pid "$pid" \
    --arg owner_pid "$$" \
    --arg project_root "${PROJECT_ROOT:-}" \
    --arg run_id "${RUN_ID:-}" \
    --arg run_dir "${RUN_DIR:-}" \
    --arg stage "$stage" \
    --arg log_file "$log_file" \
    --arg stdout_file "$stdout_file" \
    --arg stderr_file "$stderr_file" \
    --arg command "$command" \
    --arg record_id "$record_id" \
    --arg process_identity "$process_identity" \
    --arg credential_id "$record_id" \
    --arg started_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '{
      pid: ($pid | tonumber),
      owner_pid: ($owner_pid | tonumber),
      project_root: $project_root,
      run_id: $run_id,
      run_dir: $run_dir,
      stage: $stage,
      log_file: (if $log_file == "" then null else $log_file end),
      stdout_file: (if $stdout_file == "" then null else $stdout_file end),
      stderr_file: (if $stderr_file == "" then null else $stderr_file end),
      command: $command,
      record_id: $record_id,
      process_identity: $process_identity,
      credential_id: $credential_id,
      started_at: $started_at
    }' > "$tmp_file"
  mv "$tmp_file" "$record_file"
  printf '%s\t%s\t%s\t%s' "$record_file" "$record_id" "$auth_file" "$process_identity"
}

_unregister_watchdog_process() {
  local record_file="${1:-}"
  local expected_record_id="${2:-}"
  local auth_file="${3:-}"
  local current_record_id=""
  [[ -n "$expected_record_id" ]] || return 0
  if [[ -n "$record_file" && -f "$record_file" && ! -L "$record_file" ]]; then
    current_record_id="$(jq -r '.record_id // empty' "$record_file" 2>/dev/null || true)"
    [[ "$current_record_id" != "$expected_record_id" ]] || rm -f "$record_file" 2>/dev/null || true
  fi
  [[ -z "$auth_file" ]] || _runtime_auth_record_remove "$auth_file" watchdog "" "$expected_record_id" 2>/dev/null || true
}

_child_pids() {
  local pid="$1"
  local children=""

  children="$(ps -o pid= --ppid "$pid" 2>/dev/null | awk '{print $1}')"
  if [[ -n "${children//[[:space:]]/}" ]]; then
    printf '%s\n' "$children"
    return 0
  fi

  ps -f 2>/dev/null | awk -v target="$pid" 'NR > 1 && $3 == target { print $2 }'
}

# Process-tree signaling is best-effort and platform-specific. POSIX shells get
# recursive child signaling; Windows also asks taskkill to traverse descendants.
_process_platform() {
  case "$(uname -s 2>/dev/null || true)" in
    MINGW*|MSYS*|CYGWIN*) printf 'windows' ;;
    Darwin*) printf 'macos' ;;
    Linux*) printf 'linux' ;;
    *) printf 'unix' ;;
  esac
}

_signal_pid_tree_posix() {
  local pid="$1" signal_name="$2" expected_identity="$3"
  local child_pid="" child_pids="" child_identity=""

  _process_identity_matches "$pid" "$expected_identity" || return 1
  child_pids="$(_child_pids "$pid" 2>/dev/null || true)"
  for child_pid in $child_pids; do
    child_pid="${child_pid//$'\r'/}"
    [[ -n "$child_pid" ]] || continue
    _process_identity_matches "$pid" "$expected_identity" || return 1
    child_identity="$(_process_identity_snapshot "$child_pid" 2>/dev/null || true)"
    [[ -n "$child_identity" ]] || continue
    _signal_pid_tree "$child_pid" "$signal_name" "$child_identity" || true
  done

  _process_identity_matches "$pid" "$expected_identity" || return 1
  kill -s "$signal_name" "$pid" >/dev/null 2>&1 || true
}

_signal_pid_tree_windows() {
  local pid="$1" signal_name="$2" expected_identity="$3"

  _signal_pid_tree_posix "$pid" "$signal_name" "$expected_identity" || return 1

  # TERM may have completed the cancellation already. A missing process is a
  # successful stop, not an identity mismatch; only a still-live PID may reach
  # the native tree fallback, and it must still match immediately beforehand.
  _pid_is_live "$pid" || return 0

  if command -v taskkill >/dev/null 2>&1; then
    # After the authorized signal, a missing or different identity means the
    # original process is gone (or the PID was reused). Never signal that PID
    # again, but preserve the successful cancellation result.
    _process_identity_matches "$pid" "$expected_identity" || return 0
    if [[ "$signal_name" == "KILL" ]]; then
      taskkill //PID "$pid" //T //F >/dev/null 2>&1 || true
    else
      taskkill //PID "$pid" //T >/dev/null 2>&1 || true
    fi
  fi
}

_signal_pid_tree_macos() {
  _signal_pid_tree_posix "$@"
}

_signal_pid_tree_linux() {
  _signal_pid_tree_posix "$@"
}

_signal_pid_tree_unix() {
  _signal_pid_tree_posix "$@"
}

_signal_pid_tree() {
  local pid="$1" signal_name="$2" expected_identity="$3"

  [[ -n "$expected_identity" ]] || return 1

  case "$(_process_platform)" in
    windows) _signal_pid_tree_windows "$pid" "$signal_name" "$expected_identity" ;;
    macos) _signal_pid_tree_macos "$pid" "$signal_name" "$expected_identity" ;;
    linux) _signal_pid_tree_linux "$pid" "$signal_name" "$expected_identity" ;;
    *) _signal_pid_tree_unix "$pid" "$signal_name" "$expected_identity" ;;
  esac
}
