#!/usr/bin/env bash
# agent_tasks.sh — reusable coding-agent task artifact helpers for lumber-hack

if [[ -n "${_AGENT_TASKS_SH_LOADED:-}" ]]; then
  return 0
fi
_AGENT_TASKS_SH_LOADED=1

AGENT_TASK_MAX_ATTEMPTS=2

_agent_task_slug() {
  local value="${1:-task}"
  value=$(printf '%s' "$value" | tr '[:upper:]' '[:lower:]' | tr -cs '[:alnum:]' '-')
  value="${value#-}"
  value="${value%-}"
  [[ -n "$value" ]] || value="task"
  printf '%s' "$value"
}

_agent_task_next_dir() {
  local run_dir="$1"
  local task_name="$2"
  local root=""
  local next_id=""

  root="${run_dir}/agent-tasks/$(_agent_task_slug "$task_name")"
  mkdir -p "$root"
  next_id="$(find "$root" -maxdepth 1 -mindepth 1 -type d -name '[0-9][0-9][0-9]' 2>/dev/null | sed 's#.*/##' | sort -n | tail -n 1)"
  if [[ -z "$next_id" ]]; then
    next_id="001"
  else
    next_id="$(printf '%03d' "$((10#$next_id + 1))")"
  fi
  printf '%s/%s' "$root" "$next_id"
}

_agent_task_write_prompt() {
  local prompt_file="$1"
  local prompt_asset="$2"
  local request_file="$3"
  local output_file="$4"
  local task_kind="$5"

  {
    _coding_agent_prompt_header "$task_kind"
    cat "$LUMBERHACK_DIR/$prompt_asset"
    printf '\n\n## Task Files\n\n'
    printf -- '- Request JSON: `%s`\n' "$request_file"
    printf -- '- Task output file: `%s`\n' "$output_file"
    printf '\nRead the request JSON exactly as written. Read referenced input files directly from disk. If the sandbox permits writing the task output file, write exactly the requested task result there. If the sandbox is read-only or file writes are blocked, return exactly the requested task result as your final response instead. Do not mutate canonical lumber-hack run artifacts, project source files, adapter state, or any other file unless the request explicitly names it as the task output file.\n'
  } > "$prompt_file"
}

_agent_task_normalize_json_output() {
  local output_file="$1"
  local raw=""
  local extracted=""

  [[ -s "$output_file" ]] || return 1
  raw="$(cat "$output_file")"
  if extracted="$(_extract_json "$raw" 2>/dev/null)"; then
    printf '%s\n' "$extracted" > "$output_file"
    return 0
  fi
  return 1
}

_agent_task_run_agent_with_retry() {
  local -n __response_ref="$1"
  local task_name="$2"
  local work_dir="$3"
  local prompt_file="$4"
  local timeout_hint="$5"
  local stage_label="$6"
  local output_file="$7"
  local max_attempts="$AGENT_TASK_MAX_ATTEMPTS"
  local attempt=1
  local status=0
  local had_errexit=0
  local agent_response=""

  [[ "$max_attempts" =~ ^[0-9]+$ && "$max_attempts" -gt 0 ]] || max_attempts=2

  while (( attempt <= max_attempts )); do
    if [[ "$-" == *e* ]]; then
      had_errexit=1
      set +e
    else
      had_errexit=0
    fi

    agent_response="$(_coding_agent_run "artifact" "$work_dir" "$(cat "$prompt_file")" "$timeout_hint" "$stage_label")"
    status=$?

    if [[ "$had_errexit" -eq 1 ]]; then
      set -e
    fi

    if [[ "$status" -eq 0 ]]; then
      __response_ref="$agent_response"
      return 0
    fi

    if (( attempt < max_attempts )); then
      printf 'Warning: coding-agent task %s failed on attempt %s/%s; retrying once.\n' "$task_name" "$attempt" "$max_attempts" >&2
      : > "$output_file"
    fi
    attempt=$((attempt + 1))
  done

  return "$status"
}

_agent_task_run_json() {
  local task_name="$1"
  local prompt_asset="$2"
  local request_file="$3"
  local output_file="$4"
  local work_dir="$5"
  local timeout_hint="${6:-}"
  local stage_label="${7:-$1}"
  local prompt_file="${8:-}"
  local response_file="${9:-}"
  local response=""

  _coding_agent_require_available
  mkdir -p "$(dirname "$output_file")"
  [[ -n "$prompt_file" ]] || prompt_file="$(dirname "$output_file")/prompt.md"
  [[ -n "$response_file" ]] || response_file="$(dirname "$output_file")/response.txt"
  : > "$output_file"
  _agent_task_write_prompt "$prompt_file" "$prompt_asset" "$request_file" "$output_file" "$task_name"

  _agent_task_run_agent_with_retry response "$task_name" "$work_dir" "$prompt_file" "$timeout_hint" "$stage_label" "$output_file"
  printf '%s' "$response" > "$response_file"

  if ! _agent_task_normalize_json_output "$output_file"; then
    printf '%s' "$response" > "$output_file"
    _agent_task_normalize_json_output "$output_file" || return 1
  fi
}

_agent_task_run_text() {
  local task_name="$1"
  local prompt_asset="$2"
  local request_file="$3"
  local output_file="$4"
  local work_dir="$5"
  local timeout_hint="${6:-}"
  local stage_label="${7:-$1}"
  local prompt_file="${8:-}"
  local response_file="${9:-}"
  local response=""

  _coding_agent_require_available
  mkdir -p "$(dirname "$output_file")"
  [[ -n "$prompt_file" ]] || prompt_file="$(dirname "$output_file")/prompt.md"
  [[ -n "$response_file" ]] || response_file="$(dirname "$output_file")/response.txt"
  : > "$output_file"
  _agent_task_write_prompt "$prompt_file" "$prompt_asset" "$request_file" "$output_file" "$task_name"

  _agent_task_run_agent_with_retry response "$task_name" "$work_dir" "$prompt_file" "$timeout_hint" "$stage_label" "$output_file"
  printf '%s' "$response" > "$response_file"

  if [[ ! -s "$output_file" ]]; then
    printf '%s' "$response" > "$output_file"
  fi
  [[ -s "$output_file" ]]
}
