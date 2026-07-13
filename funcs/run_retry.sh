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
  local root="$1" file hash result key
  local unsorted manifest i j
  local -a files=()
  local LC_ALL=C
  unsorted="$(mktemp)"
  manifest="$(mktemp)"
  if ! (cd "$root" && find . -type f ! -path './.lock/*' -print0 > "$unsorted"); then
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
    if [[ -L "$root/${file#./}" ]] || ! hash="$(_run_retry_digest_file "$root/${file#./}")"; then
      rm -f "$unsorted" "$manifest"
      return 1
    fi
    printf '%s\0%s\0' "$hash" "$file" >> "$manifest"
  done
  result="$(_run_retry_digest_file "$manifest")" || {
    rm -f "$unsorted" "$manifest"
    return 1
  }
  rm -f "$unsorted" "$manifest"
  printf '%s\n' "$result"
}

_run_retry_ticket_digest() {
  local run_dir="$1"
  [[ -f "$run_dir/tickets.json" ]] || return 1
  _run_retry_digest_file "$run_dir/tickets.json"
}

_run_retry_apply_reconciliation() {
  local run_dir="$1" expected_attempt="$2" expected_adapter="$3" expected_digest="$4"
  local file="$run_dir/apply-reconciliation.json"
  [[ -f "$file" ]] || return 1
  jq -er --arg attempt "$expected_attempt" --arg adapter "$expected_adapter" --arg digest "$expected_digest" '
    select(type == "object")
    | select(.attempt_id == $attempt and .adapter == $adapter and .ticket_digest == $digest)
    | .resolution
    | select(. == "confirmed_complete" or . == "confirmed_no_side_effects" or . == "partial")
  ' "$file" 2>/dev/null
}

# Prints not_started, completed, ambiguous, or partial. Completed evidence is
# accepted only when the receipt and current ticket queue agree exactly.
_run_retry_classify_apply() {
  local run_dir="$1"
  local meta="$run_dir/meta.json" receipt="$run_dir/apply-receipt.json"
  local current_digest="" original_digest="" attempt="" adapter="" resolution="" identity_file=""
  [[ -f "$run_dir/tickets.json" ]] && current_digest="$(_run_retry_ticket_digest "$run_dir")"

  if [[ -f "$run_dir/apply-attempt.json" ]]; then
    identity_file="$run_dir/apply-attempt.json"
  elif [[ -f "$meta" ]] && jq -e '.apply != null' "$meta" >/dev/null 2>&1; then
    identity_file="$meta"
  fi
  if [[ -n "$identity_file" ]]; then
    if [[ "$identity_file" == "$meta" ]]; then
      attempt="$(_jq_text '.apply.attempt_id // empty' "$identity_file" 2>/dev/null || true)"
      adapter="$(_jq_text '.apply.adapter // empty' "$identity_file" 2>/dev/null || true)"
      original_digest="$(_jq_text '.apply.ticket_digest // empty' "$identity_file" 2>/dev/null || true)"
    else
      attempt="$(_jq_text '.attempt_id // empty' "$identity_file" 2>/dev/null || true)"
      adapter="$(_jq_text '.adapter // empty' "$identity_file" 2>/dev/null || true)"
      original_digest="$(_jq_text '.ticket_digest // empty' "$identity_file" 2>/dev/null || true)"
    fi
    [[ -n "$attempt" && -n "$adapter" && -n "$original_digest" ]] || { printf 'ambiguous\n'; return 0; }
    if [[ -f "$meta" ]] && jq -e '.apply != null' "$meta" >/dev/null 2>&1 &&
      ! jq -e --arg attempt "$attempt" --arg adapter "$adapter" --arg digest "$original_digest" '
        .apply.attempt_id == $attempt and .apply.adapter == $adapter and .apply.ticket_digest == $digest
      ' "$meta" >/dev/null 2>&1; then
      printf 'ambiguous\n'
      return 0
    fi
  fi

  if [[ -n "$current_digest" && "$current_digest" == "$original_digest" && -f "$receipt" && -f "$meta" ]] &&
    jq -e --arg attempt "$attempt" --arg adapter "$adapter" --arg digest "$original_digest" '
      type == "object" and .status == "completed"
      and .attempt_id == $attempt
      and .adapter == $adapter
      and .ticket_digest == $digest
      and (.started_at | type == "string" and length > 0)
      and (.completed_at | type == "string" and length > 0)
      and ((.reconciled == true) or ((.adapter_result | type == "object") and .adapter_result.ok == true))
    ' "$receipt" >/dev/null 2>&1; then
    if jq -e --arg attempt "$attempt" --arg adapter "$adapter" --arg digest "$original_digest" '
      .apply.attempt_id == $attempt and .apply.adapter == $adapter and .apply.ticket_digest == $digest
    ' "$meta" >/dev/null 2>&1; then
      printf 'completed\n'
      return 0
    fi
  fi

  if [[ ! -f "$meta" && -z "$identity_file" ]]; then
    printf 'not_started\n'
    return 0
  fi
  if ! jq -e '.apply != null' "$meta" >/dev/null 2>&1 && [[ ! -f "$run_dir/apply-attempt.json" ]]; then
    printf 'not_started\n'
    return 0
  fi

  resolution="$(_run_retry_apply_reconciliation "$run_dir" "$attempt" "$adapter" "$original_digest" 2>/dev/null || true)"
  case "$resolution" in
    confirmed_complete)
      [[ -n "$current_digest" && "$current_digest" == "$original_digest" ]] && printf 'completed\n' || printf 'ambiguous\n' ;;
    confirmed_no_side_effects) printf 'not_started\n' ;;
    partial) printf 'partial\n' ;;
    *) printf 'ambiguous\n' ;;
  esac
}

_run_retry_reconcile_completed_apply_metadata() {
  local run_dir="$1"
  local meta="$run_dir/meta.json" receipt="$run_dir/apply-receipt.json"
  local attempt="" adapter="" digest="" completed_at="" resolution="" tmp=""

  [[ -f "$meta" ]] || return 1
  [[ "$(_run_retry_classify_apply "$run_dir")" == "completed" ]] || return 1
  jq -e '.apply.status == "completed"' "$meta" >/dev/null 2>&1 && return 0

  attempt="$(_jq_text '.apply.attempt_id // empty' "$meta" 2>/dev/null || true)"
  adapter="$(_jq_text '.apply.adapter // empty' "$meta" 2>/dev/null || true)"
  digest="$(_jq_text '.apply.ticket_digest // empty' "$meta" 2>/dev/null || true)"
  [[ -n "$attempt" && -n "$adapter" && -n "$digest" ]] || return 1

  tmp="$(mktemp)"
  if [[ -f "$receipt" ]] && jq -e --arg attempt "$attempt" --arg adapter "$adapter" --arg digest "$digest" '
    type == "object" and .status == "completed"
    and .attempt_id == $attempt and .adapter == $adapter and .ticket_digest == $digest
    and (.completed_at | type == "string" and length > 0)
    and ((.reconciled == true) or ((.adapter_result | type == "object") and .adapter_result.ok == true))
  ' "$receipt" >/dev/null 2>&1; then
    jq --slurpfile receipt "$receipt" '
      $receipt[0] as $r
      | .apply = (.apply + {
          status: "completed",
          completed_at: $r.completed_at,
          timestamp: $r.completed_at
        })
      | if ($r | has("ticket_count")) then .apply.ticket_count = $r.ticket_count else . end
      | if ($r | has("adapter_result")) then .apply.adapter_result = $r.adapter_result else . end
      | if $r.reconciled == true then .apply.reconciled = true else . end
    ' "$meta" > "$tmp" || { rm -f "$tmp"; return 1; }
  else
    resolution="$(_run_retry_apply_reconciliation "$run_dir" "$attempt" "$adapter" "$digest" 2>/dev/null || true)"
    [[ "$resolution" == "confirmed_complete" ]] || { rm -f "$tmp"; return 1; }
    completed_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    jq --arg completed_at "$completed_at" '
      .apply = (.apply + {
        status: "completed",
        completed_at: $completed_at,
        timestamp: $completed_at,
        reconciled: true,
        reconciliation_resolution: "confirmed_complete"
      })
    ' "$meta" > "$tmp" || { rm -f "$tmp"; return 1; }
  fi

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
  local flags_file="$1" slices_json="$2" exact="${3:-0}" selected issues
  [[ -f "$flags_file" ]] || return 1
  if [[ "$exact" == 1 ]] && [[ "$(jq 'length' "$flags_file" 2>/dev/null)" -ne "$(jq 'length' <<< "$slices_json" 2>/dev/null)" ]]; then
    return 1
  fi
  selected="$(jq -c --argjson slices "$slices_json" '
    [ $slices[] as $slice
      | [ .[] | select(.discipline == $slice.discipline and .slice == $slice.slice) ]
      | if length == 1 then .[0] else error("group identity mismatch") end
    ]
  ' "$flags_file" 2>/dev/null)" || return 1
  issues="$(_grouped_flags_contract_issues "$selected")"
  [[ -z "$issues" ]] || return 1
  printf '%s\n' "$selected"
}

_run_retry_ticket_prefix() {
  local d="$1" output="$2" sources_output="$3"
  local slice source source_matches ticket ticket_matches ticket_id expected_id=1 candidate flags candidate_flags tickets='[]' sources='[]'
  while IFS= read -r slice; do
    source_matches="$(jq -c --arg discipline "$(_jq_text '.discipline' <<< "$slice")" --arg slice "$(_jq_text '.slice' <<< "$slice")" \
      '[.[] | select(.discipline == $discipline and .slice == $slice)]' "$d/ticket-sources.json" 2>/dev/null)" || break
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
    jq -e --argjson id "$ticket_id" --arg discipline "$(_jq_text '.discipline' <<< "$slice")" --arg slice_name "$(_jq_text '.slice' <<< "$slice")" '
      . == {id:$id,discipline:$discipline,slice:$slice_name}
    ' <<< "$source" >/dev/null 2>&1 || break
    candidate="$(jq -cn --argjson existing "$tickets" --argjson ticket "$ticket" '$existing + [$ticket]')"
    _tickets_dependencies_are_valid "$candidate" || break
    _tickets_ids_are_sequential "$candidate" 1 || break
    flags="$(_run_retry_grouped_flags_for_slices "$d/ticket-flags.json" "[$slice]")" || break
    candidate_flags="$(jq -cn --argjson existing "${candidate_flags:-[]}" --argjson next "$flags" '$existing + $next')"
    jq -e --argjson max_id "$ticket_id" 'all(.[]; all(.flags[]?.ticket_ids[]?; . >= 1 and . <= $max_id))' <<< "$candidate_flags" >/dev/null 2>&1 || break
    tickets="$candidate"
    sources="$(jq -cn --argjson existing "$sources" --argjson source "$source" '$existing + [$source]')"
    expected_id=$((expected_id + 1))
  done < <(jq -c '.[]' "$d/slices.json")
  printf '%s\n' "$tickets" > "$output"
  printf '%s\n' "$sources" > "$sources_output"
}

_run_retry_slice_complete() {
  local d="$1" expected actual
  [[ -f "$d/slices.json" && -f "$d/slice-flags.json" ]] || return 1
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
    scan:scan_complete|scan:assessment_*|scan:validated|scan:delegation_complete|scan:slice_complete|scan:ticket_complete|scan:realign_complete|scan:adapter_apply_complete|scan:pipeline_complete) return 0 ;;
    assess:validated|assess:delegation_complete|assess:slice_complete|assess:ticket_complete|assess:realign_complete|assess:adapter_apply_complete|assess:pipeline_complete) return 0 ;;
    delegate:delegation_complete|delegate:slice_complete|delegate:ticket_complete|delegate:realign_complete|delegate:adapter_apply_complete|delegate:pipeline_complete) return 0 ;;
    slice:slice_complete|slice:ticket_complete|slice:realign_complete|slice:adapter_apply_complete|slice:pipeline_complete) return 0 ;;
    ticket:ticket_complete|ticket:realign_complete|ticket:adapter_apply_complete|ticket:pipeline_complete) return 0 ;;
    realign:realign_complete|realign:adapter_apply_complete|realign:pipeline_complete) return 0 ;;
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

  if (( first_index >= 3 )) && [[ -f "$s/slices.json" ]]; then
    _run_retry_slice_prefix_json "$s" > "$d/slices.json"
    if _run_retry_grouped_flags_for_slices "$s/slice-flags.json" "$(cat "$d/slices.json")" > "$d/slice-flags.json"; then
      _run_retry_render_flags "$d/slice-flags.json" "$d/slice-flags.md" "Slice Flags"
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
    if [[ -f "$s/realign-flags.json" ]] && jq -e 'type == "array"' "$s/realign-flags.json" >/dev/null 2>&1; then
      cp "$s/realign-flags.json" "$d/realign-flags.json"
      _run_retry_render_flags "$d/realign-flags.json" "$d/realign-flags.md" "Realign Flags"
    fi
  fi
  return 0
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
  local source="$1" runs_root source_real runs_real lock_file owner_pid conflicts path
  ! _run_retry_path_is_link "$source" || _error "Retry source must not be a symlink: $source"
  source_real="$(cd "$source" 2>/dev/null && pwd -P)" || _error "Retry source is unavailable: $source"
  runs_real="$(cd "$RUNS_DIR" && pwd -P)"
  case "$source_real/" in "$runs_real"/*/) ;; *) _error "Retry source is outside the project runs root: $source_real" ;; esac
  if [[ ! -f "$source/meta.json" ]] || ! jq -e --arg run_id "$(basename "$source")" \
    'type == "object" and .run_id == $run_id' "$source/meta.json" >/dev/null 2>&1; then
    _error "Retry source has missing or invalid run metadata: $(basename "$source")"
  fi
  while IFS= read -r -d '' path; do
    _run_retry_path_is_link "$path" && _error "Retry source contains a symbolic link and cannot be copied safely"
  done < <(find "$source" -mindepth 1 -print0 2>/dev/null)
  lock_file="$source/.lock/owner"
  if [[ -f "$lock_file" ]]; then
    owner_pid="$(_run_lock_owner_pid "$lock_file")"
    if [[ -n "$owner_pid" ]] && kill -0 "$owner_pid" >/dev/null 2>&1; then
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
  local project_real lh_real runs_real
  ! _run_retry_path_is_link "$LH_DIR" || _error "Project state must not be a symlink: $LH_DIR"
  ! _run_retry_path_is_link "$RUNS_DIR" || _error "Project runs must not be a symlink: $RUNS_DIR"
  project_real="$(cd -P -- "$PROJECT_ROOT" 2>/dev/null && pwd -P)" || _error "Project root is unavailable: $PROJECT_ROOT"
  lh_real="$(cd -P -- "$LH_DIR" 2>/dev/null && pwd -P)" || _error "Project state is unavailable: $LH_DIR"
  runs_real="$(cd -P -- "$RUNS_DIR" 2>/dev/null && pwd -P)" || _error "Project runs are unavailable: $RUNS_DIR"
  [[ "$lh_real" == "$project_real/.lumber-hack" ]] || _error "Project state resolves outside the project root: $lh_real"
  [[ "$runs_real" == "$lh_real/runs" ]] || _error "Project runs resolve outside project state: $runs_real"
}

_run_retry_validate_tree_no_links() {
  local root="$1" path
  if _run_retry_path_is_link "$root"; then
    printf '%s\n' "$root"
    return 1
  fi
  while IFS= read -r -d '' path; do
    if _run_retry_path_is_link "$path"; then
      printf '%s\n' "$path"
      return 1
    fi
  done < <(find "$root" -mindepth 1 -print0 2>/dev/null)
}
