#!/usr/bin/env bash
# source_resolver.sh — resolve interactive source-material hints into paths

if [[ -n "${_SOURCE_RESOLVER_SH_LOADED:-}" ]]; then
  return 0
fi
_SOURCE_RESOLVER_SH_LOADED=1

_source_hint_task_dir() {
  local root=""

  if [[ -n "${RUN_DIR:-}" && -d "${RUN_DIR:-}" ]]; then
    _agent_task_next_dir "$RUN_DIR" "source-resolve"
    return 0
  fi

  root="${LH_DIR:?}/runtime/source-resolve"
  mkdir -p "$root"
  mktemp -d "${root}/source-resolve-XXXXXX"
}

_source_hint_candidate_paths_json() {
  local root="${1:?}"

  (
    cd "$root" || exit 1
    find . -maxdepth 5 \
      \( -path './.git' -o -path './.lumber-hack' -o -path './.atoshell' -o -path './node_modules' \) -prune \
      -o \( -type f -o -type d \) -print 2>/dev/null \
      | sed 's#^\./##' \
      | awk 'NF && $0 != "."' \
      | sort \
      | head -n 500
  ) | jq -Rcs 'split("\n") | map(select(length > 0))'
}

_source_hint_existing_path_absolute() {
  local path="${1:?}"
  local project_path=""

  if [[ -f "$path" || -d "$path" ]]; then
    _scan_absolute_source_path "$path"
    return 0
  fi

  project_path="${PROJECT_ROOT:?}/$path"
  if [[ -f "$project_path" || -d "$project_path" ]]; then
    _scan_absolute_source_path "$project_path"
    return 0
  fi

  return 1
}

_source_hint_resolution_file_is_valid() {
  local output_file="${1:?}"

  jq -e '
    type == "object"
    and ((.ok // false) | type == "boolean")
    and (
      (.ok == false and ((.error // "") | type == "string") and ((.error // "") | length > 0))
      or
      (.ok == true
       and ((.resolved_paths // []) | type == "array")
       and all((.resolved_paths // [])[]; type == "string")
       and ((.ignored_hints // []) | type == "array")
       and all((.ignored_hints // [])[]; type == "string")
       and ((.message // "") | type == "string"))
    )
  ' "$output_file" >/dev/null 2>&1
}

_source_hint_resolve_paths() {
  local stage="${1:?}"
  local hint="${2:?}"
  local trimmed="${hint//[[:space:]]/}"
  local task_dir=""
  local candidates_file=""
  local request_file=""
  local output_file=""
  local resolved=""
  local abs_path=""
  local ok=""
  local error=""
  local emitted=0
  local message=""

  [[ -n "$trimmed" ]] || return 0

  if abs_path="$(_source_hint_existing_path_absolute "$hint" 2>/dev/null)"; then
    printf '%s\n' "$abs_path"
    return 0
  fi

  if ! _coding_agent_is_available >/dev/null 2>&1; then
    printf 'Warning: source hint was not a path and no coding agent is available to resolve it: %s\n' "$hint" >&2
    return 0
  fi

  printf 'Resolving source hint with coding agent: %s\n' "$hint" >&2
  task_dir="$(_source_hint_task_dir)"
  mkdir -p "$task_dir"
  candidates_file="${task_dir}/candidate-paths.json"
  request_file="${task_dir}/request.json"
  output_file="${task_dir}/output.json"

  _source_hint_candidate_paths_json "$PROJECT_ROOT" > "$candidates_file"
  jq -n \
    --arg task "source_resolve" \
    --arg stage "$stage" \
    --arg project_root "$PROJECT_ROOT" \
    --arg hint "$hint" \
    --slurpfile candidate_paths "$candidates_file" \
    '{
      task: $task,
      stage: $stage,
      project_root: $project_root,
      hint: $hint,
      candidate_paths: ($candidate_paths[0] // [])
    }' > "$request_file"

  if ! _agent_task_run_json "source_resolve" "prompts/commands/SOURCE_RESOLVE.md" "$request_file" "$output_file" "$PROJECT_ROOT" "${PIPELINE_TIMEOUT_GENERAL:-120}" "source-resolve"; then
    printf 'Warning: source hint resolver failed; continuing without that source: %s\n' "$hint" >&2
    return 0
  fi

  if ! _source_hint_resolution_file_is_valid "$output_file"; then
    printf 'Warning: source hint resolver returned invalid output; continuing without that source: %s\n' "$hint" >&2
    return 0
  fi

  ok="$(jq -r '.ok' "$output_file")"
  if [[ "$ok" != "true" ]]; then
    error="$(jq -r '.error // "resolution failed"' "$output_file")"
    printf 'Warning: source hint resolver could not resolve source: %s\n' "$error" >&2
    return 0
  fi

  while IFS= read -r resolved; do
    resolved="${resolved%$'\r'}"
    [[ -n "$resolved" ]] || continue
    if abs_path="$(_source_hint_existing_path_absolute "$resolved" 2>/dev/null)"; then
      emitted=1
      printf 'Resolved source hint to: %s\n' "$abs_path" >&2
      printf '%s\n' "$abs_path"
    else
      printf 'Warning: source hint resolver returned a missing path and it was ignored: %s\n' "$resolved" >&2
    fi
  done < <(jq -r '.resolved_paths[]?' "$output_file")

  if [[ "$emitted" -eq 0 ]]; then
    message="$(jq -r '.message // "No matching local file or folder was found."' "$output_file")"
    printf 'No matching source was resolved for hint: %s\n' "$hint" >&2
    [[ -n "${message//[[:space:]]/}" ]] && printf 'Resolver note: %s\n' "$message" >&2
  fi
}
