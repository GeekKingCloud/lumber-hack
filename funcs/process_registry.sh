#!/usr/bin/env bash
# process_registry.sh — live process registry and cancellation helpers
#
# This registry contains only processes launched by lumber-hack watchdog helpers
# for the current project. Cancel uses it instead of scanning arbitrary OS
# process names.

if [[ -n "${_PROCESS_REGISTRY_SH_LOADED:-}" ]]; then
  return 0
fi
_PROCESS_REGISTRY_SH_LOADED=1

_pid_is_live() {
  local pid="$1"
  [[ "$pid" =~ ^[0-9]+$ ]] || return 1
  kill -0 "$pid" >/dev/null 2>&1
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
  local registry_root="" record_file="" tmp_file="" stage="" command=""

  [[ -n "${LH_DIR:-}" && "$pid" =~ ^[0-9]+$ ]] || return 0
  registry_root="$(_process_registry_root)"
  mkdir -p "$registry_root"
  record_file="${registry_root}/${pid}.json"
  tmp_file="${record_file}.tmp.$$"
  stage="$(_watchdog_process_stage "$@")"
  command="$(_shell_join_command "$@")"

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
      started_at: $started_at
    }' > "$tmp_file"
  mv "$tmp_file" "$record_file"
  printf '%s' "$record_file"
}

_unregister_watchdog_process() {
  local record_file="${1:-}"
  [[ -n "$record_file" ]] || return 0
  rm -f "$record_file" 2>/dev/null || true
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
  local pid="$1" signal_name="$2"
  local child_pid="" child_pids=""

  [[ -n "$pid" ]] || return 0
  child_pids="$(_child_pids "$pid" 2>/dev/null || true)"
  for child_pid in $child_pids; do
    child_pid="${child_pid//$'\r'/}"
    [[ -n "$child_pid" ]] || continue
    _signal_pid_tree "$child_pid" "$signal_name"
  done

  kill -s "$signal_name" "$pid" >/dev/null 2>&1 || true
}

_signal_pid_tree_windows() {
  local pid="$1" signal_name="$2"

  _signal_pid_tree_posix "$pid" "$signal_name"

  if command -v taskkill >/dev/null 2>&1; then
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
  local pid="$1" signal_name="$2"

  case "$(_process_platform)" in
    windows) _signal_pid_tree_windows "$pid" "$signal_name" ;;
    macos) _signal_pid_tree_macos "$pid" "$signal_name" ;;
    linux) _signal_pid_tree_linux "$pid" "$signal_name" ;;
    *) _signal_pid_tree_unix "$pid" "$signal_name" ;;
  esac
}
