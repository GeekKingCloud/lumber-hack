#!/usr/bin/env bash
# run_cleanup.sh — Run classification, cleanup preflight, and archival helpers

if [[ -n "${_RUN_CLEANUP_SH_LOADED:-}" ]]; then
  return 0
fi
_RUN_CLEANUP_SH_LOADED=1

_cleanup_run_classification() {
  local run_dir="$1"
  local status="" apply_state=""

  if [[ ! -f "${run_dir}/meta.json" ]]; then
    printf 'missing_metadata'
    return 0
  fi
  if ! jq -e 'type == "object"' "${run_dir}/meta.json" >/dev/null 2>&1; then
    printf 'invalid_metadata'
    return 0
  fi
  apply_state="$(_run_retry_classify_apply "$run_dir")"
  if [[ "$apply_state" == "completed" ]]; then
    printf 'completed'
    return 0
  fi

  status="$(_jq_text '.status // empty' "${run_dir}/meta.json" 2>/dev/null || true)"
  if [[ -n "$status" ]]; then
    printf 'active:%s' "$status"
  else
    printf 'active:unknown'
  fi
}

_cleanup_classification_is_completed() {
  [[ "$1" == "completed" ]]
}

_cleanup_candidates_json() {
  local include_completed="$1"
  local run_id="" run_dir="" classification="" completed="false"
  local candidates='[]'

  while IFS= read -r run_id; do
    [[ -n "$run_id" ]] || continue
    run_dir="${RUNS_DIR}/${run_id}"
    classification="$(_cleanup_run_classification "$run_dir")"
    completed="false"
    _cleanup_classification_is_completed "$classification" && completed="true"
    if [[ "$include_completed" != "1" && "$completed" == "true" ]]; then
      continue
    fi
    candidates="$(jq -nc \
      --argjson existing "$candidates" \
      --arg run_id "$run_id" \
      --arg path "$run_dir" \
      --arg classification "$classification" \
      --argjson completed "$completed" \
      '$existing + [{run_id:$run_id,path:$path,classification:$classification,completed:$completed}]')"
  done < <(_existing_run_ids)

  printf '%s' "$candidates"
}

_cleanup_normalize_numeric_selector() {
  local selector="$1"
  [[ "$selector" =~ ^[0-9]{1,3}$ ]] || return 1
  (( 10#$selector > 0 )) || return 1
  printf '%03d' "$((10#$selector))"
}

_cleanup_resolve_keep_selectors() {
  local candidates_json="$1"
  shift
  local selector="" normalized="" latest=""
  local resolved='[]'

  latest="$(jq -r 'if length == 0 then "" else .[-1].run_id end' <<< "$candidates_json")"
  for selector in "$@"; do
    if [[ "$selector" == "latest" ]]; then
      [[ -n "$latest" ]] || return 2
      normalized="$latest"
    else
      normalized="$(_cleanup_normalize_numeric_selector "$selector")" || return 3
    fi
    jq -e --arg id "$normalized" 'any(.[]; .run_id == $id)' <<< "$candidates_json" >/dev/null || return 4
    resolved="$(jq -nc --argjson existing "$resolved" --arg id "$normalized" \
      '$existing + [$id] | unique')"
  done

  printf '%s' "$resolved"
}

_cleanup_lock_field() {
  local lock_file="$1" field="$2"
  sed -n "s/^.*${field}=\\([^ ]*\\).*$/\\1/p" "$lock_file" 2>/dev/null | head -n 1
}

# Query only. Stale records are deliberately left for `lumberhack cancel`.
_cleanup_live_conflicts_json() {
  local conflicts='[]'
  local record_file="" auth_file="" lock_file="" pid="" run_id="" kind="" command=""
  local process_identity="" identity_state=""
  local registry_root=""

  registry_root="$(_process_registry_root)"
  if [[ -d "$registry_root" ]]; then
    for record_file in "$registry_root"/*.json; do
      [[ -f "$record_file" ]] || continue
      auth_file="$(_runtime_watchdog_auth_record_for_project_record "$record_file" 2>/dev/null || true)"
      [[ -n "$auth_file" ]] || continue
      pid="$(_jq_text '.pid // empty' "$auth_file" 2>/dev/null || true)"
      process_identity="$(_jq_text '.process_identity // empty' "$auth_file" 2>/dev/null || true)"
      identity_state="$(_process_identity_state "$pid" "$process_identity")"
      [[ "$identity_state" == "match" || "$identity_state" == "unknown" ]] || continue
      run_id="$(_jq_text '.run_id // empty' "$auth_file" 2>/dev/null || true)"
      command="$(_jq_text '.command // .stage // empty' "$auth_file" 2>/dev/null || true)"
      conflicts="$(jq -nc --argjson existing "$conflicts" --arg kind registry \
        --arg pid "$pid" --arg run_id "$run_id" --arg command "$command" --arg path "$record_file" \
        '$existing + [{kind:$kind,pid:($pid|tonumber),run_id:(if $run_id=="" then null else $run_id end),command:(if $command=="" then null else $command end),path:$path}]')"
    done
  fi

  lock_file="$(_project_lock_file)"
  if [[ -f "$lock_file" ]]; then
    pid="$(_cleanup_lock_field "$lock_file" pid)"
    if _pid_is_live "$pid" && [[ "$pid" != "${LH_PROJECT_LOCK_OWNER_PID:-}" ]]; then
      command="$(_cleanup_lock_field "$lock_file" command)"
      conflicts="$(jq -nc --argjson existing "$conflicts" --arg pid "$pid" --arg command "$command" --arg path "$lock_file" \
        '$existing + [{kind:"project_lock",pid:($pid|tonumber),run_id:null,command:(if $command=="" then null else $command end),path:$path}]')"
    fi
  fi

  for lock_file in "${RUNS_DIR}"/[0-9][0-9][0-9]/.lock/owner; do
    [[ -f "$lock_file" ]] || continue
    pid="$(_cleanup_lock_field "$lock_file" pid)"
    _pid_is_live "$pid" || continue
    run_id="$(basename "$(dirname "$(dirname "$lock_file")")")"
    conflicts="$(jq -nc --argjson existing "$conflicts" --arg pid "$pid" --arg run_id "$run_id" --arg path "$lock_file" \
      '$existing + [{kind:"run_lock",pid:($pid|tonumber),run_id:$run_id,command:null,path:$path}]')"
  done

  printf '%s' "$conflicts"
}

_cleanup_canonical_dir() {
  (cd -P -- "$1" 2>/dev/null && pwd -P)
}

_cleanup_path_is_within_lh_dir() {
  local path="$1"
  local canonical_lh="" canonical_path=""

  canonical_lh="$(_cleanup_canonical_dir "$LH_DIR")" || return 1
  canonical_path="$(_cleanup_canonical_dir "$path")" || return 1
  [[ "$canonical_path" == "$canonical_lh" || "$canonical_path" == "$canonical_lh/"* ]]
}

_cleanup_path_chain_is_safe() {
  local path="$1"
  local current="$LH_DIR"
  local relative="" component=""
  local -a components=()

  [[ ! -L "$LH_DIR" ]] || return 1
  _cleanup_path_is_within_lh_dir "$LH_DIR" || return 1
  relative="${path#"$LH_DIR"/}"
  [[ "$relative" != "$path" ]] || return 1

  IFS='/' read -r -a components <<< "$relative"
  for component in "${components[@]}"; do
    [[ -n "$component" && "$component" != "." && "$component" != ".." ]] || return 1
    current="${current}/${component}"
    [[ ! -L "$current" ]] || return 1
  done

  _cleanup_path_is_within_lh_dir "$path"
}

_cleanup_device_id() {
  stat -c '%d' "$1" 2>/dev/null || stat -f '%d' "$1" 2>/dev/null
}

_cleanup_collect_decisions() {
  local candidates_json="$1" kept_json="$2" dangerous="$3"
  local run_id="" classification=""
  local archive='[]' declined='[]'

  while IFS=$'\t' read -r run_id classification; do
    run_id="${run_id//$'\r'/}"
    classification="${classification//$'\r'/}"
    [[ -n "$run_id" ]] || continue
    if jq -e --arg id "$run_id" 'index($id) != null' <<< "$kept_json" >/dev/null; then
      continue
    fi
    if [[ "$dangerous" == "1" ]] || ask_yn "Archive run ${run_id} (${classification})?" n; then
      archive="$(jq -nc --argjson existing "$archive" --arg id "$run_id" '$existing + [$id]')"
    else
      declined="$(jq -nc --argjson existing "$declined" --arg id "$run_id" '$existing + [$id]')"
    fi
  done < <(jq -r '.[] | [.run_id,.classification] | @tsv' <<< "$candidates_json")

  jq -nc --argjson archive "$archive" --argjson declined "$declined" \
    '{archive:$archive,declined:$declined}'
}

_cleanup_archive_run() {
  local run_id="$1" expected_classification="$2"
  local source="${RUNS_DIR}/${run_id}"
  local utc="" archive_parent="" archive_root="" archive_run=""
  local actual_classification="" source_device="" archive_device=""

  if [[ ! "$run_id" =~ ^[0-9]{3}$ ]]; then
    jq -nc --arg reason "Invalid run id; source was not moved." '{ok:false,reason:$reason}'
    return 0
  fi
  if [[ ! -d "$source" ]] || ! _cleanup_path_chain_is_safe "$source"; then
    jq -nc --arg reason "Run source is missing, symlinked, or outside .lumber-hack; source was not moved." '{ok:false,reason:$reason}'
    return 0
  fi

  actual_classification="$(_cleanup_run_classification "$source")"
  if [[ "$actual_classification" != "$expected_classification" ]]; then
    jq -nc --arg reason "Run classification changed from ${expected_classification} to ${actual_classification}; source was not moved." '{ok:false,reason:$reason}'
    return 0
  fi

  utc="$(date -u +%Y%m%dT%H%M%SZ)"
  archive_parent="${LH_DIR}/aborted-runs"
  archive_root="${archive_parent}/${run_id}-${utc}"
  archive_run="${archive_root}/run"

  if [[ -L "$archive_parent" ]]; then
    jq -nc --arg reason "Archive parent is symlinked; source was not moved." '{ok:false,reason:$reason}'
    return 0
  fi
  if [[ ! -e "$archive_parent" ]]; then
    if ! mkdir "$archive_parent"; then
      jq -nc --arg reason "Archive parent could not be created; source was not moved." '{ok:false,reason:$reason}'
      return 0
    fi
  fi
  if [[ ! -d "$archive_parent" ]] || ! _cleanup_path_chain_is_safe "$archive_parent"; then
    jq -nc --arg reason "Archive parent is unsafe or outside .lumber-hack; source was not moved." '{ok:false,reason:$reason}'
    return 0
  fi

  if [[ -e "$archive_root" || -L "$archive_root" ]] || ! mkdir "$archive_root"; then
    jq -nc --arg reason "Archive destination could not be reserved; source was not moved." '{ok:false,reason:$reason}'
    return 0
  fi
  if ! _cleanup_path_chain_is_safe "$archive_root"; then
    rmdir "$archive_root" 2>/dev/null || true
    jq -nc --arg reason "Reserved archive destination is unsafe or outside .lumber-hack; source was not moved." '{ok:false,reason:$reason}'
    return 0
  fi

  source_device="$(_cleanup_device_id "$source")"
  archive_device="$(_cleanup_device_id "$archive_root")"
  if [[ -z "$source_device" || "$source_device" != "$archive_device" ]]; then
    rmdir "$archive_root" 2>/dev/null || true
    jq -nc --arg reason "Atomic same-filesystem archival could not be verified; source was not moved." '{ok:false,reason:$reason}'
    return 0
  fi

  if ! _cleanup_path_chain_is_safe "$source" || ! _cleanup_path_chain_is_safe "$archive_root"; then
    rmdir "$archive_root" 2>/dev/null || true
    jq -nc --arg reason "Source or reserved archive destination changed before rename; source was not moved." '{ok:false,reason:$reason}'
    return 0
  fi
  actual_classification="$(_cleanup_run_classification "$source")"
  if [[ "$actual_classification" != "$expected_classification" ]]; then
    rmdir "$archive_root" 2>/dev/null || true
    jq -nc --arg reason "Run classification changed from ${expected_classification} to ${actual_classification}; source was not moved." '{ok:false,reason:$reason}'
    return 0
  fi

  # The reserved destination does not exist, so portable two-operand mv is an
  # atomic same-filesystem rename. Avoid the GNU-only mv -T option.
  if ! mv "$source" "$archive_run"; then
    rmdir "$archive_root" 2>/dev/null || true
    jq -nc --arg reason "Atomic archive rename failed; source remained in place." '{ok:false,reason:$reason}'
    return 0
  fi
  jq -nc \
    --arg path "$archive_run" \
    --arg relative_path ".lumber-hack/aborted-runs/${run_id}-${utc}/run" \
    '{ok:true,path:$path,relative_path:$relative_path}'
}
