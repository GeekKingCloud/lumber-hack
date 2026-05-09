#!/usr/bin/env bash
# coding_agent.sh — coding-agent adapter helpers for lumberhack

if [[ -n "${_CODING_AGENT_SH_LOADED:-}" ]]; then
  return 0
fi
_CODING_AGENT_SH_LOADED=1

_coding_agent_adapter_local() {
  printf '%s' "${CODING_AGENT:-}"
}

_coding_agent_is_available() {
  if declare -f depsCall >/dev/null && depsCall "coding_agent.is_available"; then
    return 0
  fi
  _coding_agent_is_available_local
}

_coding_agent_require_available() {
  if ! _coding_agent_is_available >/dev/null 2>&1; then
    _error "Coding agent adapter '$(_coding_agent_adapter_local)' is not available"
  fi
}

_coding_agent_is_available_local() {
  local adapter=""
  local runner=""

  adapter="$(_coding_agent_adapter_local)"
  [[ -n "$adapter" ]] || return 1
  runner="$(_coding_agent_adapter_runner_path "$adapter")"
  [[ -f "$runner" ]] || return 1
  bash "$runner" --check >/dev/null 2>&1
}

_coding_agent_timeout_seconds() {
  local timeout_hint="${1:-}"
  local stage_label="${2:-general}"

  if [[ "$timeout_hint" =~ ^[0-9]+$ ]]; then
    printf '%s' "$timeout_hint"
    return 0
  fi

  if [[ -n "$timeout_hint" ]]; then
    stage_label="$timeout_hint"
  fi

  _pipeline_stage_timeout_seconds "$stage_label"
}

_coding_agent_wrapup_timeout_seconds() {
  _pipeline_wrapup_timeout_seconds
}

_coding_agent_export_git_safe_directories() {
  local path key value count=0
  local -A seen=()

  if [[ -n "${GIT_CONFIG_COUNT:-}" && "$GIT_CONFIG_COUNT" =~ ^[0-9]+$ ]]; then
    while (( count < GIT_CONFIG_COUNT )); do
      unset "GIT_CONFIG_KEY_$count" "GIT_CONFIG_VALUE_$count"
      count=$((count + 1))
    done
  fi

  count=0
  for path in "$@"; do
    [[ -n "$path" && -d "$path" ]] || continue
    [[ -z "${seen[$path]+x}" ]] || continue
    seen["$path"]=1
    key="GIT_CONFIG_KEY_$count"
    value="GIT_CONFIG_VALUE_$count"
    export "$key=safe.directory"
    export "$value=$path"
    count=$((count + 1))
  done

  if (( count > 0 )); then
    export GIT_CONFIG_COUNT="$count"
  else
    unset GIT_CONFIG_COUNT
  fi
}

_coding_agent_timeout_context_dir() {
  local base_dir="${RUN_DIR:-${LH_DIR:?}/runtime}"
  printf '%s' "${base_dir}/logs"
}

_coding_agent_timeout_context_file() {
  local stage_label="${1:-general}"
  local safe_stage=""
  local log_dir=""

  safe_stage=$(printf '%s' "$stage_label" | tr -cs '[:alnum:]' '-')
  safe_stage="${safe_stage#-}"
  safe_stage="${safe_stage%-}"
  [[ -n "$safe_stage" ]] || safe_stage="general"

  log_dir=$(_coding_agent_timeout_context_dir)
  mkdir -p "$log_dir"
  mktemp "${log_dir}/${safe_stage}-coding-agent-timeout-XXXXXX.md"
}

_coding_agent_prompt_kind() {
  local prompt="${1:-}"
  awk '
    /^Task kind: / {
      sub(/^Task kind: /, "", $0)
      print
      exit
    }
  ' <<<"$prompt"
}

_coding_agent_file_excerpt_head() {
  local file="$1"
  local max_lines="${2:-20}"
  [[ -s "$file" ]] || return 0
  sed -n "1,${max_lines}p" "$file"
}

_coding_agent_file_excerpt_tail() {
  local file="$1"
  local max_lines="${2:-20}"
  [[ -s "$file" ]] || return 0
  tail -n "$max_lines" "$file"
}

_coding_agent_record_timeout_context() {
  local stage_label="$1"
  local mode="$2"
  local cwd="$3"
  local prompt="$4"
  local timeout_seconds="$5"
  local wrapup_seconds="$6"
  local stdout_file="$7"
  local stderr_file="$8"
  local response_file="$9"
  local artifact_file=""
  local prompt_kind=""
  local response_excerpt=""
  local stderr_excerpt=""
  local wrapup_captured="no"

  artifact_file=$(_coding_agent_timeout_context_file "$stage_label")
  prompt_kind=$(_coding_agent_prompt_kind "$prompt")
  response_excerpt=$(_coding_agent_file_excerpt_head "$response_file")
  if [[ -z "${response_excerpt//[[:space:]]/}" ]]; then
    response_excerpt=$(_coding_agent_file_excerpt_head "$stdout_file")
  fi
  stderr_excerpt=$(_coding_agent_file_excerpt_tail "$stderr_file")

  if [[ -n "${response_excerpt//[[:space:]]/}${stderr_excerpt//[[:space:]]/}" ]]; then
    wrapup_captured="yes"
  fi

  {
    printf '# Coding Agent Timeout Context\n\n'
    printf -- '- Stage: %s\n' "$stage_label"
    printf -- '- Mode: %s\n' "$mode"
    if [[ -n "$prompt_kind" ]]; then
      printf -- '- Prompt kind: %s\n' "$prompt_kind"
    fi
    printf -- '- Soft timeout: %ss\n' "$timeout_seconds"
    printf -- '- Wrap-up window: %ss\n' "$wrapup_seconds"
    printf -- '- Working directory: %s\n' "$cwd"
    printf -- '- Timestamp (UTC): %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf -- '- Wrap-up context captured: %s\n\n' "$wrapup_captured"

    printf '## Response Excerpt\n\n'
    if [[ -n "${response_excerpt//[[:space:]]/}" ]]; then
      printf '```text\n%s\n```\n\n' "$response_excerpt"
    else
      printf '_No response text was captured._\n\n'
    fi

    printf '## Stderr Excerpt\n\n'
    if [[ -n "${stderr_excerpt//[[:space:]]/}" ]]; then
      printf '```text\n%s\n```\n' "$stderr_excerpt"
    else
      printf '_No stderr text was captured._\n'
    fi
  } > "$artifact_file"

  LUMBERHACK_LAST_TIMEOUT_CONTEXT_FILE="$artifact_file"
  printf '%s' "$artifact_file"
}

_coding_agent_run() {
  if declare -f depsCall >/dev/null && depsCall "coding_agent.run" "$@"; then
    return 0
  fi
  _coding_agent_run_local "$@"
}

_coding_agent_prompt_header() {
  local prompt_kind="$1"

  cat <<EOF
# Lumberhack Coding Agent Task

You are operating inside a real project checkout on disk.
Follow the task instructions exactly.
Inspect files directly from the working tree when needed.
Make only the requested changes or produce only the requested artifact.

## Repository Instructions

Before doing any task work, read and follow every project-owned AGENTS.md that applies to this checkout.
Start at the working directory and project root, then search downward for nested AGENTS.md files that cover files you inspect or edit.
If an AGENTS.md points to shared instructions or another repository entry point, read that referenced file before continuing.
If a required AGENTS.md or referenced instruction file cannot be read, stop and report that blocker instead of proceeding.

Task kind: ${prompt_kind}

EOF
}

_coding_agent_run_local() {
  local mode="$1"
  local cwd="$2"
  local prompt="$3"
  local timeout_hint="${4:-}"
  local stage_label="${5:-general}"
  local adapter=""
  local runner=""
  local timeout_seconds=""
  local wrapup_seconds=""
  local stdout_file=""
  local stderr_file=""
  local output_file=""
  local prompt_file=""
  local status=0
  local context_file=""
  local error_detail=""
  local had_errexit=0
  local response=""
  local -a adapter_cmd=()

  adapter="$(_coding_agent_adapter_local)"
  runner="$(_coding_agent_adapter_require_local "$adapter")"
  timeout_seconds="$(_coding_agent_timeout_seconds "$timeout_hint" "$stage_label")"
  wrapup_seconds="$(_coding_agent_wrapup_timeout_seconds)"

  stdout_file=$(mktemp)
  stderr_file=$(mktemp)
  output_file=$(mktemp)
  prompt_file=$(mktemp)
  printf '%s' "$prompt" > "$prompt_file"
  _coding_agent_export_git_safe_directories "${PROJECT_ROOT:-}" "$cwd"
  adapter_cmd=(
    env
    "LUMBERHACK_DIR=$LUMBERHACK_DIR"
    "${BASH:-bash}"
    "$runner"
    "$mode"
    "$cwd"
    "$prompt_file"
    "$output_file"
    "$timeout_seconds"
    "$wrapup_seconds"
    "$stage_label"
  )

  if [[ "$-" == *e* ]]; then
    had_errexit=1
    set +e
  fi

  LUMBERHACK_WATCHDOG_STAGE="$stage_label" _watchdog_run_to_files \
    "$timeout_seconds" \
    "$wrapup_seconds" \
    "" \
    "$stdout_file" \
    "$stderr_file" \
    "${adapter_cmd[@]}"
  status=$?

  if [[ "$had_errexit" -eq 1 ]]; then
    set -e
  fi

  if [[ "$status" -eq 124 ]]; then
    context_file=$(_coding_agent_record_timeout_context "$stage_label" "$mode" "$cwd" "$prompt" "$timeout_seconds" "$wrapup_seconds" "$stdout_file" "$stderr_file" "$output_file")
    rm -f "$prompt_file" "$stdout_file" "$stderr_file" "$output_file"
    _error "Coding agent adapter '${adapter}' timed out after ${timeout_seconds}s. Timeout context: ${context_file}"
  fi

  if [[ "$status" -ne 0 && ! -s "$output_file" ]]; then
    error_detail=$(_coding_agent_file_excerpt_tail "$stderr_file" 1)
    rm -f "$prompt_file" "$stdout_file" "$stderr_file" "$output_file"
    if [[ -n "${error_detail//[[:space:]]/}" ]]; then
      _error "Coding agent adapter '${adapter}' failed with exit code ${status}: ${error_detail}"
    fi
    _error "Coding agent adapter '${adapter}' failed with exit code ${status}"
  fi

  if [[ -s "$output_file" ]]; then
    response=$(cat "$output_file")
  else
    response=$(cat "$stdout_file")
  fi

  rm -f "$prompt_file" "$stdout_file" "$stderr_file" "$output_file"
  printf '%s' "$response"
}
