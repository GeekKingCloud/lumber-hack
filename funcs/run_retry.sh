#!/usr/bin/env bash
# run_retry.sh - validated lifecycle continuation and retry-copy helpers

if [[ -n "${_RUN_RETRY_SH_LOADED:-}" ]]; then return 0; fi
_RUN_RETRY_SH_LOADED=1

_run_retry_stages=(scan assess delegate slice ticket realign apply)

_run_retry_stage_index() {
  local wanted="$1" i
  for i in "${!_run_retry_stages[@]}"; do
    [[ "${_run_retry_stages[$i]}" == "$wanted" ]] && { printf '%s\n' "$i"; return 0; }
  done
  return 1
}

_run_retry_digest_file() {
  git hash-object -- "$1"
}

_run_retry_tree_hash() {
  local root="$1" excluded_path="${2:-}" include_locks="${3:-false}" exclude_check_reports="${4:-false}"
  local file full_path hash result key entry_type
  local unsorted manifest i j
  local -a files=()
  local LC_ALL=C
  unsorted="$(mktemp)"
  manifest="$(mktemp)"
  if ! (cd "$root" && find . -mindepth 1 -print0 > "$unsorted"); then
    rm -f "$unsorted" "$manifest"
    return 1
  fi
  while IFS= read -r -d '' file; do files+=("$file"); done < "$unsorted"
  for ((i = 1; i < ${#files[@]}; i++)); do
    key="${files[$i]}"
    j=$((i - 1))
    while ((j >= 0)) && [[ "${files[$j]}" > "$key" ]]; do
      files[$((j + 1))]="${files[$j]}"
      j=$((j - 1))
    done
    files[$((j + 1))]="$key"
  done
  for file in "${files[@]+"${files[@]}"}"; do
    if [[ "$include_locks" != "true" && ( "$file" == ./.lock || "$file" == ./.lock/* ) ]]; then
      continue
    fi
    if [[ "$exclude_check_reports" == "true" && ( "$file" == ./check_reports || "$file" == ./check_reports/* ) ]]; then
      continue
    fi
    if [[ -n "$excluded_path" && "$root/${file#./}" == "$excluded_path" ]]; then
      continue
    fi
    full_path="$root/${file#./}"
    if [[ -L "$full_path" ]]; then
      rm -f "$unsorted" "$manifest"
      return 1
    fi
    if [[ -f "$full_path" ]]; then
      hash="$(_run_retry_digest_file "$full_path")" || { rm -f "$unsorted" "$manifest"; return 1; }
      entry_type="file:$hash"
    elif [[ -d "$full_path" ]]; then
      entry_type="directory"
    else
      rm -f "$unsorted" "$manifest"
      return 1
    fi
    printf '%s\0%s\0' "$entry_type" "$file" >> "$manifest"
  done
  result="$(_run_retry_digest_file "$manifest")" || {
    rm -f "$unsorted" "$manifest"
    return 1
  }
  rm -f "$unsorted" "$manifest"
  printf '%s\n' "$result"
}

_run_retry_lineage_hash() {
  _run_retry_tree_hash "$1" "" false true
}

_run_retry_ticket_digest() {
  local run_dir="$1"
  [[ -f "$run_dir/tickets.json" ]] || return 1
  _run_retry_digest_file "$run_dir/tickets.json"
}

_run_retry_adapter_import_result_matches() {
  local file="$1" expected_count="$2"

  [[ "$expected_count" =~ ^[0-9]+$ ]] || return 1
  [[ -f "$file" && ! -L "$file" ]] || return 1
  jq -se --argjson expected_count "$expected_count" '
    length == 1
    and (.[0] | type == "object")
    and .[0].ok == true
    and .[0].status == "imported"
    and (.[0].imported_count | type == "number" and . >= 0 and floor == .)
    and .[0].imported_count == $expected_count
  ' "$file" >/dev/null 2>&1
}

_run_retry_attempt_id_is_safe() {
  local attempt="$1"

  [[ -n "$attempt" && "$attempt" != "." && "$attempt" != ".." ]] || return 1
  [[ "$attempt" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]
}

_run_retry_apply_evidence_present() {
  local run_dir="$1" path attempt_entry=""

  for path in \
    "$run_dir/apply-attempt.json" \
    "$run_dir/apply-receipt.json" \
    "$run_dir/apply-reconciliation.json" \
    "$run_dir/adapter-request.json" \
    "$run_dir/adapter-output.json"; do
    [[ -e "$path" || -L "$path" ]] && return 0
  done
  [[ -L "$run_dir/apply-attempts" ]] && return 0
  if [[ -d "$run_dir/apply-attempts" ]]; then
    if ! attempt_entry="$(find "$run_dir/apply-attempts" -mindepth 1 -print -quit 2>/dev/null)"; then
      return 0
    fi
    [[ -n "$attempt_entry" ]] && return 0
  fi
  return 1
}

_run_retry_apply_request_matches() {
  local file="$1" run_dir="$2" attempt="$3" adapter="$4" digest="$5"
  local canonical_run expected_output ticket_snapshot snapshot_digest

  [[ -f "$file" && ! -L "$file" ]] || return 1
  _run_retry_attempt_id_is_safe "$attempt" || return 1
  canonical_run="$(cd -P -- "$run_dir" 2>/dev/null && pwd -P)" || return 1
  expected_output="${canonical_run}/apply-attempts/${attempt}/adapter-output.json"
  ticket_snapshot="${canonical_run}/apply-attempts/${attempt}/tickets.json"
  [[ -f "$ticket_snapshot" && ! -L "$ticket_snapshot" ]] || return 1
  snapshot_digest="$(_run_retry_digest_file "$ticket_snapshot")" || return 1
  [[ "$snapshot_digest" == "$digest" ]] || return 1
  jq -e \
    --arg run_id "$(basename "$canonical_run")" \
    --arg run_dir "$canonical_run" \
    --arg attempt "$attempt" \
    --arg adapter "$adapter" \
    --arg digest "$digest" \
    --arg output "$expected_output" \
    --slurpfile tickets "$ticket_snapshot" '
      type == "object"
      and .operation == "import_tickets"
      and .run_id == $run_id
      and .run_dir == $run_dir
      and .attempt_id == $attempt
      and .adapter == $adapter
      and .ticket_digest == $digest
      and .output_path == $output
      and (.tickets | type == "array")
      and .tickets == $tickets[0]
    ' "$file" >/dev/null 2>&1
}

_run_retry_apply_artifacts_match_identity() {
  local run_dir="$1" attempt="$2" adapter="$3" digest="$4"
  local attempts_root="$run_dir/apply-attempts"
  local attempt_dir="$attempts_root/$attempt"
  local ticket_snapshot="$attempt_dir/tickets.json"
  local nested_request="$attempt_dir/adapter-request.json"
  local nested_output="$attempt_dir/adapter-output.json"
  local canonical_request="$run_dir/adapter-request.json"
  local canonical_output="$run_dir/adapter-output.json"
  local child path listing

  _run_retry_attempt_id_is_safe "$attempt" || return 1

  for path in "$attempts_root" "$attempt_dir" "$ticket_snapshot" "$nested_request" "$nested_output" "$canonical_request" "$canonical_output"; do
    [[ ! -L "$path" ]] || return 1
  done

  if [[ -d "$attempts_root" ]]; then
    listing="$(mktemp)"
    if ! find "$attempts_root" -mindepth 1 -maxdepth 1 -print0 > "$listing" 2>/dev/null; then
      rm -f "$listing"
      return 1
    fi
    while IFS= read -r -d '' child; do
      if [[ "$child" != "$attempt_dir" ]]; then
        rm -f "$listing"
        return 1
      fi
    done < "$listing"
    rm -f "$listing"
  fi
  if [[ -d "$attempt_dir" ]]; then
    [[ -f "$ticket_snapshot" && -f "$nested_request" ]] || return 1
    listing="$(mktemp)"
    if ! find "$attempt_dir" -mindepth 1 -print0 > "$listing" 2>/dev/null; then
      rm -f "$listing"
      return 1
    fi
    while IFS= read -r -d '' path; do
      if [[ "$path" != "$ticket_snapshot" && "$path" != "$nested_request" && "$path" != "$nested_output" ]]; then
        rm -f "$listing"
        return 1
      fi
    done < "$listing"
    rm -f "$listing"
  fi

  if [[ -e "$nested_request" || -L "$nested_request" ]]; then
    _run_retry_apply_request_matches "$nested_request" "$run_dir" "$attempt" "$adapter" "$digest" || return 1
  fi
  if [[ -e "$canonical_request" || -L "$canonical_request" ]]; then
    _run_retry_apply_request_matches "$canonical_request" "$run_dir" "$attempt" "$adapter" "$digest" || return 1
    [[ -f "$nested_request" ]] && cmp -s "$canonical_request" "$nested_request" || return 1
  fi
  if [[ -e "$nested_output" || -L "$nested_output" ]]; then
    [[ -f "$nested_request" && -f "$nested_output" ]] || return 1
  fi
  if [[ -e "$canonical_output" || -L "$canonical_output" ]]; then
    [[ -f "$canonical_request" && -f "$nested_output" && -f "$canonical_output" ]] || return 1
    cmp -s "$canonical_output" "$nested_output" || return 1
  fi
  return 0
}

_run_retry_apply_reconciliation() {
  local run_dir="$1" expected_attempt="$2" expected_adapter="$3" expected_digest="$4"
  local file="$run_dir/apply-reconciliation.json" resolution=""
  _run_retry_attempt_id_is_safe "$expected_attempt" || return 1
  [[ -f "$file" ]] || return 1
  resolution="$(jq -er --arg attempt "$expected_attempt" --arg adapter "$expected_adapter" --arg digest "$expected_digest" '
    select(type == "object")
    | select(.attempt_id == $attempt and .adapter == $adapter and .ticket_digest == $digest)
    | .resolution
    | select(. == "confirmed_complete" or . == "confirmed_no_side_effects" or . == "partial")
  ' "$file" 2>/dev/null)" || return 1
  if [[ "$resolution" == "confirmed_complete" ]]; then
    _run_retry_confirmed_complete_reconciliation_matches \
      "$run_dir" "$expected_attempt" "$expected_adapter" "$expected_digest" || return 1
  fi
  printf '%s\n' "$resolution"
}

_run_retry_confirmed_complete_reconciliation_matches() {
  local run_dir="$1" attempt="$2" adapter="$3" digest="$4"
  local reconciliation="$run_dir/apply-reconciliation.json" tickets="$run_dir/tickets.json"

  [[ -f "$reconciliation" && ! -L "$reconciliation" && -f "$tickets" && ! -L "$tickets" ]] || return 1
  [[ "$(_run_retry_digest_file "$tickets")" == "$digest" ]] || return 1
  jq -ne \
    --arg attempt "$attempt" --arg adapter "$adapter" --arg digest "$digest" \
    --slurpfile reconciliation "$reconciliation" --slurpfile tickets "$tickets" '
      ($reconciliation | length) == 1 and ($tickets | length) == 1
      and ($reconciliation[0] | type == "object")
      and $reconciliation[0].attempt_id == $attempt
      and $reconciliation[0].adapter == $adapter
      and $reconciliation[0].ticket_digest == $digest
      and $reconciliation[0].resolution == "confirmed_complete"
      and ($reconciliation[0].completed_at | type == "string" and length > 0)
      and ($reconciliation[0].ticket_count | type == "number" and . >= 0 and floor == .)
      and $reconciliation[0].ticket_count == ($tickets[0] | length)
      and ($reconciliation[0].adapter_result | type == "object")
      and $reconciliation[0].adapter_result.ok == true
      and $reconciliation[0].adapter_result.status == "imported"
      and ($reconciliation[0].adapter_result.imported_count | type == "number" and . >= 0 and floor == .)
      and $reconciliation[0].adapter_result.imported_count == $reconciliation[0].ticket_count
      and ($reconciliation[0].verifier | type == "object")
      and ($reconciliation[0].verifier.method | type == "string" and length > 0)
      and ($reconciliation[0].verifier.verified_at | type == "string" and length > 0)
      and ($reconciliation[0].verifier.evidence | type == "string" and length > 0)
    ' >/dev/null 2>&1
}

_run_retry_confirmed_complete_metadata_matches() {
  local run_dir="$1" reconciliation="$run_dir/apply-reconciliation.json" meta="$run_dir/meta.json"

  jq -ne --slurpfile reconciliation "$reconciliation" --slurpfile meta "$meta" '
    ($reconciliation | length) == 1 and ($meta | length) == 1
    and $meta[0].apply.status == "completed"
    and $meta[0].apply.completed_at == $reconciliation[0].completed_at
    and $meta[0].apply.ticket_count == $reconciliation[0].ticket_count
    and $meta[0].apply.adapter_result == $reconciliation[0].adapter_result
    and $meta[0].apply.verifier == $reconciliation[0].verifier
    and $meta[0].apply.reconciliation_resolution == "confirmed_complete"
  ' >/dev/null 2>&1
}

_run_retry_receipt_completion_matches() {
  local run_dir="$1" attempt="$2" adapter="$3" digest="$4"
  local attempt_file="$run_dir/apply-attempt.json"
  local request="$run_dir/apply-attempts/$attempt/adapter-request.json"
  local tickets="$run_dir/apply-attempts/$attempt/tickets.json"
  local output="$run_dir/adapter-output.json"
  local receipt="$run_dir/apply-receipt.json"
  local meta="$run_dir/meta.json" file

  _run_retry_attempt_id_is_safe "$attempt" || return 1
  for file in "$attempt_file" "$request" "$tickets" "$output" "$receipt" "$meta"; do
    [[ -f "$file" && ! -L "$file" ]] || return 1
  done
  jq -ne \
    --arg attempt "$attempt" \
    --arg adapter "$adapter" \
    --arg digest "$digest" \
    --slurpfile attempt_file "$attempt_file" \
    --slurpfile request "$request" \
    --slurpfile tickets "$tickets" \
    --slurpfile output "$output" \
    --slurpfile receipt "$receipt" \
    --slurpfile meta "$meta" '
      ($attempt_file | length) == 1
      and ($request | length) == 1
      and ($tickets | length) == 1
      and ($output | length) == 1
      and ($receipt | length) == 1
      and ($meta | length) == 1
      and ($request[0] | type == "object")
      and $request[0].operation == "import_tickets"
      and ($request[0].tickets | type == "array")
      and ($tickets[0] | type == "array")
      and $request[0].tickets == $tickets[0]
      and ($meta[0] | type == "object")
      and ($meta[0].status == "apply_started" or $meta[0].status == "adapter_apply_complete" or $meta[0].status == "pipeline_complete")
      and ($meta[0].apply | type == "object")
      and ($meta[0].apply.status == "started" or $meta[0].apply.status == "completed")
      and $meta[0].apply.attempt_id == $attempt
      and $meta[0].apply.adapter == $adapter
      and $meta[0].apply.ticket_digest == $digest
      and ($meta[0].apply.started_at | type == "string" and length > 0)
      and ($receipt[0] | type == "object")
      and $receipt[0].status == "completed"
      and $receipt[0].attempt_id == $attempt
      and $receipt[0].adapter == $adapter
      and $receipt[0].ticket_digest == $digest
      and ($receipt[0].started_at | type == "string" and length > 0)
      and ($receipt[0].completed_at | type == "string" and length > 0)
      and $meta[0].apply.started_at == $receipt[0].started_at
      and ($receipt[0].ticket_count | type == "number" and . >= 0 and floor == .)
      and $receipt[0].ticket_count == ($request[0].tickets | length)
      and ($output[0] | type == "object")
      and $output[0].ok == true
      and $output[0].status == "imported"
      and ($output[0].imported_count | type == "number" and . >= 0 and floor == .)
      and $output[0].imported_count == $receipt[0].ticket_count
      and $receipt[0].adapter_result == $output[0]
      and (
        $meta[0].apply.status == "started"
        or (
          ($meta[0].apply.completed_at | type == "string" and length > 0)
          and $meta[0].apply.completed_at == $receipt[0].completed_at
          and ($meta[0].apply.ticket_count | type == "number" and . >= 0 and floor == .)
          and $meta[0].apply.ticket_count == $receipt[0].ticket_count
          and $meta[0].apply.adapter_result == $output[0]
        )
      )
      and (
        (
          (($receipt[0] | has("inherited_from_run")) | not)
          and (($meta[0].apply | has("inherited_from_run")) | not)
          and (($request[0] | has("inherited_from_run")) | not)
          and (($attempt_file[0] | has("inherited_from_run")) | not)
        )
        or (
          ($receipt[0].inherited_from_run | type == "string" and length > 0)
          and ($receipt[0].inherited_at | type == "string" and length > 0)
          and ($receipt[0].origin_run_id | type == "string" and length > 0)
          and $receipt[0].origin_attempt_id == $attempt
          and $receipt[0].origin_evidence_type == "receipt"
          and ($receipt[0].inheritance_chain | type == "array" and length > 0)
          and $receipt[0].inheritance_chain[-1] == $receipt[0].inherited_from_run
          and $meta[0].apply.inherited_from_run == $receipt[0].inherited_from_run
          and $meta[0].apply.inherited_at == $receipt[0].inherited_at
          and $meta[0].apply.origin_run_id == $receipt[0].origin_run_id
          and $meta[0].apply.origin_attempt_id == $receipt[0].origin_attempt_id
          and $meta[0].apply.origin_evidence_type == $receipt[0].origin_evidence_type
          and $meta[0].apply.inheritance_chain == $receipt[0].inheritance_chain
          and $request[0].inherited_from_run == $receipt[0].inherited_from_run
          and $request[0].inherited_at == $receipt[0].inherited_at
          and $request[0].origin_run_id == $receipt[0].origin_run_id
          and $request[0].origin_attempt_id == $receipt[0].origin_attempt_id
          and $request[0].inheritance_chain == $receipt[0].inheritance_chain
          and $attempt_file[0].inherited_from_run == $receipt[0].inherited_from_run
          and $attempt_file[0].inherited_at == $receipt[0].inherited_at
          and $attempt_file[0].origin_run_id == $receipt[0].origin_run_id
          and $attempt_file[0].origin_attempt_id == $receipt[0].origin_attempt_id
          and $attempt_file[0].inheritance_chain == $receipt[0].inheritance_chain
        )
      )
    ' >/dev/null 2>&1
}

_run_retry_reconciliation_inheritance_matches() {
  local run_dir="$1" reconciliation="$run_dir/apply-reconciliation.json" meta="$run_dir/meta.json"

  [[ -f "$reconciliation" && ! -L "$reconciliation" && -f "$meta" && ! -L "$meta" ]] || return 1
  jq -ne --slurpfile reconciliation "$reconciliation" --slurpfile meta "$meta" '
    ($reconciliation | length) == 1
    and ($meta | length) == 1
    and (
      (
        (($reconciliation[0] | has("inherited_from_run")) | not)
        and (($meta[0].apply | has("inherited_from_run")) | not)
      )
      or (
        ($reconciliation[0].inherited_from_run | type == "string" and length > 0)
        and ($reconciliation[0].inherited_at | type == "string" and length > 0)
        and ($reconciliation[0].origin_run_id | type == "string" and length > 0)
        and $reconciliation[0].origin_attempt_id == $meta[0].apply.attempt_id
        and $reconciliation[0].origin_evidence_type == "reconciliation"
        and ($reconciliation[0].inheritance_chain | type == "array" and length > 0)
        and $reconciliation[0].inheritance_chain[-1] == $reconciliation[0].inherited_from_run
        and $meta[0].apply.inherited_from_run == $reconciliation[0].inherited_from_run
        and $meta[0].apply.inherited_at == $reconciliation[0].inherited_at
        and $meta[0].apply.origin_run_id == $reconciliation[0].origin_run_id
        and $meta[0].apply.origin_attempt_id == $reconciliation[0].origin_attempt_id
        and $meta[0].apply.origin_evidence_type == $reconciliation[0].origin_evidence_type
        and $meta[0].apply.inheritance_chain == $reconciliation[0].inheritance_chain
      )
    )
  ' >/dev/null 2>&1
}

# Prints not_started, completed, ambiguous, or partial. Every present apply
# evidence artifact must match the metadata identity before resolution is used.
_run_retry_classify_apply() {
  local run_dir="$1"
  local meta="$run_dir/meta.json"
  local attempt_file="$run_dir/apply-attempt.json"
  local receipt="$run_dir/apply-receipt.json"
  local reconciliation="$run_dir/apply-reconciliation.json"
  local current_digest="" original_digest="" attempt="" adapter="" resolution="" meta_apply_status="" identity_file=""
  local evidence_present=0
  [[ -f "$run_dir/tickets.json" ]] && current_digest="$(_run_retry_ticket_digest "$run_dir")"

  if [[ -f "$meta" ]] && jq -e 'type == "object" and .apply != null' "$meta" >/dev/null 2>&1; then
    evidence_present=1
  elif _run_retry_apply_evidence_present "$run_dir"; then
    evidence_present=1
  fi

  if ! [[ -f "$meta" ]] || ! jq -e 'type == "object" and (.apply | type == "object")' "$meta" >/dev/null 2>&1; then
    [[ "$evidence_present" -eq 1 ]] && printf 'ambiguous\n' || printf 'not_started\n'
    return 0
  fi

  attempt="$(_jq_text '.apply.attempt_id // empty' "$meta" 2>/dev/null || true)"
  adapter="$(_jq_text '.apply.adapter // empty' "$meta" 2>/dev/null || true)"
  original_digest="$(_jq_text '.apply.ticket_digest // empty' "$meta" 2>/dev/null || true)"
  meta_apply_status="$(_jq_text '.apply.status // empty' "$meta" 2>/dev/null || true)"
  [[ -n "$attempt" && -n "$adapter" && -n "$original_digest" ]] || { printf 'ambiguous\n'; return 0; }
  _run_retry_attempt_id_is_safe "$attempt" || { printf 'ambiguous\n'; return 0; }
  [[ "$adapter" =~ ^[a-z0-9]+([_-][a-z0-9]+)*$ ]] || { printf 'ambiguous\n'; return 0; }

  _run_retry_apply_artifacts_match_identity "$run_dir" "$attempt" "$adapter" "$original_digest" || {
    printf 'ambiguous\n'
    return 0
  }

  for identity_file in "$attempt_file" "$receipt" "$reconciliation"; do
    if [[ -f "$identity_file" ]] && ! jq -e --arg attempt "$attempt" --arg adapter "$adapter" --arg digest "$original_digest" '
      type == "object"
      and .attempt_id == $attempt
      and .adapter == $adapter
      and .ticket_digest == $digest
    ' "$identity_file" >/dev/null 2>&1; then
      printf 'ambiguous\n'
      return 0
    fi
  done
  if [[ -f "$attempt_file" ]] && ! jq -e \
    --arg request "$(cd -P -- "$run_dir" && pwd -P)/apply-attempts/${attempt}/adapter-request.json" \
    --arg result "$(cd -P -- "$run_dir" && pwd -P)/apply-attempts/${attempt}/adapter-output.json" '
      ((has("request_file") | not) or .request_file == $request)
      and ((has("result_file") | not) or .result_file == $result)
    ' "$attempt_file" >/dev/null 2>&1; then
    printf 'ambiguous\n'
    return 0
  fi

  resolution="$(_run_retry_apply_reconciliation "$run_dir" "$attempt" "$adapter" "$original_digest" 2>/dev/null || true)"
  if [[ -f "$reconciliation" && -z "$resolution" ]]; then
    printf 'ambiguous\n'
    return 0
  fi
  if [[ -f "$reconciliation" ]] && ! _run_retry_reconciliation_inheritance_matches "$run_dir"; then
    printf 'ambiguous\n'
    return 0
  fi
  if [[ "$resolution" == "confirmed_complete" && "$meta_apply_status" == "completed" ]] &&
      ! _run_retry_confirmed_complete_metadata_matches "$run_dir"; then
    printf 'ambiguous\n'
    return 0
  fi

  if [[ -f "$receipt" ]]; then
    if ! _run_retry_receipt_completion_matches "$run_dir" "$attempt" "$adapter" "$original_digest"; then
      printf 'ambiguous\n'
      return 0
    fi
    if [[ -z "$current_digest" || "$current_digest" != "$original_digest" ]]; then
      printf 'ambiguous\n'
      return 0
    fi
    if [[ -z "$resolution" ]]; then
      printf 'completed\n'
      return 0
    fi
  fi

  case "$resolution" in
    confirmed_complete)
      [[ -n "$current_digest" && "$current_digest" == "$original_digest" ]] && printf 'completed\n' || printf 'ambiguous\n' ;;
    confirmed_no_side_effects)
      [[ "$meta_apply_status" == "completed" ]] && printf 'ambiguous\n' || printf 'not_started\n' ;;
    partial)
      [[ "$meta_apply_status" == "completed" ]] && printf 'ambiguous\n' || printf 'partial\n' ;;
    *) printf 'ambiguous\n' ;;
  esac
}

_run_retry_require_path_within_run() {
  local run_dir="$1" path="$2"
  local run_real parent_real path_parent

  run_real="$(cd -P -- "$run_dir" 2>/dev/null && pwd -P)" || return 1
  path_parent="$(dirname "$path")"
  parent_real="$(cd -P -- "$path_parent" 2>/dev/null && pwd -P)" || return 1
  [[ "$parent_real" == "$run_real" || "$parent_real" == "$run_real/"* ]]
}

_run_retry_validate_selected_run_paths() {
  local run_dir="$1" runs_real run_real

  _run_retry_validate_runs_root
  ! _run_retry_path_is_link "$run_dir" || _error "Selected run must not be a symlink: $run_dir"
  runs_real="$(cd -P -- "$RUNS_DIR" 2>/dev/null && pwd -P)" || _error "Project runs are unavailable: $RUNS_DIR"
  run_real="$(cd -P -- "$run_dir" 2>/dev/null && pwd -P)" || _error "Selected run is unavailable: $run_dir"
  [[ "$run_real" == "$runs_real/$(basename "$run_dir")" ]] || _error "Selected run resolves outside the project runs root: $run_real"
  if ! _run_retry_validate_tree_no_links "$run_dir" >/dev/null; then
    _error "Selected run contains a symbolic link or cannot be traversed safely"
  fi
}

_run_retry_archive_no_side_effects_attempt() {
  local run_dir="$1" reconciliation
  local attempt adapter digest resolution history_root history_dir source destination name
  local attempt_source attempt_destination attempt_temp marker marker_temp
  local had_apply_attempt=false had_attempt_dir=false

  reconciliation="$run_dir/apply-reconciliation.json"

  [[ -f "$reconciliation" && ! -L "$reconciliation" ]] || return 0
  attempt="$(_jq_text '.apply.attempt_id // empty' "$run_dir/meta.json" 2>/dev/null || true)"
  adapter="$(_jq_text '.apply.adapter // empty' "$run_dir/meta.json" 2>/dev/null || true)"
  digest="$(_jq_text '.apply.ticket_digest // empty' "$run_dir/meta.json" 2>/dev/null || true)"
  _run_retry_attempt_id_is_safe "$attempt" || _error "Apply attempt id is not a safe path component"
  resolution="$(_run_retry_apply_reconciliation "$run_dir" "$attempt" "$adapter" "$digest" 2>/dev/null || true)"
  [[ "$resolution" == "confirmed_no_side_effects" ]] || return 0

  _run_retry_validate_selected_run_paths "$run_dir"
  history_root="$run_dir/apply-history"
  history_dir="$history_root/$attempt"
  [[ ! -e "$history_root" || -d "$history_root" ]] || _error "Apply history path is not a directory: $history_root"
  [[ ! -L "$history_root" && ! -L "$history_dir" ]] || _error "Apply history destination is unsafe for attempt $attempt"
  mkdir -p "$history_root"
  _run_retry_require_path_within_run "$run_dir" "$history_dir" || _error "Apply history destination resolves outside run $run_dir"
  mkdir -p "$history_dir"

  for name in apply-attempt.json apply-reconciliation.json adapter-request.json adapter-output.json; do
    source="$run_dir/$name"
    destination="$history_dir/$name"
    [[ -e "$source" ]] || continue
    if [[ -e "$destination" ]]; then
      cmp -s "$source" "$destination" || _error "Apply history conflicts with active $name for attempt $attempt"
      continue
    fi
    rm -f "$destination.tmp"
    cp "$source" "$destination.tmp"
    mv "$destination.tmp" "$destination"
  done

  attempt_source="$run_dir/apply-attempts/$attempt"
  attempt_destination="$history_dir/attempt"
  attempt_temp="$history_dir/.attempt.tmp"
  if [[ -d "$attempt_source" ]]; then
    had_attempt_dir=true
    if [[ -d "$attempt_destination" ]]; then
      [[ "$(_run_retry_tree_hash "$attempt_source")" == "$(_run_retry_tree_hash "$attempt_destination")" ]] ||
        _error "Apply history conflicts with active attempt artifacts for attempt $attempt"
    else
      rm -rf "$attempt_temp"
      mkdir "$attempt_temp"
      cp -R "$attempt_source/." "$attempt_temp/"
      _run_retry_validate_tree_no_links "$attempt_temp" >/dev/null || _error "Apply attempt archive contains an unsafe path"
      mv "$attempt_temp" "$attempt_destination"
    fi
  fi

  [[ -f "$run_dir/apply-attempt.json" ]] && had_apply_attempt=true
  marker="$history_dir/replacement.json"
  marker_temp="$history_dir/.replacement.tmp"
  if [[ -f "$marker" ]]; then
    jq -e \
      --arg attempt "$attempt" \
      --arg adapter "$adapter" \
      --arg digest "$digest" '
        type == "object"
        and .status == "archived_before_replacement"
        and .attempt_id == $attempt
        and .adapter == $adapter
        and .ticket_digest == $digest
      ' "$marker" >/dev/null 2>&1 || _error "Apply replacement archive marker is invalid for attempt $attempt"
  else
    jq -n \
      --arg attempt "$attempt" \
      --arg adapter "$adapter" \
      --arg digest "$digest" \
      --argjson had_apply_attempt "$had_apply_attempt" \
      --argjson had_attempt_dir "$had_attempt_dir" \
      '{status:"archived_before_replacement",attempt_id:$attempt,adapter:$adapter,ticket_digest:$digest,had_apply_attempt:$had_apply_attempt,had_attempt_dir:$had_attempt_dir}' \
      > "$marker_temp"
    mv "$marker_temp" "$marker"
  fi

  # Once the archive marker exists, recovery can restore this replayable state
  # until apply atomically publishes the replacement attempt boundary.
  rm -f \
    "$run_dir/apply-attempt.json" \
    "$run_dir/apply-reconciliation.json" \
    "$run_dir/adapter-request.json" \
    "$run_dir/adapter-output.json"
  if [[ -d "$attempt_source" ]]; then
    rm -rf "$attempt_source"
    rmdir "$run_dir/apply-attempts" 2>/dev/null || true
  fi
}

_run_retry_recover_no_side_effects_attempt() {
  local run_dir="$1" meta
  local attempt adapter digest history_dir marker canonical_attempt boundary_temp name source destination
  local had_apply_attempt

  meta="$run_dir/meta.json"

  [[ -f "$meta" && ! -L "$meta" ]] || return 0
  attempt="$(_jq_text '.apply.attempt_id // empty' "$meta" 2>/dev/null || true)"
  adapter="$(_jq_text '.apply.adapter // empty' "$meta" 2>/dev/null || true)"
  digest="$(_jq_text '.apply.ticket_digest // empty' "$meta" 2>/dev/null || true)"
  _run_retry_attempt_id_is_safe "$attempt" || return 0
  history_dir="$run_dir/apply-history/$attempt"
  marker="$history_dir/replacement.json"
  [[ -f "$marker" && ! -L "$marker" ]] || return 0
  jq -e \
    --arg attempt "$attempt" \
    --arg adapter "$adapter" \
    --arg digest "$digest" '
      type == "object"
      and .status == "archived_before_replacement"
      and .attempt_id == $attempt
      and .adapter == $adapter
      and .ticket_digest == $digest
      and (.had_apply_attempt | type == "boolean")
      and (.had_attempt_dir | type == "boolean")
    ' "$marker" >/dev/null 2>&1 || _error "Apply replacement archive marker is invalid for attempt $attempt"
  _run_retry_apply_reconciliation "$history_dir" "$attempt" "$adapter" "$digest" >/dev/null 2>&1 ||
    _error "Apply replacement archive is missing confirmed-no-side-effects evidence for attempt $attempt"

  canonical_attempt="$run_dir/apply-attempt.json"
  had_apply_attempt="$(_jq_text '.had_apply_attempt' "$marker")"
  if [[ -e "$canonical_attempt" || -L "$canonical_attempt" ]]; then
    if [[ "$had_apply_attempt" == "true" && -f "$history_dir/apply-attempt.json" ]] &&
      cmp -s "$canonical_attempt" "$history_dir/apply-attempt.json"; then
      return 0
    fi
    # A different canonical attempt is the durable replacement boundary. Leave
    # it untouched so normal classification fails closed if metadata is partial.
    return 0
  fi

  _run_retry_validate_selected_run_paths "$run_dir"
  for boundary_temp in "$run_dir"/.apply-attempt.*.tmp; do
    [[ -e "$boundary_temp" || -L "$boundary_temp" ]] || continue
    [[ -f "$boundary_temp" && ! -L "$boundary_temp" ]] ||
      _error "Apply replacement boundary temp path is unsafe during recovery"
    rm -f "$boundary_temp"
  done
  if [[ -e "$run_dir/apply-attempts" || -L "$run_dir/apply-attempts" ]]; then
    [[ -d "$run_dir/apply-attempts" && ! -L "$run_dir/apply-attempts" ]] ||
      _error "Apply replacement attempt path is unsafe during recovery"
    rm -rf "$run_dir/apply-attempts"
  fi

  for name in apply-attempt.json apply-reconciliation.json adapter-request.json adapter-output.json; do
    source="$history_dir/$name"
    destination="$run_dir/$name"
    if [[ -f "$source" ]]; then
      if [[ -e "$destination" || -L "$destination" ]]; then
        [[ -f "$destination" && ! -L "$destination" ]] && cmp -s "$source" "$destination" ||
          _error "Apply replacement recovery found conflicting $name"
      else
        cp "$source" "$destination.tmp"
        mv "$destination.tmp" "$destination"
      fi
    elif [[ -e "$destination" || -L "$destination" ]]; then
      _error "Apply replacement recovery found unexpected $name"
    fi
  done

  if [[ "$(_jq_text '.had_attempt_dir' "$marker")" == "true" ]]; then
    [[ -d "$history_dir/attempt" && ! -L "$history_dir/attempt" ]] ||
      _error "Apply replacement archive is missing attempt artifacts for attempt $attempt"
    mkdir -p "$run_dir/apply-attempts"
    cp -R "$history_dir/attempt" "$run_dir/apply-attempts/$attempt"
  fi
  _run_retry_validate_selected_run_paths "$run_dir"
}

_run_retry_reconcile_completed_apply_metadata() {
  local run_dir="$1"
  local final_status="${2:-adapter_apply_complete}"
  local meta="$run_dir/meta.json"
  local attempt="" adapter="" digest="" resolution="" tmp=""
  local receipt="$run_dir/apply-receipt.json"

  [[ -f "$meta" ]] || return 1
  [[ "$(_run_retry_classify_apply "$run_dir")" == "completed" ]] || return 1
  jq -e --arg status "$final_status" '
    .apply.status == "completed" and .status == $status
  ' "$meta" >/dev/null 2>&1 && return 0

  attempt="$(_jq_text '.apply.attempt_id // empty' "$meta" 2>/dev/null || true)"
  adapter="$(_jq_text '.apply.adapter // empty' "$meta" 2>/dev/null || true)"
  digest="$(_jq_text '.apply.ticket_digest // empty' "$meta" 2>/dev/null || true)"
  [[ -n "$attempt" && -n "$adapter" && -n "$digest" ]] || return 1
  _run_retry_attempt_id_is_safe "$attempt" || return 1

  tmp="$(mktemp)"
  if [[ -f "$receipt" && ! -L "$receipt" ]]; then
    jq --arg status "$final_status" --slurpfile receipt "$receipt" '
      .status = $status
      | .adapter = $receipt[0].adapter
      | .apply = ($receipt[0] + {timestamp: $receipt[0].completed_at})
    ' "$meta" > "$tmp" || { rm -f "$tmp"; return 1; }
    mv "$tmp" "$meta"
    return 0
  fi

  resolution="$(_run_retry_apply_reconciliation "$run_dir" "$attempt" "$adapter" "$digest" 2>/dev/null || true)"
  [[ "$resolution" == "confirmed_complete" ]] || { rm -f "$tmp"; return 1; }
  jq --slurpfile reconciliation "$run_dir/apply-reconciliation.json" --arg status "$final_status" '
    .status = $status
    | .apply = (.apply + {
      status: "completed",
      completed_at: $reconciliation[0].completed_at,
      timestamp: $reconciliation[0].completed_at,
      ticket_count: $reconciliation[0].ticket_count,
      adapter_result: $reconciliation[0].adapter_result,
      verifier: $reconciliation[0].verifier,
      reconciled: true,
      reconciliation_resolution: "confirmed_complete"
    })
  ' "$meta" > "$tmp" || { rm -f "$tmp"; return 1; }

  mv "$tmp" "$meta"
}

_run_retry_scan_valid() {
  local d="$1"
  [[ -s "$d/project_context.md" && -f "$d/scan_metadata.json" ]] &&
    jq -e '
      type == "object" and (.classification | type == "string" and length > 0)
      and (.evidence | type == "array") and (.key_files | type == "array")
      and (.missing_foundations | type == "array") and (.constraints | type == "array")
      and (.verification_commands | type == "array")
    ' "$d/scan_metadata.json" >/dev/null 2>&1
}

_run_retry_assessment_present() {
  local file="$1/development_plan.md" status question_total parsed_total
  [[ -s "$file" ]] || return 1
  grep -q '^# Development Plan$' "$file" || return 1
  status="$(_assessment_status "$file")"
  case "$status" in validated|questions_generated|assessment_budget_reached|assessment_needs_decision|assessment_not_ready) ;; *) return 1 ;; esac
  question_total="$(_question_total "$file")"
  parsed_total="$(_assessment_questions_json "$file" 2>/dev/null | jq 'length' 2>/dev/null || printf -1)"
  [[ "$parsed_total" -eq "$question_total" ]]
}

_run_retry_assessment_complete() {
  local d="$1"
  _run_retry_assessment_present "$d" && _assessment_is_delegatable "$d/development_plan.md" &&
    _delivery_target_is_validated "$d/delivery-target.json"
}

_run_retry_delegate_valid() {
  local d="$1" value=""
  [[ -f "$d/disciplines.json" ]] || return 1
  value="$(cat "$d/disciplines.json")"
  jq -e 'type == "array" and length > 0' "$d/disciplines.json" >/dev/null 2>&1 &&
    _disciplines_validate_json "$value"
}

_run_retry_slice_prefix_json() {
  local d="$1" discipline group group_flags result='[]'
  [[ -f "$d/slices.json" && -f "$d/slice-flags.json" ]] || { printf '[]\n'; return; }
  if [[ -f "$d/slice-graph.json" || -f "$d/slice-candidates.json" ]]; then
    _slices_graph_artifacts_valid "$d" || { printf '[]\n'; return; }
    cat "$d/slices.json"
    return
  fi
  while IFS= read -r discipline; do
    group="$(jq -c --arg discipline "$discipline" '[.[] | select(.discipline == $discipline)]' "$d/slices.json" 2>/dev/null)" || break
    [[ "$(printf '%s' "$group" | jq 'length')" -gt 0 ]] || break
    _slices_validate_json "$group" || break
    group_flags="$(_run_retry_grouped_flags_for_slices "$d/slice-flags.json" "$group")" || break
    result="$(jq -cn --argjson existing "$result" --argjson group "$group" '$existing + $group')"
  done < <(_jq_text '.[].discipline' "$d/disciplines.json")
  printf '%s\n' "$result"
}

_run_retry_grouped_flags_for_slices() {
  local flags_file="$1" slices_json="$2" exact="${3:-0}" selected issues slices_file
  [[ -f "$flags_file" ]] || return 1
  if [[ "$exact" == 1 ]] && [[ "$(jq 'length' "$flags_file" 2>/dev/null)" -ne "$(jq 'length' <<< "$slices_json" 2>/dev/null)" ]]; then
    return 1
  fi
  slices_file=$(mktemp) || return 1
  printf '%s\n' "$slices_json" > "$slices_file"
  selected="$(jq -c --slurpfile slices "$slices_file" '
    [ $slices[0][] as $slice
      | [ .[] | select(.discipline == $slice.discipline and .slice == $slice.slice) ]
      | if length == 1 then .[0] else error("group identity mismatch") end
    ]
  ' "$flags_file" 2>/dev/null)" || { rm -f "$slices_file"; return 1; }
  rm -f "$slices_file"
  issues="$(_grouped_flags_contract_issues "$selected")"
  [[ -z "$issues" ]] || return 1
  printf '%s\n' "$selected"
}

_run_retry_ticket_prefix() {
  local d="$1" output="$2" sources_output="$3"
  local slice source source_matches ticket ticket_matches ticket_id expected_id=1 candidate flags
  local ticket_file source_file flags_file candidate_file source_candidate_file candidate_flags_file next_flags_file

  printf '[]\n' > "$output"
  printf '[]\n' > "$sources_output"
  candidate_flags_file=$(mktemp) || return 1
  printf '[]\n' > "$candidate_flags_file"

  while IFS= read -r slice; do
    source_matches="$(jq -c --arg slice_id "$(_jq_text '.slice_id // empty' <<< "$slice")" --arg discipline "$(_jq_text '.discipline' <<< "$slice")" --arg slice "$(_jq_text '.slice' <<< "$slice")" \
      '[.[] | select(if ($slice_id | length) > 0 then .slice_id == $slice_id else .discipline == $discipline and .slice == $slice end)]' "$d/ticket-sources.json" 2>/dev/null)" || break
    [[ "$(printf '%s' "$source_matches" | jq 'length')" -eq 1 ]] || break
    source="$(_jq_text '.[0]' <<< "$source_matches")"
    ticket_id="$(_jq_text '.id // empty' <<< "$source")"
    [[ "$ticket_id" =~ ^[0-9]+$ && "$ticket_id" -eq "$expected_id" ]] || break
    ticket_matches="$(jq -c --argjson id "$ticket_id" '[.[] | select(.id == $id)]' "$d/unapproved_tickets.json" 2>/dev/null)" || break
    [[ "$(printf '%s' "$ticket_matches" | jq 'length')" -eq 1 ]] || break
    ticket="$(_jq_text '.[0]' <<< "$ticket_matches")"
    _tickets_validate_shape "[$ticket]" || break
    jq -e --argjson id "$ticket_id" --arg discipline "$(_jq_text '.discipline' <<< "$slice")" --arg slice_name "$(_jq_text '.slice' <<< "$slice")" '
      .id == $id and .disciplines == [$discipline]
    ' <<< "$ticket" >/dev/null 2>&1 || break
    jq -e --argjson id "$ticket_id" --arg slice_id "$(_jq_text '.slice_id // empty' <<< "$slice")" --arg discipline "$(_jq_text '.discipline' <<< "$slice")" --arg slice_name "$(_jq_text '.slice' <<< "$slice")" '
      . == ({id:$id,discipline:$discipline,slice:$slice_name} + if ($slice_id | length) > 0 then {slice_id:$slice_id} else {} end)
    ' <<< "$source" >/dev/null 2>&1 || break

    ticket_file=$(mktemp) || break
    source_file=$(mktemp) || { rm -f "$ticket_file"; break; }
    flags_file=$(mktemp) || { rm -f "$ticket_file" "$source_file"; break; }
    candidate_file=$(mktemp) || { rm -f "$ticket_file" "$source_file" "$flags_file"; break; }
    source_candidate_file=$(mktemp) || { rm -f "$ticket_file" "$source_file" "$flags_file" "$candidate_file"; break; }
    next_flags_file=$(mktemp) || { rm -f "$ticket_file" "$source_file" "$flags_file" "$candidate_file" "$source_candidate_file"; break; }
    printf '%s\n' "$ticket" > "$ticket_file"
    printf '%s\n' "$source" > "$source_file"
    jq -c --slurpfile next "$ticket_file" '. + [$next[0]]' "$output" > "$candidate_file" || {
      rm -f "$ticket_file" "$source_file" "$flags_file" "$candidate_file" "$source_candidate_file" "$next_flags_file"
      break
    }
    candidate=$(cat "$candidate_file")
    _tickets_dependencies_are_valid "$candidate" || break
    _tickets_ids_are_sequential "$candidate" 1 || break
    flags="$(_run_retry_grouped_flags_for_slices "$d/ticket-flags.json" "[$slice]")" || break
    printf '%s\n' "$flags" > "$flags_file"
    jq -c --slurpfile next "$flags_file" '. + $next[0]' "$candidate_flags_file" > "$next_flags_file" || break
    jq -e --argjson max_id "$ticket_id" 'all(.[]; all(.flags[]?.ticket_ids[]?; . >= 1 and . <= $max_id))' "$next_flags_file" >/dev/null 2>&1 || break
    jq -c --slurpfile next "$source_file" '. + [$next[0]]' "$sources_output" > "$source_candidate_file" || break

    mv "$candidate_file" "$output"
    mv "$source_candidate_file" "$sources_output"
    mv "$next_flags_file" "$candidate_flags_file"
    rm -f "$ticket_file" "$source_file" "$flags_file"
    expected_id=$((expected_id + 1))
  done < <(jq -c '.[]' "$d/slices.json")
  rm -f "${ticket_file:-}" "${source_file:-}" "${flags_file:-}" "${candidate_file:-}" "${source_candidate_file:-}" "${next_flags_file:-}" "$candidate_flags_file"
}

_run_retry_slice_complete() {
  local d="$1" expected actual
  _slices_graph_artifacts_valid "$d" || return 1
  _run_retry_grouped_flags_for_slices "$d/slice-flags.json" "$(cat "$d/slices.json")" 1 >/dev/null || return 1
  expected="$(jq 'length' "$d/disciplines.json" 2>/dev/null || printf 0)"
  actual="$(_run_retry_slice_prefix_json "$d" | jq '[.[].discipline] | unique | length')"
  [[ "$expected" -gt 0 && "$actual" -eq "$expected" ]]
}

_run_retry_ticket_complete() {
  local d="$1" temp count expected
  [[ -f "$d/unapproved_tickets.json" && -f "$d/ticket-sources.json" && -f "$d/ticket-flags.json" ]] || return 1
  _run_retry_grouped_flags_for_slices "$d/ticket-flags.json" "$(cat "$d/slices.json")" 1 >/dev/null || return 1
  temp="$(mktemp)"
  _run_retry_ticket_prefix "$d" "$temp" "${temp}.sources"
  count="$(jq 'length' "$temp")"
  expected="$(jq 'length' "$d/slices.json")"
  rm -f "$temp" "${temp}.sources"
  [[ "$expected" -gt 0 && "$count" -eq "$expected" ]] &&
    [[ "$(jq 'length' "$d/unapproved_tickets.json")" -eq "$expected" ]] &&
    [[ "$(jq 'length' "$d/ticket-sources.json")" -eq "$expected" ]]
}

_run_retry_realign_valid() {
  [[ -f "$1/tickets.json" ]] && jq -e 'type == "array" and length > 0' "$1/tickets.json" >/dev/null 2>&1 &&
    _tickets_validate_shape "$(cat "$1/tickets.json")" &&
    _tickets_dependencies_are_valid "$(cat "$1/tickets.json")" &&
    _tickets_ids_are_sequential "$(cat "$1/tickets.json")" 1
}

_run_retry_meta_stage_complete() {
  local d="$1" stage="$2" status
  [[ -f "$d/meta.json" ]] || return 1
  status="$(_jq_text '.status // empty' "$d/meta.json" 2>/dev/null || true)"
  case "$stage:$status" in
    scan:scan_complete|scan:questions_generated|scan:assessment_*|scan:assess_failed|scan:validated|scan:delegate_failed|scan:delegation_failed|scan:delegation_complete|scan:slice_failed|scan:slice_complete|scan:ticket_failed|scan:ticket_complete|scan:realign_failed|scan:realign_complete|scan:apply_failed|scan:adapter_apply_complete|scan:pipeline_complete) return 0 ;;
    assess:validated|assess:delegate_failed|assess:delegation_failed|assess:delegation_complete|assess:slice_failed|assess:slice_complete|assess:ticket_failed|assess:ticket_complete|assess:realign_failed|assess:realign_complete|assess:apply_failed|assess:adapter_apply_complete|assess:pipeline_complete) return 0 ;;
    delegate:delegation_complete|delegate:slice_failed|delegate:slice_complete|delegate:ticket_failed|delegate:ticket_complete|delegate:realign_failed|delegate:realign_complete|delegate:apply_failed|delegate:adapter_apply_complete|delegate:pipeline_complete) return 0 ;;
    slice:slice_complete|slice:ticket_failed|slice:ticket_complete|slice:realign_failed|slice:realign_complete|slice:apply_failed|slice:adapter_apply_complete|slice:pipeline_complete) return 0 ;;
    ticket:ticket_complete|ticket:realign_failed|ticket:realign_complete|ticket:apply_failed|ticket:adapter_apply_complete|ticket:pipeline_complete) return 0 ;;
    realign:realign_complete|realign:apply_failed|realign:adapter_apply_complete|realign:pipeline_complete) return 0 ;;
    apply:adapter_apply_complete|apply:pipeline_complete) return 0 ;;
  esac
  return 1
}

_run_retry_first_incomplete_stage() {
  local d="$1" require_meta="${2:-0}" apply_state meta_status
  apply_state="$(_run_retry_classify_apply "$d")"
  case "$apply_state" in
    ambiguous|partial) printf 'retry_blocked_partial_apply\n'; return ;;
  esac
  if [[ "$require_meta" == "1" && -f "$d/meta.json" ]]; then
    meta_status="$(_jq_text '.status // empty' "$d/meta.json" 2>/dev/null || true)"
    if [[ "$meta_status" == "apply_started" ]]; then
      _run_retry_first_incomplete_stage "$d" 0
      return
    fi
  fi
  _run_retry_scan_valid "$d" && { [[ "$require_meta" != 1 ]] || _run_retry_meta_stage_complete "$d" scan; } || { printf 'scan\n'; return; }
  _run_retry_assessment_complete "$d" && { [[ "$require_meta" != 1 ]] || _run_retry_meta_stage_complete "$d" assess; } || { printf 'assess\n'; return; }
  _run_retry_delegate_valid "$d" && { [[ "$require_meta" != 1 ]] || _run_retry_meta_stage_complete "$d" delegate; } || { printf 'delegate\n'; return; }
  _run_retry_slice_complete "$d" && { [[ "$require_meta" != 1 ]] || _run_retry_meta_stage_complete "$d" slice; } || { printf 'slice\n'; return; }
  _run_retry_ticket_complete "$d" && { [[ "$require_meta" != 1 ]] || _run_retry_meta_stage_complete "$d" ticket; } || { printf 'ticket\n'; return; }
  _run_retry_realign_valid "$d" && { [[ "$require_meta" != 1 ]] || _run_retry_meta_stage_complete "$d" realign; } || { printf 'realign\n'; return; }
  case "$apply_state" in
    completed) printf 'pipeline_complete\n' ;;
    not_started) printf 'apply\n' ;;
    ambiguous|partial) printf 'retry_blocked_partial_apply\n' ;;
  esac
}

_run_retry_copy_if_file() {
  local source="$1" destination="$2" name="$3"
  if [[ -f "$source/$name" ]]; then
    cp "$source/$name" "$destination/$name"
  fi
}

_run_retry_copy_scan() {
  local s="$1" d="$2"
  cp "$s/project_context.md" "$d/project_context.md"
  cp "$s/scan_metadata.json" "$d/scan_metadata.json"
  if [[ -d "$s/project-context" ]]; then
    mkdir -p "$d/project-context"
    for name in analysis.md metadata.json references.json; do _run_retry_copy_if_file "$s/project-context" "$d/project-context" "$name"; done
    if [[ -d "$s/project-context/references" ]]; then cp -R "$s/project-context/references" "$d/project-context/references"; fi
  fi
  return 0
}

_run_retry_copy_assessment() {
  local s="$1" d="$2" plan_tmp=""
  cp "$s/development_plan.md" "$d/development_plan.md"
  plan_tmp="$(mktemp "$d/.development_plan.XXXXXX")"
  if ! sed -E "s/^- \*\*Run ID\*\*: .*/- **Run ID**: $(basename "$d")/" "$d/development_plan.md" > "$plan_tmp"; then
    rm -f "$plan_tmp"
    return 1
  fi
  mv "$plan_tmp" "$d/development_plan.md"
  if [[ -f "$s/answers.json" ]] && jq -e 'type == "object"' "$s/answers.json" >/dev/null 2>&1; then cp "$s/answers.json" "$d/answers.json"; fi
  if _delivery_target_is_validated "$s/delivery-target.json"; then cp "$s/delivery-target.json" "$d/delivery-target.json"; fi
  if [[ -f "$s/assessment-research.json" ]] && jq -e . "$s/assessment-research.json" >/dev/null 2>&1; then
    cp "$s/assessment-research.json" "$d/assessment-research.json"
    _run_retry_copy_if_file "$s" "$d" assessment-research.md
  fi
  if [[ -d "$s/spec" ]]; then
    mkdir -p "$d/spec"
    for name in source_context.md research_context.md references.json questions.json; do _run_retry_copy_if_file "$s/spec" "$d/spec" "$name"; done
    if [[ -d "$s/spec/references" ]]; then cp -R "$s/spec/references" "$d/spec/references"; fi
  fi
  mkdir -p "$d/spec"
  cp "$d/development_plan.md" "$d/spec/development_plan.md"
  cp "$d/development_plan.md" "$d/spec/spec.md"
  if [[ -f "$d/delivery-target.json" ]]; then cp "$d/delivery-target.json" "$d/spec/delivery-target.json"; fi
  return 0
}

_run_retry_render_flags() {
  local json_file="$1" md_file="$2" title="$3"
  [[ -f "$json_file" ]] || return 0
  case "$title" in
    "Slice Flags") _render_slice_grouped_flags_markdown "$(cat "$json_file")" "$md_file" ;;
    "Ticket Flags") _render_ticket_grouped_flags_markdown "$(cat "$json_file")" "$md_file" ;;
    *)
      {
        printf '# %s\n\n' "$title"
        jq -r 'if length == 0 then "- None" else .[] | "- " + ((.summary // .kind // "Flag")|tostring) end' "$json_file"
      } > "$md_file"
      ;;
  esac
}

_run_retry_copy_prefix() {
  local s="$1" d="$2" first="$3" first_index
  first_index="$(_run_retry_stage_index "$first" 2>/dev/null || printf 7)"
  if (( first_index > 0 )); then _run_retry_copy_scan "$s" "$d"; fi
  if (( first_index > 1 )) || { [[ "$first" == "assess" ]] && _run_retry_assessment_present "$s"; }; then
    if _run_retry_assessment_present "$s"; then _run_retry_copy_assessment "$s" "$d"; fi
  fi
  if (( first_index > 2 )); then cp "$s/disciplines.json" "$d/disciplines.json"; fi

  if (( first_index >= 3 )) && [[ -f "$s/slice-candidates.json" ]]; then
    cp "$s/slice-candidates.json" "$d/slice-candidates.json"
    [[ -f "$s/slice-candidate-flags.json" ]] && cp "$s/slice-candidate-flags.json" "$d/slice-candidate-flags.json"
    [[ -f "$s/slice-candidate-state.json" ]] && cp "$s/slice-candidate-state.json" "$d/slice-candidate-state.json"
    [[ -f "$s/slice-graph-execution-memory.md" ]] && cp "$s/slice-graph-execution-memory.md" "$d/slice-graph-execution-memory.md"
  fi

  if (( first_index >= 3 )) && [[ -f "$s/slices.json" ]]; then
    _run_retry_slice_prefix_json "$s" > "$d/slices.json"
    if _run_retry_grouped_flags_for_slices "$s/slice-flags.json" "$(cat "$d/slices.json")" > "$d/slice-flags.json"; then
      _run_retry_render_flags "$d/slice-flags.json" "$d/slice-flags.md" "Slice Flags"
    fi
    if _slices_graph_artifacts_valid "$s" && [[ -f "$s/slice-graph.json" ]]; then
      cp "$s/slice-graph.json" "$d/slice-graph.json"
    fi
  fi

  if (( first_index >= 4 )) && [[ -f "$s/unapproved_tickets.json" && -f "$s/ticket-sources.json" ]]; then
    _run_retry_ticket_prefix "$s" "$d/unapproved_tickets.json" "$d/ticket-sources.json"
    if _run_retry_grouped_flags_for_slices "$s/ticket-flags.json" "$(cat "$d/ticket-sources.json")" > "$d/ticket-flags.json"; then
      _run_retry_render_flags "$d/ticket-flags.json" "$d/ticket-flags.md" "Ticket Flags"
    fi
  fi

  if (( first_index > 5 )); then
    cp "$s/tickets.json" "$d/tickets.json"
    _run_retry_copy_if_file "$s" "$d" "realign-dependency-amendments.json"
    _run_retry_copy_if_file "$s" "$d" "realign-dependency-amendments.md"
    _run_retry_copy_if_file "$s" "$d" "realign-report.md"
    if [[ -f "$s/realign-flags.json" ]] && jq -e 'type == "array"' "$s/realign-flags.json" >/dev/null 2>&1; then
      cp "$s/realign-flags.json" "$d/realign-flags.json"
      _run_retry_render_flags "$d/realign-flags.json" "$d/realign-flags.md" "Realign Flags"
    fi
  fi
  return 0
}

_run_retry_inherit_completed_apply() {
  local source="$1" destination="$2" source_id="$3" destination_id="$4" inherited_at="$5"
  local attempt adapter digest destination_real source_attempt_dir destination_attempt_dir
  local source_request source_output source_tickets inherited_apply file

  [[ "$(_run_retry_classify_apply "$source")" == "completed" ]] || return 1
  attempt="$(_jq_text '.apply.attempt_id // empty' "$source/meta.json" 2>/dev/null || true)"
  adapter="$(_jq_text '.apply.adapter // empty' "$source/meta.json" 2>/dev/null || true)"
  digest="$(_jq_text '.apply.ticket_digest // empty' "$source/meta.json" 2>/dev/null || true)"
  _run_retry_attempt_id_is_safe "$attempt" || return 1
  [[ "$adapter" =~ ^[a-z0-9]+([_-][a-z0-9]+)*$ ]] || return 1
  destination_real="$(cd -P -- "$destination" 2>/dev/null && pwd -P)" || return 1

  if [[ -f "$source/apply-receipt.json" && ! -L "$source/apply-receipt.json" ]]; then
    source_attempt_dir="$source/apply-attempts/$attempt"
    destination_attempt_dir="$destination/apply-attempts/$attempt"
    source_request="$source_attempt_dir/adapter-request.json"
    source_output="$source_attempt_dir/adapter-output.json"
    source_tickets="$source_attempt_dir/tickets.json"
    for file in "$source/apply-attempt.json" "$source_request" "$source_output" "$source_tickets"; do
      [[ -f "$file" && ! -L "$file" ]] || return 1
    done

    mkdir -p "$destination_attempt_dir"
    cp "$source_tickets" "$destination_attempt_dir/tickets.json"
    [[ "$(_run_retry_digest_file "$destination_attempt_dir/tickets.json")" == "$digest" ]] || return 1
    cp "$source_output" "$destination_attempt_dir/adapter-output.json"
    jq \
      --arg run_id "$destination_id" \
      --arg run_dir "$destination_real" \
      --arg output_path "$destination_real/apply-attempts/$attempt/adapter-output.json" \
      --arg source_run_id "$source_id" \
      --arg inherited_at "$inherited_at" \
      --arg attempt "$attempt" '
        .run_id = $run_id
        | .run_dir = $run_dir
        | .output_path = $output_path
        | .origin_run_id = (.origin_run_id // $source_run_id)
        | .origin_attempt_id = (.origin_attempt_id // $attempt)
        | .inheritance_chain = ((.inheritance_chain // []) + [$source_run_id])
        | .inherited_from_run = $source_run_id
        | .inherited_at = $inherited_at
      ' "$source_request" > "$destination_attempt_dir/adapter-request.json" || return 1
    cp "$destination_attempt_dir/adapter-request.json" "$destination/adapter-request.json"
    cp "$destination_attempt_dir/adapter-output.json" "$destination/adapter-output.json"

    jq \
      --arg request_file "$destination_real/apply-attempts/$attempt/adapter-request.json" \
      --arg result_file "$destination_real/apply-attempts/$attempt/adapter-output.json" \
      --arg source_run_id "$source_id" \
      --arg inherited_at "$inherited_at" \
      --arg attempt "$attempt" '
        .request_file = $request_file
        | .result_file = $result_file
        | .origin_run_id = (.origin_run_id // $source_run_id)
        | .origin_attempt_id = (.origin_attempt_id // $attempt)
        | .inheritance_chain = ((.inheritance_chain // []) + [$source_run_id])
        | .inherited_from_run = $source_run_id
        | .inherited_at = $inherited_at
      ' "$source/apply-attempt.json" > "$destination/apply-attempt.json" || return 1

    jq \
      --arg source_run_id "$source_id" \
      --arg inherited_at "$inherited_at" \
      --arg attempt "$attempt" '
        .origin_run_id = (.origin_run_id // $source_run_id)
        | .origin_attempt_id = (.origin_attempt_id // $attempt)
        | .origin_evidence_type = (.origin_evidence_type // "receipt")
        | .inheritance_chain = ((.inheritance_chain // []) + [$source_run_id])
        | .inherited_from_run = $source_run_id
        | .inherited_at = $inherited_at
      ' "$source/apply-receipt.json" > "$destination/apply-receipt.json" || return 1
    inherited_apply="$(cat "$destination/apply-receipt.json")"
  else
    [[ -f "$source/apply-reconciliation.json" && ! -L "$source/apply-reconciliation.json" ]] || return 1
    jq \
      --arg source_run_id "$source_id" \
      --arg inherited_at "$inherited_at" \
      --arg attempt "$attempt" '
        .origin_run_id = (.origin_run_id // $source_run_id)
        | .origin_attempt_id = (.origin_attempt_id // $attempt)
        | .origin_evidence_type = (.origin_evidence_type // "reconciliation")
        | .inheritance_chain = ((.inheritance_chain // []) + [$source_run_id])
        | .inherited_from_run = $source_run_id
        | .inherited_at = $inherited_at
      ' "$source/apply-reconciliation.json" > "$destination/apply-reconciliation.json" || return 1
    inherited_apply="$(jq -c \
      --arg source_run_id "$source_id" \
      --arg inherited_at "$inherited_at" \
      --arg attempt "$attempt" \
      --slurpfile reconciliation "$destination/apply-reconciliation.json" '
        .apply
        | .completed_at = $reconciliation[0].completed_at
        | .ticket_count = $reconciliation[0].ticket_count
        | .adapter_result = $reconciliation[0].adapter_result
        | .verifier = $reconciliation[0].verifier
        | .reconciliation_resolution = "confirmed_complete"
        | .origin_run_id = (.origin_run_id // $source_run_id)
        | .origin_attempt_id = (.origin_attempt_id // $attempt)
        | .origin_evidence_type = (.origin_evidence_type // "reconciliation")
        | .inheritance_chain = ((.inheritance_chain // []) + [$source_run_id])
        | .inherited_from_run = $source_run_id
        | .inherited_at = $inherited_at
        | .status = "completed"
        | .reconciled = true
      ' "$source/meta.json")" || return 1
  fi

  printf '%s\n' "$inherited_apply"
}

_run_retry_write_meta() {
  local source="$1" destination="$2" source_id="$3" destination_id="$4" first="$5" before_hash="$6" apply_state="$7"
  local concept timestamp source_material='null'
  concept="$(_jq_text '.concept // empty' "$source/meta.json" 2>/dev/null || true)"
  if jq -e '.assessment.source_material | type == "object" and .status == "complete" and (.count | type == "number" and . >= 0) and (.updated_at | type == "string" and length > 0)' "$source/meta.json" >/dev/null 2>&1; then
    source_material="$(jq -c '.assessment.source_material' "$source/meta.json")"
  fi
  timestamp="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  jq -n --arg run_id "$destination_id" --arg timestamp "$timestamp" --arg concept "$concept" --argjson source_material "$source_material" \
    --arg source_id "$source_id" --arg first "$first" --arg hash "$before_hash" --arg apply_state "$apply_state" '
    {run_id:$run_id,timestamp:$timestamp,concept:$concept,status:(if $first == "pipeline_complete" then "pipeline_complete" else "retry_prepared" end),
     assessment:(if $source_material == null then null else {source_material:$source_material} end),
     retry:{source_run_id:$source_id,first_incomplete_stage:$first,source_hash:$hash,apply_state:$apply_state}}
  ' > "$destination/meta.json"
}

_run_retry_validate_source_path() {
  local source="$1" runs_root source_real runs_real lock_file owner_pid conflicts
  ! _run_retry_path_is_link "$source" || _error "Retry source must not be a symlink: $source"
  source_real="$(cd "$source" 2>/dev/null && pwd -P)" || _error "Retry source is unavailable: $source"
  runs_real="$(cd "$RUNS_DIR" && pwd -P)"
  case "$source_real/" in "$runs_real"/*/) ;; *) _error "Retry source is outside the project runs root: $source_real" ;; esac
  if [[ ! -f "$source/meta.json" ]] || ! jq -e --arg run_id "$(basename "$source")" \
    'type == "object" and .run_id == $run_id' "$source/meta.json" >/dev/null 2>&1; then
    _error "Retry source has missing or invalid run metadata: $(basename "$source")"
  fi
  _run_retry_validate_tree_no_links "$source" >/dev/null ||
    _error "Retry source contains a symbolic link or cannot be traversed safely"
  lock_file="$source/.lock/owner"
  if [[ -f "$lock_file" ]]; then
    owner_pid="$(_run_lock_owner_pid "$lock_file")"
    if [[ -n "$owner_pid" ]] && ! _run_lock_is_stale "$lock_file"; then
      _error "Retry source run is live: $(basename "$source")"
    fi
  fi
  conflicts="$(_cleanup_live_conflicts_json)"
  if printf '%s\n' "$conflicts" | jq -e --arg run_id "$(basename "$source")" \
    'any(.[]; .run_id == $run_id or .run_id == null)' >/dev/null 2>&1; then
    _error "Retry source run is live: $(basename "$source")"
  fi
}

_run_retry_path_is_link() {
  [[ -L "$1" ]] || readlink "$1" >/dev/null 2>&1
}

_run_retry_validate_runs_root() {
  _runs_validate_or_create_root
}

_run_retry_validate_tree_no_links() {
  local root="$1" path listing
  if _run_retry_path_is_link "$root"; then
    printf '%s\n' "$root"
    return 1
  fi
  listing="$(mktemp)"
  if ! find "$root" -mindepth 1 -print0 > "$listing" 2>/dev/null; then
    rm -f "$listing"
    return 1
  fi
  while IFS= read -r -d '' path; do
    if _run_retry_path_is_link "$path" || { [[ ! -f "$path" ]] && [[ ! -d "$path" ]]; }; then
      printf '%s\n' "$path"
      rm -f "$listing"
      return 1
    fi
  done < "$listing"
  rm -f "$listing"
}
