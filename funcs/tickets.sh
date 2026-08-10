#!/usr/bin/env bash
# tickets.sh — JSON contract validation and ticket-shaping helpers
#
# Ticket, slice, and flag validators form the boundary between agent output and
# durable run artifacts. They prefer explicit contract failures over silently
# repairing malformed queues in place.

if [[ -n "${_TICKETS_SH_LOADED:-}" ]]; then
  return 0
fi
_TICKETS_SH_LOADED=1

_discipline_slug() {
  printf '%s' "$1" \
    | tr '[:upper:]' '[:lower:]' \
    | sed 's/[^a-z0-9]/-/g; s/--*/-/g; s/^-//; s/-$//'
}

_disciplines_validate_json() {
  local disciplines_json="$1"
  printf '%s' "$disciplines_json" | jq -e '
    def order:
      {
        "Research": 1,
        "Cloud": 2,
        "Architecture": 3,
        "Database": 4,
        "Core": 5,
        "Backend": 6,
        "Frontend": 7,
        "DevOps": 8,
        "Automation": 9,
        "QA": 10
      };

    type == "array" and
    all(.[];
      (.discipline | type == "string") and
      ((order[.discipline] // 0) > 0) and
      (.context | type == "string") and
      ((.context | gsub("\\s"; "")) | length > 0)
    )
  ' > /dev/null 2>&1
}

_disciplines_normalize_json() {
  local disciplines_json="$1"
  printf '%s' "$disciplines_json" | jq '
    def order:
      {
        "Research": 1,
        "Cloud": 2,
        "Architecture": 3,
        "Database": 4,
        "Core": 5,
        "Backend": 6,
        "Frontend": 7,
        "DevOps": 8,
        "Automation": 9,
        "QA": 10
      };

    map(select(((.context // "") | gsub("\\s"; "")) | length > 0)) |
    unique_by(.discipline) |
    sort_by(order[.discipline])
  '
}

_slices_validate_json() {
  local slices_json="$1"
  printf '%s' "$slices_json" | jq -e '
    def allowed_disciplines:
      ["Research", "Cloud", "Architecture", "Database", "Core", "Backend", "Frontend", "DevOps", "Automation", "QA"];

    type == "array" and
    all(.[];
      (.discipline | type == "string") and
      (.discipline as $discipline | ((allowed_disciplines | index($discipline)) != null)) and
      (.slice | type == "string") and
      ((.slice | gsub("\\s"; "")) | length > 0) and
      (.context | type == "string") and
      ((.context | gsub("\\s"; "")) | length > 0)
    )
  ' > /dev/null 2>&1
}

_slices_normalize_json() {
  local slices_json="$1"
  printf '%s' "$slices_json" | jq '
    reduce .[] as $item (
      [];
      if (
        (($item.slice // "") | gsub("\\s"; "") | length) == 0 or
        (($item.context // "") | gsub("\\s"; "") | length) == 0 or
        any(.[]; .discipline == $item.discipline and .slice == $item.slice)
      ) then
        .
      else
        . + [$item]
      end
    )
  '
}

_slice_candidates_validate_json() {
  local slices_json="$1"

  printf '%s' "$slices_json" | jq -e '
    def allowed_disciplines:
      ["Research", "Cloud", "Architecture", "Database", "Core", "Backend", "Frontend", "DevOps", "Automation", "QA"];

    type == "array" and
    all(.[];
      (keys | sort) == ["context", "discipline", "slice"] and
      (.discipline | type) == "string" and
      (.discipline as $discipline | ((allowed_disciplines | index($discipline)) != null)) and
      (.slice | type) == "string" and
      ((.slice | gsub("\\s"; "")) | length > 0) and
      (.context | type) == "string" and
      ((.context | gsub("\\s"; "")) | length > 0)
    )
  ' > /dev/null 2>&1
}

_slices_assign_ids() {
  local slices_json="$1"

  printf '%s' "$slices_json" | jq '
    to_entries
    | map({
        discipline: .value.discipline,
        slice: .value.slice,
        context: .value.context,
        slice_id: ("slice-" + ((.key + 1) | tostring)),
        candidate_ordinal: .key,
        slice_role: "implementation",
        acceptance_for: [],
        depends_on_slices: []
      })
  '
}

_slice_candidate_state_valid() {
  local state_file="$1"
  local state_slices_file=""
  local state_flags_file=""
  local status=0

  [[ -f "$state_file" ]] || return 1
  jq -e '
    (keys | sort) == ["flags", "schema_version", "slices"]
    and .schema_version == 1
    and (.slices | type) == "array"
    and (.flags | type) == "array"
  ' "$state_file" > /dev/null 2>&1 || return 1

  state_slices_file=$(mktemp) || return 1
  state_flags_file=$(mktemp) || { rm -f "$state_slices_file"; return 1; }
  jq '.slices' "$state_file" > "$state_slices_file" || { rm -f "$state_slices_file" "$state_flags_file"; return 1; }
  jq '.flags' "$state_file" > "$state_flags_file" || { rm -f "$state_slices_file" "$state_flags_file"; return 1; }
  _slice_candidates_validate_json "$(cat "$state_slices_file")" || { rm -f "$state_slices_file" "$state_flags_file"; return 1; }
  [[ -z "$(_grouped_flags_contract_issues "$(cat "$state_flags_file")")" ]] || { rm -f "$state_slices_file" "$state_flags_file"; return 1; }
  if ! jq -ne --slurpfile slices "$state_slices_file" --slurpfile flags "$state_flags_file" '
    ([ $slices[0][] | [.discipline, .slice] ] | sort)
    == ([ $flags[0][] | [.discipline, .slice] ] | sort)
  ' > /dev/null 2>&1; then
    status=1
  fi
  rm -f "$state_slices_file" "$state_flags_file"
  return "$status"
}

_slice_candidate_bundle_valid() {
  local run_dir="$1"
  local state_file="${run_dir}/slice-candidate-state.json"
  local candidates_file="${run_dir}/slice-candidates.json"
  local flags_file="${run_dir}/slice-candidate-flags.json"
  local state_slices=""
  local state_flags=""

  [[ -f "$candidates_file" && -f "$flags_file" ]] || return 1
  _slice_candidate_state_valid "$state_file" || return 1
  state_slices=$(jq -c '.slices' "$state_file") || return 1
  state_flags=$(jq -c '.flags' "$state_file") || return 1
  [[ "$(printf '%s' "$state_slices" | jq -S -c .)" == "$(jq -S -c . "$candidates_file" 2>/dev/null)" ]] || return 1
  [[ "$(printf '%s' "$state_flags" | jq -S -c .)" == "$(jq -S -c . "$flags_file" 2>/dev/null)" ]] || return 1
}

_slices_dependency_safe_order() {
  local slices_json="$1"
  local ordered='[]'
  local remaining="$slices_json"
  local ready='[]'
  local ready_ids='[]'
  local completed_ids='[]'

  SLICES_GRAPH_FAILURE_REASON=""
  SLICES_GRAPH_BLOCKED_IDS='[]'

  while [[ "$(printf '%s' "$remaining" | jq 'length')" -gt 0 ]]; do
    ready=$(printf '%s' "$remaining" | jq -c --argjson completed "$completed_ids" '
      [
        .[] as $slice
        | select(all($slice.depends_on_slices[]?; . as $dependency | ($completed | index($dependency)) != null))
        | $slice
      ]
      | sort_by(.candidate_ordinal, .slice_id)
    ')

    if [[ "$(printf '%s' "$ready" | jq 'length')" -eq 0 ]]; then
      SLICES_GRAPH_FAILURE_REASON="dependency_cycle"
      SLICES_GRAPH_BLOCKED_IDS=$(printf '%s' "$remaining" | jq -c '[.[].slice_id]')
      return 1
    fi

    ordered=$(_tickets_merge_arrays "$ordered" "$ready")
    ready_ids=$(printf '%s' "$ready" | jq -c '[.[].slice_id]')
    completed_ids=$(jq -nc --argjson completed "$completed_ids" --argjson ready "$ready_ids" '($completed + $ready) | unique')
    remaining=$(printf '%s' "$remaining" | jq -c --argjson ready "$ready_ids" '[.[] as $slice | select(($ready | index($slice.slice_id)) == null) | $slice]')
  done

  printf '%s' "$ordered"
}

_slices_transitive_reduce() {
  local slices_json="$1"

  printf '%s' "$slices_json" | jq '
    . as $slices
    | def direct_dependencies($id):
        [ $slices[] | select(.slice_id == $id) | .depends_on_slices[]? ];
      def ancestors($id):
        [ direct_dependencies($id)[] as $dependency
          | $dependency, ancestors($dependency)[]
        ] | unique;
      map(
        . as $slice
        | .depends_on_slices = [
            $slice.depends_on_slices[]? as $dependency
            | select(
                any(
                  $slice.depends_on_slices[]?;
                  . as $other | $other != $dependency and ((ancestors($other) | index($dependency)) != null)
                )
                | not
              )
            | $dependency
          ]
      )
  '
}

_slices_graph_contract_issues() {
  local slices_json="$1"
  local base_slices_json="${2:-}"
  local normalize_redundant="${3:-0}"
  local issues=()
  local ids_json='[]'
  local invalid_refs='[]'
  local ordered_tmp=""
  local reduced_json=""
  local sparse_acceptance_ids='[]'
  local invalid_acceptance_targets='[]'
  local invalid_implementation_dependencies='[]'
  local linked_file=""
  local base_file=""

  if ! _tickets_validate_json "$slices_json" || [[ "$(printf '%s' "$slices_json" | jq -r 'type')" != "array" ]]; then
    printf 'Linked slices were not a JSON array.\n'
    return 0
  fi

  if ! printf '%s' "$slices_json" | jq -e '
    all(.[];
      (.slice_id | type) == "string" and (.slice_id | test("^slice-[1-9][0-9]*$")) and
      (.candidate_ordinal | type) == "number" and (.candidate_ordinal >= 0) and (.candidate_ordinal == (.candidate_ordinal | floor)) and
      (.slice_role as $role | (["implementation", "acceptance"] | index($role)) != null) and
      (.acceptance_for | type) == "array" and all(.acceptance_for[]?; type == "string") and
      (.depends_on_slices | type) == "array" and all(.depends_on_slices[]?; type == "string") and
      ((.acceptance_for | unique | length) == (.acceptance_for | length)) and
      ((.depends_on_slices | unique | length) == (.depends_on_slices | length)) and
      (if .slice_role == "implementation" then (.acceptance_for | length) == 0 else (.acceptance_for | length) >= 2 end)
    )
    and (([.[].slice_id] | unique | length) == length)
    and (([.[].candidate_ordinal] | unique | length) == length)
  ' > /dev/null 2>&1; then
    issues+=("Linked slices must have unique shell-assigned slice_id and candidate_ordinal values, valid roles, unique dependency arrays, and acceptance scopes of at least two slices.")
  fi

  if [[ -n "$base_slices_json" ]]; then
    linked_file=$(mktemp)
    base_file=$(mktemp)
    printf '%s\n' "$slices_json" > "$linked_file"
    printf '%s\n' "$base_slices_json" > "$base_file"
    if ! jq -ne --slurpfile linked "$linked_file" --slurpfile base "$base_file" '
      ($linked[0] | map(del(.slice_role, .acceptance_for, .depends_on_slices)) | sort_by(.slice_id))
      == ($base[0] | map(del(.slice_role, .acceptance_for, .depends_on_slices)) | sort_by(.slice_id))
    ' > /dev/null 2>&1; then
      issues+=("The dependency linker changed slice identity, discipline, title, context, or candidate order.")
    fi
    rm -f "$linked_file" "$base_file"
  fi

  ids_json=$(printf '%s' "$slices_json" | jq -c '[.[].slice_id]')
  invalid_refs=$(printf '%s' "$slices_json" | jq -c --argjson ids "$ids_json" '
    [
      .[] as $slice
      | (($slice.depends_on_slices + $slice.acceptance_for)[]?) as $reference
      | select($reference == $slice.slice_id or (($ids | index($reference)) == null))
      | {slice_id: $slice.slice_id, reference: $reference}
    ] | unique
  ')
  if [[ "$(printf '%s' "$invalid_refs" | jq 'length')" -gt 0 ]]; then
    issues+=("Slice dependency or acceptance references must name another existing slice_id: $(printf '%s' "$invalid_refs" | jq -c .).")
  fi

  invalid_acceptance_targets=$(printf '%s' "$slices_json" | jq -c '
    . as $slices
    | [
        .[]
        | select(.slice_role == "acceptance") as $acceptance
        | $acceptance.acceptance_for[]? as $target_id
        | select(any($slices[]; .slice_id == $target_id and .slice_role == "implementation") | not)
        | {slice_id:$acceptance.slice_id, acceptance_for:$target_id}
      ]
  ')
  if [[ "$(printf '%s' "$invalid_acceptance_targets" | jq 'length')" -gt 0 ]]; then
    issues+=("Acceptance slices may own proof only for implementation slices: $(printf '%s' "$invalid_acceptance_targets" | jq -c .).")
  fi

  invalid_implementation_dependencies=$(printf '%s' "$slices_json" | jq -c '
    . as $slices
    | [
        .[]
        | select(.slice_role == "implementation") as $implementation
        | $implementation.depends_on_slices[]? as $dependency_id
        | select(any($slices[]; .slice_id == $dependency_id and .slice_role == "acceptance"))
        | {slice_id:$implementation.slice_id, depends_on:$dependency_id}
      ]
  ')
  if [[ "$(printf '%s' "$invalid_implementation_dependencies" | jq 'length')" -gt 0 ]]; then
    issues+=("Implementation slices cannot depend on acceptance slices: $(printf '%s' "$invalid_implementation_dependencies" | jq -c .).")
  fi

  if [[ "${#issues[@]}" -eq 0 ]]; then
    ordered_tmp=$(mktemp)
    if ! _slices_dependency_safe_order "$slices_json" > "$ordered_tmp"; then
      issues+=("Linked slices contain a dependency cycle involving: $(printf '%s' "$SLICES_GRAPH_BLOCKED_IDS" | jq -c .).")
    fi
    rm -f "$ordered_tmp"
  fi

  if [[ "${#issues[@]}" -eq 0 && "$normalize_redundant" != "1" ]]; then
    sparse_acceptance_ids=$(printf '%s' "$slices_json" | jq -c '
      . as $slices
      | def direct_dependencies($id):
          [ $slices[] | select(.slice_id == $id and .slice_role == "implementation") | .depends_on_slices[]? as $dependency
            | select(any($slices[]; .slice_id == $dependency and .slice_role == "implementation"))
            | $dependency
          ];
        def ancestors($id):
          [ direct_dependencies($id)[] as $dependency
            | $dependency, ancestors($dependency)[]
          ] | unique;
        [
          .[]
          | select(.slice_role == "acceptance")
          | . as $acceptance
          | ([ $acceptance.acceptance_for[] as $candidate
               | select(
                   any($acceptance.acceptance_for[]; . as $other | $other != $candidate and ((ancestors($other) | index($candidate)) != null))
                   | not
                 )
               | $candidate
             ] | unique | sort) as $frontier
          | select(($acceptance.depends_on_slices | unique | sort) != $frontier)
          | $acceptance.slice_id
        ]
    ')
    if [[ "$(printf '%s' "$sparse_acceptance_ids" | jq 'length')" -gt 0 ]]; then
      issues+=("Acceptance slices must depend exactly on the maximal acceptance_for frontier under full implementation-DAG reachability: $(printf '%s' "$sparse_acceptance_ids" | jq -c .).")
    fi
  fi

  if [[ "${#issues[@]}" -eq 0 && "$normalize_redundant" != "1" ]]; then
    reduced_json=$(_slices_transitive_reduce "$slices_json")
    if [[ "$(printf '%s' "$reduced_json" | jq -c .)" != "$(printf '%s' "$slices_json" | jq -c .)" ]]; then
      issues+=("Linked implementation dependencies contain redundant transitive edges; return only direct prerequisite-frontier edges.")
    fi
  fi

  [[ "${#issues[@]}" -eq 0 ]] || printf '%s\n' "${issues[@]}"
}

_slice_dependency_ticket_ids() {
  local slice_json="$1"
  local ticket_sources_json="$2"
  local tickets_json="$3"
  local sources_file=""
  local tickets_file=""
  local slice_file=""
  local result=""

  sources_file=$(mktemp) || return 1
  tickets_file=$(mktemp) || { rm -f "$sources_file"; return 1; }
  slice_file=$(mktemp) || { rm -f "$sources_file" "$tickets_file"; return 1; }
  printf '%s\n' "$ticket_sources_json" > "$sources_file"
  printf '%s\n' "$tickets_json" > "$tickets_file"
  printf '%s\n' "$slice_json" > "$slice_file"

  if ! result=$(jq -ne --slurpfile slice "$slice_file" --slurpfile sources "$sources_file" --slurpfile tickets "$tickets_file" '
    [ $tickets[0][].id ] as $ticket_ids
    | [
        $slice[0].depends_on_slices[]? as $slice_id
        | [ $sources[0][] as $source | select($source.slice_id == $slice_id and ($ticket_ids | index($source.id)) != null) | $source ] as $matches
        | if ($matches | length) == 1 then $matches[0].id else error("unresolved slice dependency: " + $slice_id) end
      ]
  '); then
    rm -f "$sources_file" "$tickets_file" "$slice_file"
    return 1
  fi

  rm -f "$sources_file" "$tickets_file" "$slice_file"
  printf '%s\n' "$result"
}

_ticket_apply_required_dependencies() {
  local ticket_json="$1"
  local dependencies_json="$2"
  local gates_json=""
  local retained_gates_json='[]'

  gates_json=$(_ticket_dependency_gates_json "$ticket_json") || return 1
  retained_gates_json=$(printf '%s' "$gates_json" | jq -c --argjson dependencies "$dependencies_json" '
    ($dependencies | map(tostring)) as $allowed
    | reduce .entries[] as $entry ([];
        if (($allowed | index($entry.dependency_id)) != null)
          and (any(.[]; .dependency_id == $entry.dependency_id) | not)
        then . + [$entry] else . end
      )
  ') || return 1

  printf '%s' "$ticket_json" | jq --argjson dependencies "$dependencies_json" --argjson gates "$retained_gates_json" '
    .dependencies = $dependencies
    | if (.description | type) == "string" then
        .description = (
          (.description | sub("(?s)\\r?\\n## Dependency Gates\\r?\\n.*$"; "") | sub("[\\r\\n]+$"; ""))
          + if ($gates | length) == 0 then "" else
              "\n\n## Dependency Gates\n\n"
              + ($gates | map("- " + .dependency_id + ": " + .gate) | join("\n"))
            end
        )
      else
        .
      end
  '
}

_ticket_result_apply_required_dependencies() {
  local result_json="$1"
  local dependencies_json="$2"
  local result_file="" ticket_file="" normalized_file=""
  local normalized_ticket=""

  result_file=$(mktemp) || return 1
  ticket_file=$(mktemp) || { rm -f "$result_file"; return 1; }
  normalized_file=$(mktemp) || { rm -f "$result_file" "$ticket_file"; return 1; }
  printf '%s\n' "$result_json" > "$result_file"
  jq -c '.ticket' "$result_file" > "$ticket_file" || {
    rm -f "$result_file" "$ticket_file" "$normalized_file"
    return 1
  }
  normalized_ticket=$(_ticket_apply_required_dependencies "$(cat "$ticket_file")" "$dependencies_json") || {
    rm -f "$result_file" "$ticket_file" "$normalized_file"
    return 1
  }
  printf '%s\n' "$normalized_ticket" > "$normalized_file"
  jq -nc \
    --slurpfile result "$result_file" \
    --slurpfile ticket "$normalized_file" \
    '$result[0] | .ticket = $ticket[0]'
  local status=$?
  rm -f "$result_file" "$ticket_file" "$normalized_file"
  return "$status"
}

_slice_graph_preserves_candidate_flags() {
  local manifest_file="$1"
  local candidate_flags_file="$2"

  jq -ne --slurpfile manifest "$manifest_file" --slurpfile candidates "$candidate_flags_file" '
    all($candidates[0][]; . as $candidate
      | [ $manifest[0].flags[]
          | select(.discipline == $candidate.discipline and .slice == $candidate.slice)
        ] as $matches
      | ($matches | length) == 1
        and all($candidate.flags[]; . as $flag | ($matches[0].flags | index($flag)) != null)
    )
  ' > /dev/null 2>&1
}

_slices_graph_artifacts_valid() {
  local run_dir="$1"
  local candidates_file="${run_dir}/slice-candidates.json"
  local manifest_file="${run_dir}/slice-graph.json"
  local slices_file="${run_dir}/slices.json"
  local flags_file="${run_dir}/slice-flags.json"
  local input_digest=""
  local slices_json=""
  local flags_json=""
  local assigned_json=""

  [[ -f "${run_dir}/slice-graph-execution-memory.md" && -f "$manifest_file" && -f "$slices_file" && -f "$flags_file" ]] || return 1
  _slice_candidate_bundle_valid "$run_dir" || return 1
  input_digest=$(_slices_graph_input_digest "$candidates_file" "${run_dir}/slice-candidate-flags.json" "$run_dir") || return 1
  jq -e --arg digest "$input_digest" '
    .schema_version == 2
    and .status == "linked"
    and .input_digest == $digest
    and (.slices | type) == "array"
    and (.flags | type) == "array"
  ' "$manifest_file" > /dev/null 2>&1 || return 1
  slices_json=$(jq -c '.slices' "$manifest_file")
  flags_json=$(jq -c '.flags' "$manifest_file")
  assigned_json=$(_slices_assign_ids "$(cat "$candidates_file")") || return 1
  _slice_graph_preserves_candidate_flags "$manifest_file" "${run_dir}/slice-candidate-flags.json" || return 1
  [[ "$(printf '%s' "$slices_json" | jq -S -c .)" == "$(jq -S -c . "$slices_file")" ]] || return 1
  [[ "$(printf '%s' "$flags_json" | jq -S -c .)" == "$(jq -S -c . "$flags_file")" ]] || return 1
  [[ -z "$(_slices_graph_contract_issues "$slices_json" "$assigned_json")" ]] || return 1
  [[ -z "$(_grouped_flags_contract_issues "$flags_json")" ]]
}

_slices_graph_input_digest() {
  local candidates_file="$1"
  local candidate_flags_file="$2"
  local run_dir="${3:-}"
  local manifest=""
  local digest=""
  local semantic_file=""

  [[ -f "$candidates_file" && -f "$candidate_flags_file" ]] || return 1
  manifest=$(mktemp)
  {
    printf 'slice-dependency-contract\0v2\0'
    printf 'slice-candidates.json\0'
    cat "$candidates_file"
    printf '\0slice-candidate-flags.json\0'
    cat "$candidate_flags_file"
    if [[ -n "$run_dir" ]]; then
      for semantic_file in project_context.md development_plan.md delivery-target.json; do
        [[ -f "${run_dir}/${semantic_file}" ]] || { rm -f "$manifest"; return 1; }
        printf '\0%s\0' "$semantic_file"
        if [[ "$semantic_file" == "delivery-target.json" ]]; then
          jq -S 'del(.source.project_context_file, .source.development_plan_file)' "${run_dir}/${semantic_file}"
        elif [[ "$semantic_file" == "development_plan.md" ]]; then
          sed -E 's/^- \*\*Run ID\*\*: .*/- **Run ID**: <run>/' "${run_dir}/${semantic_file}"
        else
          cat "${run_dir}/${semantic_file}"
        fi
      done
      printf '\0execution_memory.md\0'
      if [[ -f "${run_dir}/slice-graph-execution-memory.md" ]]; then
        cat "${run_dir}/slice-graph-execution-memory.md"
      elif [[ -f "${run_dir}/execution_memory.md" ]]; then
        cat "${run_dir}/execution_memory.md"
      else
        printf '# Execution Memory\n\nNo prior execution-memory artifact is available for this run.\n'
      fi
    fi
  } > "$manifest"
  digest=$(_run_retry_digest_file "$manifest") || { rm -f "$manifest"; return 1; }
  rm -f "$manifest"
  printf '%s\n' "$digest"
}

_tickets_merge_arrays() {
  local existing="$1"
  local incoming="$2"
  printf '%s\n%s\n' "$existing" "$incoming" | jq -s 'add'
}

_tickets_max_id() {
  local tickets_json="$1"
  local max_id

  max_id=$(printf '%s' "$tickets_json" | jq 'max_by(.id) | .id' 2>/dev/null || echo "0")
  if [[ "$max_id" == "null" || -z "$max_id" ]]; then
    max_id=0
  fi

  printf '%s' "$max_id"
}

_tickets_count() {
  local tickets_json="$1"
  printf '%s' "$tickets_json" | jq 'length'
}

_ticket_description_section_body() {
  local description="$1"
  local heading="$2"

  printf '%s\n' "$description" | awk -v heading="$heading" '
    $0 == heading { capture=1; next }
    capture && /^## / { exit }
    capture { print }
  '
}

_ticket_description_field_value() {
  local description="$1"
  local section_heading="$2"
  local field_label="$3"
  local section_body=""

  section_body=$(_ticket_description_section_body "$description" "$section_heading")
  [[ -n "${section_body//[[:space:]]/}" ]] || return 0

  printf '%s\n' "$section_body" | awk -v label="$field_label" '
    $0 ~ ("^[[:space:]]*-[[:space:]]*" label ":[[:space:]]*") {
      line=$0
      sub("^[[:space:]]*-[[:space:]]*" label ":[[:space:]]*", "", line)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      print line
      exit
    }
  '
}

_ticket_description_list_items() {
  local description="$1"
  local section_heading="$2"
  local field_label="$3"
  local section_body=""

  section_body=$(_ticket_description_section_body "$description" "$section_heading")
  [[ -n "${section_body//[[:space:]]/}" ]] || return 0

  printf '%s\n' "$section_body" | awk -v label="$field_label" '
    BEGIN {
      capture=0
    }

    $0 ~ ("^[[:space:]]*-[[:space:]]*" label ":[[:space:]]*$") {
      capture=1
      next
    }

    capture && $0 ~ /^[[:space:]]*-[[:space:]]*(Completion Mode|Target Runtime|Required Proof|Disallowed Substitutions):/ {
      exit
    }

    capture && /^[[:space:]]*## / {
      exit
    }

    capture && $0 ~ /^[[:space:]]+-[[:space:]]+/ {
      line=$0
      sub(/^[[:space:]]*-[[:space:]]*/, "", line)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      if (length(line) > 0) {
        print line
      }
    }
  '
}

_ticket_description_bullets() {
  local description="$1"
  local section_heading="$2"
  local section_body=""

  section_body=$(_ticket_description_section_body "$description" "$section_heading")
  [[ -n "${section_body//[[:space:]]/}" ]] || return 0

  printf '%s\n' "$section_body" | awk '
    /^[[:space:]]*-[[:space:]]+/ {
      line=$0
      sub(/^[[:space:]]*-[[:space:]]*/, "", line)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      if (length(line) > 0) {
        print line
      }
    }
  '
}

_ticket_inferred_target_runtime() {
  local text="$1"

  if printf '%s\n' "$text" | grep -Eqi '(windows|win32|powershell|registry|run key|com|virtual desktop|desktop switch|notification area|system tray|tray icon)'; then
    printf 'windows'
  elif printf '%s\n' "$text" | grep -Eqi '(macos|launchd|cocoa|applescript|menubar|menu bar)'; then
    printf 'macos'
  elif printf '%s\n' "$text" | grep -Eqi '(browser|chrome|chromium|firefox|safari extension|webextension|extension api)'; then
    printf 'browser'
  elif printf '%s\n' "$text" | grep -Eqi '(device|hardware|usb|serial|bluetooth|driver|firmware|embedded)'; then
    printf 'device'
  elif printf '%s\n' "$text" | grep -Eqi '(linux|dbus|d-bus|wayland|x11|udev|systemd)'; then
    printf 'linux'
  else
    printf 'linux'
  fi
}

_ticket_promises_live_platform_behavior() {
  local ticket_json="$1"
  local combined_text=""

  combined_text=$(printf '%s' "$ticket_json" | jq -r '(.title // "") + "\n" + (.description // "")')
  printf '%s\n' "$combined_text" | grep -Eqi '(virtual desktop|desktop switch|desktop notification|per-monitor|monitor lock|monitor pin|displaychange|win32|registry|run key|autostart|system tray|tray icon|notification area|shell hook|browser extension|device driver|hardware integration|usb|serial|bluetooth)'
}

_ticket_requires_verification_contract() {
  local ticket_json="$1"
  local combined_text=""

  combined_text=$(printf '%s' "$ticket_json" | jq -r '(.title // "") + "\n" + (.description // "")')
  printf '%s\n' "$combined_text" | grep -Eqi '(virtual desktop|desktop switch|per-monitor|monitor lock|monitor pin|displaychange|win32|registry|run key|autostart|system tray|tray icon|notification area|shell hook|browser extension|device driver|hardware integration|usb|serial|bluetooth|live [A-Za-z0-9_-]+ runtime|target runtime)'
}

_ticket_inferred_required_proof_json() {
  local ticket_json="$1"
  local combined_text=""
  local target_runtime=""

  combined_text=$(printf '%s' "$ticket_json" | jq -r '(.title // "") + "\n" + (.description // "")')
  target_runtime=$(_ticket_inferred_target_runtime "$combined_text")

  if printf '%s\n' "$combined_text" | grep -Eqi '(lock|locked|pin|pinned)' \
    && printf '%s\n' "$combined_text" | grep -Eqi '(monitor|display)' \
    && printf '%s\n' "$combined_text" | grep -Eqi '(virtual desktop|desktop switch)' \
    && [[ "$target_runtime" == "windows" ]]; then
    jq -cn '["Prove locked monitor behavior stays pinned during real Windows virtual desktop switches."]'
    return 0
  fi

  if printf '%s\n' "$combined_text" | grep -Eqi '(autostart|run key|registry)'; then
    jq -cn --arg runtime "$target_runtime" '["Prove the autostart flow works on the real " + $runtime + " runtime and survives relaunch."]'
    return 0
  fi

  if printf '%s\n' "$combined_text" | grep -Eqi '(system tray|tray icon|notification area)'; then
    jq -cn --arg runtime "$target_runtime" '["Prove the tray or shell integration works on the live " + $runtime + " runtime instead of a scripted seam."]'
    return 0
  fi

  jq -cn --arg runtime "$target_runtime" '["Prove the promised behavior on the real " + $runtime + " runtime instead of a replay seam or stub."]'
}

_ticket_default_disallowed_substitutions_json() {
  jq -cn '["scripted replay", "prototype boundary docs", "stub capability probe"]'
}

_ticket_verification_contract_json() {
  local ticket_json="$1"
  local description=""
  local contract_body=""
  local completion_mode=""
  local target_runtime=""
  local required_proof_json='[]'
  local disallowed_substitutions_json='[]'
  local section_present='false'
  local required='false'
  local inferred='false'

  description=$(printf '%s' "$ticket_json" | jq -r '.description // ""')
  contract_body=$(_ticket_description_section_body "$description" "## Verification Contract")

  if [[ -n "${contract_body//[[:space:]]/}" ]]; then
    section_present='true'
    completion_mode=$(_ticket_description_field_value "$description" "## Verification Contract" "Completion Mode")
    target_runtime=$(_ticket_description_field_value "$description" "## Verification Contract" "Target Runtime")
    required_proof_json=$(jq -Rn '[inputs | select(length > 0)]' <<< "$(_ticket_description_list_items "$description" "## Verification Contract" "Required Proof")")
    disallowed_substitutions_json=$(jq -Rn '[inputs | select(length > 0)]' <<< "$(_ticket_description_list_items "$description" "## Verification Contract" "Disallowed Substitutions")")
  fi

  if _ticket_requires_verification_contract "$ticket_json"; then
    required='true'
  fi

  if [[ "$section_present" != 'true' && "$required" == 'true' ]]; then
    inferred='true'
    completion_mode='target_runtime_required'
    target_runtime=$(_ticket_inferred_target_runtime "$(printf '%s' "$ticket_json" | jq -r '(.title // "") + "\n" + (.description // "")')")
    required_proof_json=$(_ticket_inferred_required_proof_json "$ticket_json")
    disallowed_substitutions_json=$(_ticket_default_disallowed_substitutions_json)
  fi

  jq -nc \
    --argjson required "$required" \
    --argjson section_present "$section_present" \
    --argjson inferred "$inferred" \
    --arg completion_mode "$completion_mode" \
    --arg target_runtime "$target_runtime" \
    --argjson required_proof "$required_proof_json" \
    --argjson disallowed_substitutions "$disallowed_substitutions_json" \
    '{
      required: $required,
      section_present: $section_present,
      inferred: $inferred,
      completion_mode: $completion_mode,
      target_runtime: $target_runtime,
      required_proof: $required_proof,
      disallowed_substitutions: $disallowed_substitutions
    }'
}

_ticket_requires_execution_policy() {
  local ticket_json="$1"
  _ticket_requires_verification_contract "$ticket_json"
}

_ticket_execution_policy_json() {
  local ticket_json="$1"
  local description=""
  local section_body=""
  local ticket_model=""
  local continue_policy=""
  local proof_auto_repair_attempts=""
  local section_present='false'
  local required='false'
  local inferred='false'

  description=$(printf '%s' "$ticket_json" | jq -r '.description // ""')
  section_body=$(_ticket_description_section_body "$description" "## Execution Policy")

  if [[ -n "${section_body//[[:space:]]/}" ]]; then
    section_present='true'
    ticket_model=$(_ticket_description_field_value "$description" "## Execution Policy" "Ticket Model")
    continue_policy=$(_ticket_description_field_value "$description" "## Execution Policy" "Continue Policy")
    proof_auto_repair_attempts=$(_ticket_description_field_value "$description" "## Execution Policy" "Proof Auto-Repair Attempts")
  fi

  if _ticket_requires_execution_policy "$ticket_json"; then
    required='true'
  fi

  if [[ "$section_present" != 'true' && "$required" == 'true' ]]; then
    inferred='true'
    ticket_model='single_ticket_phased'
    continue_policy='allow_non_proof_dependents'
    proof_auto_repair_attempts='1'
  fi

  jq -nc \
    --argjson required "$required" \
    --argjson section_present "$section_present" \
    --argjson inferred "$inferred" \
    --arg ticket_model "$ticket_model" \
    --arg continue_policy "$continue_policy" \
    --arg proof_auto_repair_attempts "$proof_auto_repair_attempts" \
    '{
      required: $required,
      section_present: $section_present,
      inferred: $inferred,
      ticket_model: $ticket_model,
      continue_policy: $continue_policy,
      proof_auto_repair_attempts: $proof_auto_repair_attempts
    }'
}

_ticket_execution_policy_issues() {
  local ticket_json="$1"
  local policy_json=""
  local required='false'
  local section_present='false'
  local ticket_model=""
  local continue_policy=""
  local proof_auto_repair_attempts=""
  local issues=()

  policy_json=$(_ticket_execution_policy_json "$ticket_json")
  required=$(printf '%s' "$policy_json" | jq -r '.required')
  section_present=$(printf '%s' "$policy_json" | jq -r '.section_present')
  ticket_model=$(printf '%s' "$policy_json" | jq -r '.ticket_model // ""')
  continue_policy=$(printf '%s' "$policy_json" | jq -r '.continue_policy // ""')
  proof_auto_repair_attempts=$(printf '%s' "$policy_json" | jq -r '.proof_auto_repair_attempts // ""')

  if [[ "$required" == 'true' && "$section_present" != 'true' ]]; then
    issues+=("Proof-sensitive tickets require a ## Execution Policy section.")
  fi

  if [[ "$section_present" == 'true' || "$required" == 'true' ]]; then
    if [[ "$ticket_model" != 'single_ticket_phased' ]]; then
      issues+=("Execution Policy requires Ticket Model to be single_ticket_phased.")
    fi

    if [[ "$continue_policy" != 'allow_non_proof_dependents' ]]; then
      issues+=("Execution Policy requires Continue Policy to be allow_non_proof_dependents.")
    fi

    if ! printf '%s\n' "$proof_auto_repair_attempts" | grep -Eq '^[0-9]+$'; then
      issues+=("Execution Policy requires Proof Auto-Repair Attempts to be a non-negative integer.")
    fi
  fi

  if [[ "${#issues[@]}" -eq 0 ]]; then
    return 0
  fi

  printf '%s\n' "${issues[@]}"
}

_ticket_dependency_gates_json() {
  local ticket_json="$1"
  local description=""
  local section_body=""
  local bullets=""
  local entries_json='[]'
  local invalid_lines_json='[]'
  local duplicate_ids_json='[]'
  local gates_json='{}'
  local seen_ids_json='[]'
  local section_present='false'
  local line=""
  local dep_id=""
  local gate=""

  description=$(printf '%s' "$ticket_json" | jq -r '.description // ""')
  description="${description//$'\r'/}"
  section_body=$(_ticket_description_section_body "$description" "## Dependency Gates")

  if [[ -n "${section_body//[[:space:]]/}" ]]; then
    section_present='true'
    bullets="$(_ticket_description_bullets "$description" "## Dependency Gates")"
  fi

  while IFS= read -r line; do
    line="${line%$'\r'}"
    [[ -n "${line//[[:space:]]/}" ]] || continue
    if [[ "$line" =~ ^([^:]+):[[:space:]]*(implementation_complete|fully_complete)$ ]]; then
      dep_id="$(printf '%s' "${BASH_REMATCH[1]}" | sed 's/^[[:space:]]\+//; s/[[:space:]]\+$//')"
      gate="${BASH_REMATCH[2]}"
      if [[ "$(printf '%s\n' "$seen_ids_json" | jq --arg id "$dep_id" 'index($id) != null')" == 'true' ]]; then
        duplicate_ids_json="$(jq -nc --argjson current "$duplicate_ids_json" --arg id "$dep_id" '$current + [$id]')"
      else
        seen_ids_json="$(jq -nc --argjson current "$seen_ids_json" --arg id "$dep_id" '$current + [$id]')"
      fi
      entries_json="$(jq -nc --argjson current "$entries_json" --arg dependency_id "$dep_id" --arg gate "$gate" '$current + [{dependency_id:$dependency_id, gate:$gate}]')"
    else
      invalid_lines_json="$(jq -nc --argjson current "$invalid_lines_json" --arg line "$line" '$current + [$line]')"
    fi
  done <<< "$bullets"

  gates_json="$(printf '%s\n' "$entries_json" | jq -c 'map({key: .dependency_id, value: .gate}) | from_entries')"

  jq -nc \
    --argjson section_present "$section_present" \
    --argjson entries "$entries_json" \
    --argjson gates "$gates_json" \
    --argjson invalid_lines "$invalid_lines_json" \
    --argjson duplicate_ids "$duplicate_ids_json" \
    '{
      section_present: $section_present,
      entries: $entries,
      gates: $gates,
      invalid_lines: $invalid_lines,
      duplicate_ids: ($duplicate_ids | unique)
    }'
}

_ticket_dependency_gate_issues() {
  local ticket_json="$1"
  local gates_json=""
  local invalid_lines_json='[]'
  local duplicate_ids_json='[]'
  local issues=()
  local dependencies_json='[]'
  local missing_gate_dependency_count=0

  gates_json=$(_ticket_dependency_gates_json "$ticket_json")
  invalid_lines_json=$(printf '%s' "$gates_json" | jq -c '.invalid_lines // []')
  duplicate_ids_json=$(printf '%s' "$gates_json" | jq -c '.duplicate_ids // []')
  dependencies_json=$(printf '%s' "$ticket_json" | jq -c '.dependencies // [] | map(tostring)')

  if [[ "$(printf '%s\n' "$invalid_lines_json" | jq 'length')" -gt 0 ]]; then
    issues+=("Dependency Gates requires bullets in the form `- <ticket id>: implementation_complete|fully_complete`.")
  fi

  if [[ "$(printf '%s\n' "$duplicate_ids_json" | jq 'length')" -gt 0 ]]; then
    issues+=("Dependency Gates cannot repeat the same dependency id more than once.")
  fi

  missing_gate_dependency_count=$(jq -n \
    --argjson gates "$gates_json" \
    --argjson dependencies "$dependencies_json" '
    [$gates.entries[]?.dependency_id as $id | select(($dependencies | index($id)) == null)] | length
  ')
  if [[ "$missing_gate_dependency_count" -gt 0 ]]; then
    issues+=("Dependency Gates can only reference ticket dependencies already listed on the ticket.")
  fi

  if [[ "${#issues[@]}" -eq 0 ]]; then
    return 0
  fi

  printf '%s\n' "${issues[@]}"
}

_ticket_prune_invalid_dependency_gate_lines() {
  local description="$1"
  local dependencies_json="$2"
  local valid_ids=""

  valid_ids=$(printf '%s\n' "$dependencies_json" | jq -r 'map(tostring) | join(" ")')
  awk -v valid_ids="$valid_ids" '
    BEGIN {
      split(valid_ids, ids, " ")
      for (idx in ids) {
        if (ids[idx] != "") {
          valid[ids[idx]] = 1
        }
      }
    }
    /^## / {
      in_dependency_gates = ($0 == "## Dependency Gates")
      print
      next
    }
    in_dependency_gates && /^- / {
      line = $0
      sub(/^- */, "", line)
      split(line, parts, ":")
      dep_id = parts[1]
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", dep_id)
      if (dep_id in valid) {
        print
      }
      next
    }
    { print }
  ' <<< "$description"
}

_tickets_prune_invalid_dependency_gates() {
  local tickets_json="$1"
  local patched_json_file=""
  local ticket_json=""
  local dependencies_json=""
  local description=""
  local pruned_description=""

  patched_json_file=$(mktemp)
  while IFS= read -r ticket_json; do
    [[ -n "$ticket_json" ]] || continue
    dependencies_json=$(printf '%s\n' "$ticket_json" | jq -c '.dependencies // []')
    description=$(printf '%s\n' "$ticket_json" | jq -r '.description // ""')
    pruned_description=$(_ticket_prune_invalid_dependency_gate_lines "$description" "$dependencies_json")
    ticket_json=$(printf '%s\n' "$ticket_json" | jq --arg description "$pruned_description" '.description = $description')
    printf '%s\n' "$ticket_json" >> "$patched_json_file"
  done < <(printf '%s\n' "$tickets_json" | jq -c '.[]')

  jq -s '.' "$patched_json_file"
  rm -f "$patched_json_file"
}

_ticket_verification_contract_issues() {
  local ticket_json="$1"
  local contract_json=""
  local completion_mode=""
  local target_runtime=""
  local required='false'
  local section_present='false'
  local required_proof_count=0
  local disallowed_count=0
  local issues=()

  contract_json=$(_ticket_verification_contract_json "$ticket_json")
  required=$(printf '%s' "$contract_json" | jq -r '.required')
  section_present=$(printf '%s' "$contract_json" | jq -r '.section_present')
  completion_mode=$(printf '%s' "$contract_json" | jq -r '.completion_mode // ""')
  target_runtime=$(printf '%s' "$contract_json" | jq -r '.target_runtime // ""')
  required_proof_count=$(printf '%s' "$contract_json" | jq '.required_proof | length')
  disallowed_count=$(printf '%s' "$contract_json" | jq '.disallowed_substitutions | length')

  if [[ "$required" == 'true' && "$section_present" != 'true' ]]; then
    issues+=("Proof-sensitive tickets require a ## Verification Contract section.")
  fi

  if [[ "$section_present" == 'true' || "$required" == 'true' ]]; then
    if [[ "$completion_mode" != 'local_only' && "$completion_mode" != 'replay_allowed' && "$completion_mode" != 'target_runtime_required' ]]; then
      issues+=("Verification Contract requires Completion Mode to be one of local_only, replay_allowed, or target_runtime_required.")
    fi

    if [[ "$target_runtime" != 'windows' && "$target_runtime" != 'linux' && "$target_runtime" != 'macos' && "$target_runtime" != 'browser' && "$target_runtime" != 'device' ]]; then
      issues+=("Verification Contract requires Target Runtime to be one of windows, linux, macos, browser, or device.")
    fi

    if [[ "$required_proof_count" -lt 1 ]]; then
      issues+=("Verification Contract requires at least one Required Proof bullet.")
    fi

    if [[ "$disallowed_count" -lt 1 ]]; then
      issues+=("Verification Contract requires at least one Disallowed Substitutions bullet.")
    fi

    if _ticket_promises_live_platform_behavior "$ticket_json" && [[ "$completion_mode" == 'replay_allowed' ]]; then
      issues+=("Tickets that promise live platform behavior cannot set Verification Contract Completion Mode to replay_allowed.")
    fi
  fi

  if [[ "${#issues[@]}" -eq 0 ]]; then
    return 0
  fi

  printf '%s\n' "${issues[@]}"
}

_tickets_dependency_safe_order() {
  local tickets_json="$1"
  TICKETS_RENUMBER_FAILURE_REASON=""
  TICKETS_RENUMBER_BLOCKED_TICKET_IDS='[]'
  TICKETS_RENUMBER_REMAINING_DEP_IDS='[]'
  local ordered='[]'
  local remaining='[]'
  local ready='[]'
  local ready_ids='[]'
  local imported_ids='[]'

  if ! _tickets_validate_json "$tickets_json"; then
    return 1
  fi

  remaining=$(printf '%s' "$tickets_json" | jq -c '.')

  while [[ "$(printf '%s' "$remaining" | jq 'length')" -gt 0 ]]; do
    ready=$(printf '%s' "$remaining" | jq -c --argjson imported "$imported_ids" '
      [
        .[] as $ticket |
        select(([$ticket.dependencies[]? as $dep | select(($imported | index($dep)) == null)] | length) == 0) |
        $ticket
      ]
    ')

    if [[ "$(printf '%s' "$ready" | jq 'length')" -eq 0 ]]; then
      TICKETS_RENUMBER_FAILURE_REASON="dependency_cycle"
      TICKETS_RENUMBER_BLOCKED_TICKET_IDS=$(printf '%s' "$remaining" | jq -c '[.[] | .id]')
      TICKETS_RENUMBER_REMAINING_DEP_IDS=$(printf '%s' "$remaining" | jq -c '[.[] | .dependencies[]?] | unique')
      return 1
    fi

    ordered=$(_tickets_merge_arrays "$ordered" "$ready")
    ready_ids=$(printf '%s' "$ready" | jq -c '[.[].id]')
    imported_ids=$(jq -nc --argjson imported "$imported_ids" --argjson ready "$ready_ids" '($imported + $ready) | unique')
    remaining=$(printf '%s' "$remaining" | jq -c --argjson ready "$ready_ids" '
      [
        .[] as $ticket |
        select(($ready | index($ticket.id)) == null) |
        $ticket
      ]
    ')
  done

  printf '%s' "$ordered"
}

_tickets_renumber_dependency_safe_order() {
  local tickets_json="$1"
  local ordered=""
  local invalid_shape_count=""
  local duplicate_ids=""
  local missing_dependency_ids=""
  local missing_dependency_ticket_ids=""

  TICKETS_RENUMBER_FAILURE_REASON=""
  TICKETS_RENUMBER_BLOCKED_TICKET_IDS='[]'
  TICKETS_RENUMBER_REMAINING_DEP_IDS='[]'

  if ! _tickets_validate_json "$tickets_json"; then
    TICKETS_RENUMBER_FAILURE_REASON="invalid_ticket_shape_for_ordering"
    return 1
  fi

  if [[ "$(printf '%s' "$tickets_json" | jq -r 'type')" != "array" ]]; then
    TICKETS_RENUMBER_FAILURE_REASON="invalid_ticket_shape_for_ordering"
    return 1
  fi

  invalid_shape_count=$(printf '%s' "$tickets_json" | jq '
    [ .[]
      | select(
          (.id | type) != "number" or
          (.dependencies | type) != "array" or
          any(.dependencies[]?; type != "number")
        )
    ] | length
  ')
  if [[ "$invalid_shape_count" -gt 0 ]]; then
    TICKETS_RENUMBER_FAILURE_REASON="invalid_ticket_shape_for_ordering"
    return 1
  fi

  duplicate_ids=$(printf '%s' "$tickets_json" | jq '
    reduce .[] as $ticket ({};
      .[($ticket.id | tostring)] = ((.[($ticket.id | tostring)] // 0) + 1)
    )
    | to_entries
    | map(select(.value > 1) | (.key | tonumber))
  ')
  if [[ "$(printf '%s' "$duplicate_ids" | jq 'length')" -gt 0 ]]; then
    TICKETS_RENUMBER_FAILURE_REASON="invalid_ticket_shape_for_ordering"
    TICKETS_RENUMBER_BLOCKED_TICKET_IDS="$duplicate_ids"
    return 1
  fi

  missing_dependency_ids=$(printf '%s' "$tickets_json" | jq '
    . as $tickets
    | [ $tickets[].id ] as $ids
    | [ $tickets[]
        | .dependencies[]? as $dep
        | select(($ids | index($dep)) == null)
        | $dep
      ] | unique
  ')
  if [[ "$(printf '%s' "$missing_dependency_ids" | jq 'length')" -gt 0 ]]; then
    missing_dependency_ticket_ids=$(printf '%s' "$tickets_json" | jq '
      . as $tickets
      | [ $tickets[].id ] as $ids
      | [ $tickets[]
          | select(([.dependencies[]? as $dep | select(($ids | index($dep)) == null)] | length) > 0)
          | .id
        ] | unique
    ')
    TICKETS_RENUMBER_FAILURE_REASON="missing_dependency"
    TICKETS_RENUMBER_BLOCKED_TICKET_IDS="$missing_dependency_ticket_ids"
    TICKETS_RENUMBER_REMAINING_DEP_IDS="$missing_dependency_ids"
    return 1
  fi

  ordered_file="$(mktemp)"
  if _tickets_dependency_safe_order "$tickets_json" > "$ordered_file"; then
    ordered="$(cat "$ordered_file")"
    rm -f "$ordered_file"
  else
    rm -f "$ordered_file"
    return 1
  fi

  printf '%s' "$ordered" | jq '
    to_entries as $entries
    | ($entries | map({key: (.value.id | tostring), value: (.key + 1)}) | from_entries) as $id_map
    | [
        $entries[] |
        .value
        | .id as $old_id
        | .id = $id_map[($old_id | tostring)]
        | .dependencies = ((.dependencies // []) | map($id_map[(tostring)]))
      ]
  '
}

_tickets_validate_json() {
  local tickets_json="$1"
  printf '%s' "$tickets_json" | jq -e . > /dev/null 2>&1
}

_tickets_contract_issues() {
  local tickets_json="$1"
  local discipline="$2"
  local starting_id="$3"
  local issues=()
  local count expected_ids actual_ids mismatch_count missing_sections_count invalid_shape_count

  if ! _tickets_validate_json "$tickets_json"; then
    printf 'Returned content was not valid JSON.\n'
    return 0
  fi

  if [[ "$(printf '%s' "$tickets_json" | jq -r 'type')" != "array" ]]; then
    printf 'Returned JSON was not an array of tickets.\n'
    return 0
  fi

  count=$(printf '%s' "$tickets_json" | jq 'length')
  if [[ "$count" -eq 0 ]]; then
    printf 'Returned an empty ticket array for the selected discipline.\n'
    return 0
  fi

  mismatch_count=$(printf '%s' "$tickets_json" | jq --arg discipline "$discipline" '[.[] | select(.disciplines != [$discipline])] | length')
  if [[ "$mismatch_count" -gt 0 ]]; then
    issues+=("Every ticket must use disciplines: [\"$discipline\"] only.")
  fi

  invalid_shape_count=$(printf '%s' "$tickets_json" | jq '
    def allowed_disciplines:
      ["Research", "Cloud", "Architecture", "Database", "Core", "Backend", "Frontend", "DevOps", "Automation", "QA"];
    [
      .[] |
      select(
        (.id | type) != "number" or
        (.title | type) != "string" or
        (.title | length) == 0 or
        (.description | type) != "string" or
        (.disciplines | type) != "array" or
        (.disciplines | length) != 1 or
        (.disciplines[0] | type) != "string" or
        (.disciplines[0] as $discipline | ((allowed_disciplines | index($discipline)) == null)) or
        (.type as $type | (["Task", "Feature", "Bug"] | index($type)) == null) or
        (.size as $size | (["XS", "S", "M", "L", "XL"] | index($size)) == null) or
        (.priority as $priority | (["P0", "P1", "P2", "P3"] | index($priority)) == null) or
        (.dependencies | type) != "array"
      )
    ] | length
  ')
  if [[ "$invalid_shape_count" -gt 0 ]]; then
    issues+=("One or more tickets were missing required fields, used invalid enum values, or used non-canonical disciplines.")
  fi

  missing_sections_count=$(printf '%s' "$tickets_json" | jq '
    [
      .[] |
      select(
        (.description | contains("## Project Context") | not) or
        (.description | contains("## Ticket Context") | not) or
        (.description | contains("## Acceptance Criteria") | not)
      )
    ] | length
  ')
  if [[ "$missing_sections_count" -gt 0 ]]; then
    issues+=("Every ticket description must contain ## Project Context, ## Ticket Context, and ## Acceptance Criteria.")
  fi

  expected_ids=$(jq -cn --argjson start "$starting_id" --argjson count "$count" '[range($start; $start + $count)]')
  actual_ids=$(printf '%s' "$tickets_json" | jq -c '[.[].id]')
  if [[ "$actual_ids" != "$expected_ids" ]]; then
    issues+=("Ticket IDs must be sequential starting at $starting_id with no gaps or reordering.")
  fi

  if [[ "${#issues[@]}" -eq 0 ]]; then
    return 0
  fi

  printf '%s\n' "${issues[@]}"
}

_single_ticket_contract_issues() {
  local ticket_json="$1"
  local discipline="$2"
  local expected_id="$3"
  local ticket_array_json=""
  local quality_issues=""
  local contract_issues=""

  if ! _tickets_validate_json "$ticket_json"; then
    printf 'Returned content was not valid JSON.\n'
    return 0
  fi

  if [[ "$(printf '%s' "$ticket_json" | jq -r 'type')" != "object" ]]; then
    printf 'Returned JSON was not a single ticket object.\n'
    return 0
  fi

  ticket_array_json=$(printf '%s' "$ticket_json" | jq -cs '.')
  contract_issues=$(_tickets_contract_issues "$ticket_array_json" "$discipline" "$expected_id")
  quality_issues=$(_ticket_description_quality_issues "$ticket_json")

  if [[ -n "$contract_issues" && -n "$quality_issues" ]]; then
    printf '%s\n%s\n' "$contract_issues" "$quality_issues"
    return 0
  fi

  if [[ -n "$quality_issues" ]]; then
    printf '%s\n' "$quality_issues"
    return 0
  fi

  if [[ -n "$contract_issues" ]]; then
    printf '%s\n' "$contract_issues"
  fi
}

_ticket_description_quality_issues() {
  local ticket_json="$1"
  local description=""
  local project_idx=""
  local ticket_idx=""
  local acceptance_idx=""
  local verification_idx=""
  local verification_contract_idx=""
  local execution_policy_idx=""
  local dependency_gates_idx=""
  local project_body=""
  local ticket_body=""
  local acceptance_body=""
  local verification_body=""
  local acceptance_bullets=0
  local verification_lines=0
  local has_not_applicable=0
  local meaningful_lines=0
  local issues=()

  description=$(printf '%s' "$ticket_json" | jq -r '.description // ""')
  description=$(printf '%s' "$description" | tr -d '\r')

  project_idx=$(printf '%s\n' "$description" | awk '/^## Project Context[[:space:]]*$/{ print NR; exit }')
  ticket_idx=$(printf '%s\n' "$description" | awk '/^## Ticket Context[[:space:]]*$/{ print NR; exit }')
  acceptance_idx=$(printf '%s\n' "$description" | awk '/^## Acceptance Criteria[[:space:]]*$/{ print NR; exit }')
  verification_idx=$(printf '%s\n' "$description" | awk '/^## Local Verification[[:space:]]*$/{ print NR; exit }')
  verification_contract_idx=$(printf '%s\n' "$description" | awk '/^## Verification Contract[[:space:]]*$/{ print NR; exit }')
  execution_policy_idx=$(printf '%s\n' "$description" | awk '/^## Execution Policy[[:space:]]*$/{ print NR; exit }')
  dependency_gates_idx=$(printf '%s\n' "$description" | awk '/^## Dependency Gates[[:space:]]*$/{ print NR; exit }')

  if [[ -z "$project_idx" || -z "$ticket_idx" || -z "$acceptance_idx" || -z "$verification_idx" ]]; then
    issues+=("Ticket description quality requires all sections: ## Project Context, ## Ticket Context, ## Acceptance Criteria, ## Local Verification.")
  else
    if (( project_idx >= ticket_idx )) || (( ticket_idx >= acceptance_idx )) || (( acceptance_idx >= verification_idx )); then
      issues+=("Ticket description sections must appear in exact order: Project Context -> Ticket Context -> Acceptance Criteria -> Local Verification.")
    fi
    if [[ -n "$verification_contract_idx" ]] && (( verification_contract_idx <= verification_idx )); then
      issues+=("Ticket description sections must place ## Verification Contract after ## Local Verification.")
    fi
    if [[ -n "$execution_policy_idx" ]]; then
      if [[ -n "$verification_contract_idx" ]]; then
        if (( execution_policy_idx <= verification_contract_idx )); then
          issues+=("Ticket description sections must place ## Execution Policy after ## Verification Contract.")
        fi
      elif (( execution_policy_idx <= verification_idx )); then
        issues+=("Ticket description sections must place ## Execution Policy after ## Local Verification.")
      fi
    fi
    if [[ -n "$dependency_gates_idx" ]]; then
      if [[ -n "$execution_policy_idx" ]]; then
        if (( dependency_gates_idx <= execution_policy_idx )); then
          issues+=("Ticket description sections must place ## Dependency Gates after ## Execution Policy.")
        fi
      elif [[ -n "$verification_contract_idx" ]]; then
        if (( dependency_gates_idx <= verification_contract_idx )); then
          issues+=("Ticket description sections must place ## Dependency Gates after ## Verification Contract.")
        fi
      elif (( dependency_gates_idx <= verification_idx )); then
        issues+=("Ticket description sections must place ## Dependency Gates after ## Local Verification.")
      fi
    fi
  fi

  project_body=$(
    printf '%s\n' "$description" | awk -v section="## Project Context" '
      $0 == section { in_section=1; next }
      in_section && $0 ~ /^## / { in_section=0; exit }
      in_section { print }
    '
  )
  ticket_body=$(
    printf '%s\n' "$description" | awk -v section="## Ticket Context" '
      $0 == section { in_section=1; next }
      in_section && $0 ~ /^## / { in_section=0; exit }
      in_section { print }
    '
  )
  acceptance_body=$(
    printf '%s\n' "$description" | awk -v section="## Acceptance Criteria" '
      $0 == section { in_section=1; next }
      in_section && $0 ~ /^## / { in_section=0; exit }
      in_section { print }
    '
  )
  verification_body=$(
    printf '%s\n' "$description" | awk -v section="## Local Verification" '
      $0 == section { in_section=1; next }
      in_section && $0 ~ /^## / { in_section=0; exit }
      in_section { print }
    '
  )

  acceptance_bullets=$(printf '%s\n' "$acceptance_body" | awk '
    /^\s*[-*]\s+/ {
      line=$0
      gsub(/^\s*[-*]\s*/, "", line)
      if (tolower(line) ~ /^(todo|tbd|details pending|placeholder|to be decided|to be determined|implement this ticket|implement as needed|improve as needed)$/) {
        next
      }
      if (length(line) > 6) {
        count++
      }
    }
    END { print count+0 }
  ')

  verification_lines=$(printf '%s\n' "$verification_body" | awk '
    function is_placeholder(text) {
      return (tolower(text) ~ /^(todo|tbd|details pending|placeholder|to be decided|to be determined|implement this ticket|not available|n\/a|na)$/);
    }
    /^\s*[-*]\s+/ {
      line=$0
      gsub(/^\s*[-*]\s*/, "", line)
      if (tolower(line) ~ /^not applicable for this ticket:/) {
        if (length(line) > 28) {
          found_not_applicable=1
        }
        next
      }
      if (!is_placeholder(tolower(line)) && length(line) > 8) {
        count++
      }
    }
    END {
      if (count > 0) {
        print 1
      } else if (found_not_applicable == 1) {
        print 2
      } else {
        print 0
      }
    }
  ')

  if [[ "$verification_lines" == "0" ]]; then
    issues+=("Ticket description quality requires a concrete Local Verification line, or a non-applicable fallback: \"Not applicable for this ticket: ...\".")
  fi

  if [[ "$acceptance_bullets" -lt 2 ]]; then
    issues+=("Ticket description quality requires at least 2 concrete Acceptance Criteria bullet items.")
  fi

  meaningful_lines=$(printf '%s\n' "$description" | awk '
    {
      gsub(/\r/, "", $0)
    }
    /^## / { next }
    /^[[:space:]]*$/ { next }
    {
      line=tolower($0)
      gsub(/^[[:space:]]+|[[:space:]]+$/, "", line)
      if (line == "" || line == "todo" || line == "tbd" || line == "details pending" || line == "placeholder" || line ~ /implement as needed|as needed/) {
        next
      }
      if (length(line) > 5) {
        count++
      }
    }
    END { print count+0 }
  ')

  if [[ "$meaningful_lines" -lt 4 ]]; then
    issues+=("Ticket description quality needs non-placeholder detail density in the body sections.")
  fi

  if [[ "$verification_lines" == "2" ]]; then
    has_not_applicable=1
  fi

  if (( has_not_applicable == 1 )); then
    if ! printf '%s\n' "$verification_body" | awk '
      /^\s*[-*]\s+Not applicable for this ticket:/ {
        line=$0
        if (length(line) > 45) {
          exit 0
        }
      }
      END { exit 1 }
    '; then
      issues+=("Local Verification fallback requires a non-applicable line with brief rationale.")
    fi
  fi

  if [[ -z "$project_body" || -z "$ticket_body" || -z "$acceptance_body" || -z "$verification_body" ]]; then
    issues+=("All ticket sections must contain non-empty body text.")
  fi

  if [[ "${#project_body}" -lt 6 || "${#ticket_body}" -lt 8 || "${#acceptance_body}" -lt 6 ]]; then
    issues+=("Ticket description sections should not be placeholder-only; include meaningful details.")
  fi

  local verification_contract_issues=""
  verification_contract_issues=$(_ticket_verification_contract_issues "$ticket_json")
  if [[ -n "$verification_contract_issues" ]]; then
    while IFS= read -r issue; do
      [[ -n "$issue" ]] || continue
      issues+=("$issue")
    done <<< "$verification_contract_issues"
  fi

  local execution_policy_issues=""
  execution_policy_issues=$(_ticket_execution_policy_issues "$ticket_json")
  if [[ -n "$execution_policy_issues" ]]; then
    while IFS= read -r issue; do
      [[ -n "$issue" ]] || continue
      issues+=("$issue")
    done <<< "$execution_policy_issues"
  fi

  local dependency_gate_issues=""
  dependency_gate_issues=$(_ticket_dependency_gate_issues "$ticket_json")
  if [[ -n "$dependency_gate_issues" ]]; then
    while IFS= read -r issue; do
      [[ -n "$issue" ]] || continue
      issues+=("$issue")
    done <<< "$dependency_gate_issues"
  fi

  if [[ "${#issues[@]}" -eq 0 ]]; then
    return 0
  fi

  printf 'Ticket description quality issues: %s\n' "${issues[@]}"
}

_tickets_validate_shape() {
  local tickets_json="$1"
  printf '%s' "$tickets_json" | jq -e '
    def allowed_disciplines:
      ["Research", "Cloud", "Architecture", "Database", "Core", "Backend", "Frontend", "DevOps", "Automation", "QA"];
    type == "array" and
    all(.[];
      (.id | type) == "number" and
      (.title | type) == "string" and
      (.title | length) > 0 and
      (.description | type) == "string" and
      (.disciplines | type) == "array" and
      (.disciplines | length) == 1 and
      (.disciplines[0] | type) == "string" and
      (.disciplines[0] as $discipline | ((allowed_disciplines | index($discipline)) != null)) and
      (.type as $type | (["Task", "Feature", "Bug"] | index($type)) != null) and
      (.size as $size | (["XS", "S", "M", "L", "XL"] | index($size)) != null) and
      (.priority as $priority | (["P0", "P1", "P2", "P3"] | index($priority)) != null) and
      (.dependencies | type) == "array" and
      (.description | contains("## Project Context")) and
      (.description | contains("## Ticket Context")) and
      (.description | contains("## Acceptance Criteria"))
    )
  ' > /dev/null 2>&1
}

_tickets_ids_are_sequential() {
  local tickets_json="$1"
  local starting_id="$2"
  local count expected_ids actual_ids

  count=$(printf '%s' "$tickets_json" | jq 'length')
  expected_ids=$(jq -cn --argjson start "$starting_id" --argjson count "$count" '[range($start; $start + $count)]')
  actual_ids=$(printf '%s' "$tickets_json" | jq -c '[.[].id]')
  [[ "$actual_ids" == "$expected_ids" ]]
}

_tickets_dependencies_are_valid() {
  local tickets_json="$1"
  printf '%s' "$tickets_json" | jq -e '
    [.[].id] as $ids
    | all(.[]; all(.dependencies[]?; ($ids | index(.)) != null))
  ' > /dev/null 2>&1
}

_tickets_queue_contract_issues() {
  local tickets_json="$1"
  local issues=()
  local quality_issues=""

  if ! _tickets_validate_json "$tickets_json"; then
    printf 'Returned content was not valid JSON.\n'
    return 0
  fi

  if [[ "$(printf '%s' "$tickets_json" | jq -r 'type')" != "array" ]]; then
    printf 'Returned JSON was not an array of tickets.\n'
    return 0
  fi

  if ! _tickets_validate_shape "$tickets_json"; then
    issues+=("Queue contains one or more tickets with invalid schema fields, non-canonical disciplines, or missing required sections.")
  fi

  if ! _tickets_ids_are_sequential "$tickets_json" "1"; then
    issues+=("Queue ticket IDs must be sequential starting at 1 with no gaps.")
  fi

  if ! _tickets_dependencies_are_valid "$tickets_json"; then
    issues+=("Queue dependencies must reference existing ticket IDs after any renumbering.")
  fi

  while IFS= read -r ticket_json; do
    [[ -n "$ticket_json" ]] || continue
    quality_issues=$(_ticket_description_quality_issues "$ticket_json")
    if [[ -n "$quality_issues" ]]; then
      issues+=("Ticket #$(printf '%s' "$ticket_json" | jq -r '.id'): ${quality_issues#Ticket description quality issues: }")
    fi
  done < <(printf '%s' "$tickets_json" | jq -c '.[]')

  if [[ "${#issues[@]}" -eq 0 ]]; then
    return 0
  fi

  printf '%s\n' "${issues[@]}"
}

_planning_flags_contract_issues() {
  local flags_json="$1"
  local require_slice="${2:-0}"
  local invalid_count

  if ! _tickets_validate_json "$flags_json"; then
    printf 'Returned flags were not valid JSON.\n'
    return 0
  fi

  if [[ "$(printf '%s' "$flags_json" | jq -r 'type')" != "array" ]]; then
    printf 'Returned flags were not an array.\n'
    return 0
  fi

  invalid_count=$(printf '%s' "$flags_json" | jq --argjson require_slice "$require_slice" '
    [
      .[] |
      select(
        if type != "object" then
          true
        else
          (.kind | type) != "string" or
          (.kind as $kind | (["missing_counterpart", "weak_ticket", "overlap", "scope_risk", "timing_risk"] | index($kind)) == null) or
          (.summary | type) != "string" or
          (.summary | length) == 0 or
          (.details | type) != "string" or
          (.details | length) == 0 or
          ($require_slice == 1 and (
            (has("slice") | not) or
            (.slice | type) != "string" or
            (.slice | gsub("\\s"; "") | length) == 0
          )) or
          (has("slice") and (
            (.slice | type) != "string" or
            (.slice | gsub("\\s"; "") | length) == 0
          )) or
          (has("ticket_ids") and ((.ticket_ids | type) != "array" or ([.ticket_ids[]? | select(type != "number")] | length) > 0))
        end
      )
    ] | length
  ')

  if [[ "$invalid_count" -gt 0 ]]; then
    if [[ "$require_slice" == "1" ]]; then
      printf 'Every flag must include valid kind, summary, details, and slice. ticket_ids must be an array of numbers when present.\n'
    else
      printf 'Every flag must include valid kind, summary, and details. ticket_ids must be an array of numbers when present.\n'
    fi
  fi
}

_ticket_flags_contract_issues() {
  local flags_json="$1"
  _planning_flags_contract_issues "$flags_json" "0"
}

_slice_result_contract_issues() {
  local result_json="$1"
  local discipline="$2"
  local issues=()
  local slices_json flags_json slice_issues flag_issues unknown_slice_count

  if ! _tickets_validate_json "$result_json"; then
    printf 'Returned content was not valid JSON.\n'
    return 0
  fi

  if [[ "$(printf '%s' "$result_json" | jq -r 'type')" != "object" ]]; then
    printf 'Returned JSON was not an object.\n'
    return 0
  fi

  if ! printf '%s' "$result_json" | jq -e '
    (.slices | type == "array")
    and (.flags | type == "array")
  ' > /dev/null 2>&1; then
    printf 'Slice response must include slices and flags arrays.\n'
    return 0
  fi

  slices_json=$(printf '%s' "$result_json" | jq -c '.slices')
  flags_json=$(printf '%s' "$result_json" | jq -c '.flags')

  if ! _slices_validate_json "$slices_json"; then
    issues+=("Slice response contained invalid slice objects.")
  elif [[ "$(printf '%s' "$slices_json" | jq 'length')" -eq 0 ]]; then
    issues+=("Slice response must include at least one ${discipline} slice.")
  elif ! printf '%s' "$slices_json" | jq -e --arg discipline "$discipline" 'all(.[]; .discipline == $discipline)' > /dev/null 2>&1; then
    issues+=("Every returned slice must stay in discipline ${discipline}.")
  fi

  flag_issues=$(_planning_flags_contract_issues "$flags_json" "1")
  if [[ -n "$flag_issues" ]]; then
    issues+=("$flag_issues")
  fi

  unknown_slice_count=$(printf '%s' "$result_json" | jq '
    (.slices | map(.slice)) as $slice_names
    | [.flags[] | select(type == "object") | select((.slice as $slice | ($slice_names | index($slice))) == null)] | length
  ')
  if [[ "$unknown_slice_count" -gt 0 ]]; then
    issues+=("Every slice flag must reference one of the returned slice names.")
  fi

  if [[ "${#issues[@]}" -eq 0 ]]; then
    return 0
  fi

  printf '%s\n' "${issues[@]}"
}

_ticket_result_contract_issues() {
  local result_json="$1"
  local discipline="$2"
  local expected_id="$3"
  local existing_ticket_ids_json="${4:-[]}"
  local issues=()
  local ticket_json flags_json ticket_issues flag_issues invalid_overlap_ticket_ids
  local overlap_flags_file="" overlap_ids_file=""

  if ! _tickets_validate_json "$result_json"; then
    printf 'Returned content was not valid JSON.\n'
    return 0
  fi

  if [[ "$(printf '%s' "$result_json" | jq -r 'type')" != "object" ]]; then
    printf 'Returned JSON was not an object.\n'
    return 0
  fi

  if ! printf '%s' "$result_json" | jq -e '
    (.ticket | type == "object")
    and (.flags | type == "array")
  ' > /dev/null 2>&1; then
    printf 'Ticket response must include ticket and flags fields.\n'
    return 0
  fi

  ticket_json=$(printf '%s' "$result_json" | jq -c '.ticket')
  flags_json=$(printf '%s' "$result_json" | jq -c '.flags')

  ticket_issues=$(_single_ticket_contract_issues "$ticket_json" "$discipline" "$expected_id")
  if [[ -n "$ticket_issues" ]]; then
    issues+=("$ticket_issues")
  fi

  flag_issues=$(_ticket_flags_contract_issues "$flags_json")
  if [[ -n "$flag_issues" ]]; then
    issues+=("$flag_issues")
  fi

  overlap_flags_file=$(mktemp) || return 1
  overlap_ids_file=$(mktemp) || { rm -f "$overlap_flags_file"; return 1; }
  printf '%s\n' "$flags_json" > "$overlap_flags_file"
  printf '%s\n' "$existing_ticket_ids_json" > "$overlap_ids_file"
  invalid_overlap_ticket_ids=$(jq -nc \
    --slurpfile flags "$overlap_flags_file" \
    --slurpfile existing_ids "$overlap_ids_file" '
    [
      $flags[0][]
      | select(type == "object")
      | select(.kind == "overlap")
      | .ticket_ids as $ticket_ids
      | select(($ticket_ids | type) == "array")
      | $ticket_ids[] as $ticket_id
      | select(($existing_ids[0] | index($ticket_id)) == null)
      | $ticket_id
    ]
    | unique
  ')
  rm -f "$overlap_flags_file" "$overlap_ids_file"
  if [[ "$(printf '%s' "$invalid_overlap_ticket_ids" | jq 'length')" -gt 0 ]]; then
    issues+=("Overlap flag ticket_ids must reference existing earlier tickets; invalid IDs: $(printf '%s' "$invalid_overlap_ticket_ids" | jq -r 'map(tostring) | join(", ")').")
  fi

  if [[ "${#issues[@]}" -eq 0 ]]; then
    return 0
  fi

  printf '%s\n' "${issues[@]}"
}

_grouped_flags_contract_issues() {
  local groups_json="$1"
  local invalid_count

  if ! _tickets_validate_json "$groups_json"; then
    printf 'Returned grouped flags were not valid JSON.\n'
    return 0
  fi

  if [[ "$(printf '%s' "$groups_json" | jq -r 'type')" != "array" ]]; then
    printf 'Returned grouped flags were not an array.\n'
    return 0
  fi

  invalid_count=$(printf '%s' "$groups_json" | jq '
    [
      .[] |
      select(
        (.discipline | type) != "string" or
        (.discipline | gsub("\\s"; "") | length) == 0 or
        (.slice | type) != "string" or
        (.slice | gsub("\\s"; "") | length) == 0 or
        (.flags | type) != "array"
      )
    ] | length
  ')
  if [[ "$invalid_count" -gt 0 ]]; then
    printf 'Every grouped flags entry must include non-empty discipline, slice, and flags fields.\n'
    return 0
  fi

  invalid_count=$(printf '%s' "$groups_json" | jq '
    [
      .[] |
      (.flags // [])[] |
      select(
        (.kind | type) != "string" or
        (.kind as $kind | (["missing_counterpart", "weak_ticket", "overlap", "scope_risk", "timing_risk"] | index($kind)) == null) or
        (.summary | type) != "string" or
        (.summary | length) == 0 or
        (.details | type) != "string" or
        (.details | length) == 0 or
        (has("ticket_ids") and ((.ticket_ids | type) != "array" or ([.ticket_ids[]? | select(type != "number")] | length) > 0))
      )
    ] | length
  ')
  if [[ "$invalid_count" -gt 0 ]]; then
    printf 'Every grouped flag must include valid kind, summary, and details. ticket_ids must be an array of numbers when present.\n'
  fi
}

_grouped_flags_template_from_slices() {
  local slices_json="$1"
  printf '%s' "$slices_json" | jq '
    [ .[] | {discipline: .discipline, slice: .slice, flags: []} ]
  '
}

_grouped_flags_merge() {
  local base_groups="$1"
  local incoming_groups="$2"
  local incoming_file=""

  incoming_file=$(mktemp) || return 1
  printf '%s\n' "$incoming_groups" > "$incoming_file"
  printf '%s' "$base_groups" | jq --slurpfile incoming "$incoming_file" '
    reduce $incoming[0][]? as $extra (
      .;
      if any(.[]; .discipline == $extra.discipline and .slice == $extra.slice) then
        map(
          if .discipline == $extra.discipline and .slice == $extra.slice then
            .flags = ((.flags // []) + ($extra.flags // []))
          else
            .
          end
        )
      else
        . + [{
          discipline: $extra.discipline,
          slice: $extra.slice,
          flags: ($extra.flags // [])
        }]
      end
    )
    | map(
      .flags |= unique_by(
        (.kind // "")
        + "\u0000" + (.summary // "")
        + "\u0000" + (.details // "")
        + "\u0000" + (((.ticket_ids // []) | map(tostring) | join(",")))
      )
    )
  '
  local status=$?
  rm -f "$incoming_file"
  return "$status"
}

_slice_flag_groups_from_result() {
  local discipline="$1"
  local slices_json="$2"
  local flags_json="$3"
  local flags_file=""

  flags_file=$(mktemp) || return 1
  printf '%s\n' "$flags_json" > "$flags_file"
  printf '%s' "$slices_json" | jq --arg discipline "$discipline" --slurpfile flags "$flags_file" '
    [
      .[]
      | .slice as $slice_name
      | {
          discipline: $discipline,
          slice: $slice_name,
          flags: [
            $flags[0][]
            | select(.slice == $slice_name)
            | del(.slice)
          ]
      }
    ]
  '
  local status=$?
  rm -f "$flags_file"
  return "$status"
}

_slice_link_flag_groups_from_result() {
  local slices_json="$1"
  local flags_json="$2"
  local flags_file=""

  flags_file=$(mktemp) || return 1
  printf '%s\n' "$flags_json" > "$flags_file"
  printf '%s' "$slices_json" | jq --slurpfile flags "$flags_file" '
    [
      .[]
      | . as $slice
      | {
          discipline: $slice.discipline,
          slice: $slice.slice,
          flags: [
            $flags[0][]
            | select(.slice == $slice.slice)
            | del(.slice)
          ]
      }
    ]
  '
  local status=$?
  rm -f "$flags_file"
  return "$status"
}

_slice_flag_groups_for_json() {
  local slices_json="$1"
  printf '%s' "$slices_json" | jq '
    def owned_scope_text($text):
      [
        ($text | ascii_downcase)
        | splits("[\\n.;,]+|\\b(and|but|however|while|although|whereas)\\b")
        | gsub("^\\s+|\\s+$"; "")
        | gsub("^[-*]\\s+"; "")
        | select(length > 0)
        | select(
            test("\\b(do not|does not|must not|should not|cannot|can.?t|never|not responsible for|without|avoid(s|ed|ing)?|exclude(s|d|ing)?|out of scope|outside (this|the) ticket|free of)\\b|^no\\b|\\b(has|have|with|requires?|[a-z]+s?) no\\b")
            | not
          )
      ]
      | join("\\n");

    def slice_text($item):
      (($item.slice // "") | ascii_downcase);

    def raw_scope_text($item):
      ((($item.slice // "") + "\n" + ($item.context // "")) | ascii_downcase);

    def scope_text($item):
      (raw_scope_text($item) | owned_scope_text(.));

    def workflow_markers($item):
      [
        if (scope_text($item) | test("bootstrap|foundation|shell|app shell|runtime")) then "bootstrap" else empty end,
        if (scope_text($item) | test("open|load|import|ingest|capture|collect|select|upload|input|intake")) then "input" else empty end,
        if (scope_text($item) | test("search|filter|sort|browse|list|discover|lookup|query")) then "discovery" else empty end,
        if (scope_text($item) | test("view|display|visual|dashboard|report|chart|table|screen|page")) then "display" else empty end,
        if (scope_text($item) | test("create|edit|update|modify|configure|manage|compose|author|approve|workflow|controls?")) then "mutation" else empty end,
        if (scope_text($item) | test("run|execute|process|calculate|transform|sync|integrat|generate|orchestrat|pipeline|job|worker|preview|playback|trigger")) then "processing" else empty end,
        if (scope_text($item) | test("review|test|verify|validate|audit|inspect|simulate")) then "validation" else empty end,
        if (scope_text($item) | test("save|publish|deploy|release|deliver|archive|download|output|export")) then "delivery" else empty end
      ] | unique;

    def has_ui_surface_terms($item):
      (
        scope_text($item)
        | test("(\\bui\\b|\\bwindow\\b|\\bdialog\\b|\\bscreen\\b|\\beditor\\b|user-visible|user-facing|visual surface|\\bpanel\\b|\\btoolbar\\b|\\bmenu\\b|\\bform\\b|\\bbutton\\b|controls?|dashboard|page|view|drag-and-drop)")
      );

    def has_owned_runtime_integration($item):
      (
        scope_text($item)
        | test("((wire|connect|integrat|bind|route|hand off|invoke|call|drive|trigger|back(ed)? by|own)[^\\n.]{0,100}(controller|service|adapter|backend|api|store|domain|queue|orchestrat|backing implementation|preview behavior|export pipeline|render (path|pipeline)|external (command|process)|external [a-z0-9_-]+ process|subprocess|child process)|(controller|service|adapter|backend|api|store|domain|queue|orchestrat|backing implementation|preview behavior|export pipeline|render (path|pipeline)|external (command|process)|external [a-z0-9_-]+ process|subprocess|child process)[^\\n.]{0,100}(wire|connect|integrat|bind|route|invoke|drive|trigger|own))")
      );

    def has_ui_runtime_mix($item):
      (has_ui_surface_terms($item) and has_owned_runtime_integration($item));

    def has_async_or_status($item):
      (
        scope_text($item)
        | test("(\\basync|background (job|worker|process|task)|progress (updates?|reporting|tracking|state)|retr(y|ies|ying)|cancel(l?ation|able)?|live status( updates?| messages?)?|status updates?)")
      );

    [
      .[]
      | . as $item
      | (workflow_markers($item)) as $markers
      | select(
          ((raw_scope_text($item) | test("combines|both|multiple|shared|same screen|same view|end-to-end|\\band\\b")))
          and (($markers | length) >= 2)
        )
      | {
          discipline: $item.discipline,
          slice: $item.slice,
          flags: (
            [
              {
                kind: "scope_risk",
                summary: "Slice combines multiple workflow endpoints",
                details: "Split this slice into one workflow endpoint when possible so downstream tickets do not absorb neighboring concerns."
              }
            ]
            + [
              if (has_ui_runtime_mix($item) or has_async_or_status($item)) then
                {
                  kind: "timing_risk",
                  summary: "Slice likely needs a larger execution budget or narrower split",
                  details:
                    (if has_ui_runtime_mix($item) and has_async_or_status($item) then
                       "This slice mixes user-visible controls with runtime wiring and also calls out async progress, retry, cancel, or status behavior. Bias the downstream ticket size upward or split it more narrowly."
                     elif has_ui_runtime_mix($item) then
                       "This slice mixes user-visible controls or workflow UI with runtime wiring. Bias the downstream ticket size upward or split it more narrowly."
                     else
                       "This slice calls out async progress, retry, cancel, or status behavior. Bias the downstream ticket size upward instead of treating it as narrow UI follow-through."
                     end)
                }
              else
                empty
              end
            ]
          )
        }
    ]
  '
}

_ticket_timing_risk_flags_json() {
  local ticket_json="$1"

  printf '%s' "$ticket_json" | jq '
    def owned_scope_text($text):
      [
        ($text | ascii_downcase)
        | splits("[\\n.;,]+|\\b(and|but|however|while|although|whereas)\\b")
        | gsub("^\\s+|\\s+$"; "")
        | gsub("^[-*]\\s+"; "")
        | select(length > 0)
        | select(
            test("\\b(do not|does not|must not|should not|cannot|can.?t|never|not responsible for|without|avoid(s|ed|ing)?|exclude(s|d|ing)?|out of scope|outside (this|the) ticket|free of)\\b|^no\\b|\\b(has|have|with|requires?|[a-z]+s?) no\\b")
            | not
          )
      ]
      | join("\\n");

    def scope_text:
      (
        (if ((.title // null) | type) == "string" then .title else "" end)
        + "\n"
        + (
          (
            try ((.description // "") | capture("(?s)## Ticket Context\\n(?<body>.*?)(\\n## |$)").body)
            catch ""
          ) // ""
        )
      ) | owned_scope_text(.);

    def has_ui_surface_terms:
      (
        scope_text
        | test("(\\bui\\b|\\bwindow\\b|\\bdialog\\b|\\bscreen\\b|\\beditor\\b|user-visible|user-facing|visual surface|\\bpanel\\b|\\btoolbar\\b|\\bmenu\\b|\\bform\\b|\\bbutton\\b|controls?|dashboard|page|view|drag-and-drop)")
      );

    def has_owned_runtime_integration:
      (
        scope_text
        | test("((wire|connect|integrat|bind|route|hand off|invoke|call|drive|trigger|back(ed)? by|own)[^\\n.]{0,100}(controller|service|adapter|backend|api|store|domain|queue|orchestrat|backing implementation|preview behavior|export pipeline|render (path|pipeline)|external (command|process)|external [a-z0-9_-]+ process|subprocess|child process)|(controller|service|adapter|backend|api|store|domain|queue|orchestrat|backing implementation|preview behavior|export pipeline|render (path|pipeline)|external (command|process)|external [a-z0-9_-]+ process|subprocess|child process)[^\\n.]{0,100}(wire|connect|integrat|bind|route|invoke|drive|trigger|own))")
      );

    def has_ui_runtime_mix:
      (has_ui_surface_terms and has_owned_runtime_integration);

    def has_async_or_status:
      (
        scope_text
        | test("(\\basync|background (job|worker|process|task)|progress (updates?|reporting|tracking|state)|retr(y|ies|ying)|cancel(l?ation|able)?|live status( updates?| messages?)?|status updates?)")
      );

    def has_external_process_and_tests:
      (
        (scope_text | test("((orchestrat|spawn|launch|manage|supervise|stream|communicat)[^\\n.]{0,80}(subprocess|external process|external [a-z0-9_-]+ process|child process|external command)|(subprocess|external process|external [a-z0-9_-]+ process|child process|external command)[^\\n.]{0,80}(orchestrat|spawn|launch|manage|supervise|stream|communicat))"))
        and (scope_text | test("(test harness|verification harness|integration tests?|end-to-end tests?|smoke harness|test fixture)"))
      );

    ([
      if has_ui_runtime_mix then "user-facing UI plus explicit runtime integration" else empty end,
      if has_async_or_status then "explicit asynchronous lifecycle handling" else empty end,
      if has_external_process_and_tests then "external-process orchestration plus its verification harness" else empty end
    ] | unique) as $reasons
    | if ($reasons | length) > 0 then
        [
        {
          kind: "timing_risk",
          summary: "Ticket owns execution-heavy integration or lifecycle work",
          details: ("Owned timing complexity: " + ($reasons | join("; ")) + ". Consider one size tier upward or split the owned scope more narrowly.")
        }
        ]
      else
        []
      end
  '
}

_grouped_flags_select_slice_group() {
  local groups_json="$1"
  local discipline="$2"
  local slice_name="$3"

  printf '%s' "$groups_json" | jq -c --arg discipline "$discipline" --arg slice "$slice_name" '
    (map(select(.discipline == $discipline and .slice == $slice))[0])
    // {discipline: $discipline, slice: $slice, flags: []}
  '
}

_grouped_flags_flat_entries() {
  local groups_json="$1"
  printf '%s' "$groups_json" | jq '
    [
      .[] as $group
      | ($group.flags // [])[]
      | . + {discipline: $group.discipline, slice: $group.slice}
    ]
  '
}

_render_grouped_flag_section() {
  local flat_entries_json="$1"
  local filter_expr="$2"
  local empty_text="$3"
  local count

  count=$(printf '%s' "$flat_entries_json" | jq "$filter_expr | length")
  if [[ "$count" -gt 0 ]]; then
    printf '%s' "$flat_entries_json" | jq -r "${filter_expr}[] | (
      if ((.ticket_ids // []) | length) > 0 then
        \" (slice: \" + .slice + \"; tickets: \" + ((((.ticket_ids // []) | map(\"#\" + tostring)) | join(\", \"))) + \")\"
      else
        \" (slice: \" + .slice + \")\"
      end
    ) as \$refs | \"- [\" + (.discipline // \"General\") + \"] \" + .summary + \$refs + \": \" + .details"
    printf '\n'
  else
    printf -- '- %s\n\n' "$empty_text"
  fi
}

_render_ticket_grouped_flags_markdown() {
  local groups_json="$1"
  local output_file="$2"
  local flat_entries_json
  local flag_count

  flat_entries_json=$(_grouped_flags_flat_entries "$groups_json")
  flag_count=$(printf '%s' "$flat_entries_json" | jq 'length')

  {
    printf '# Ticket Flags\n\n'

    printf '## Coverage Warnings\n\n'
    if [[ "$flag_count" -gt 0 ]]; then
      printf -- '- Ticket raised %s internal concern(s) while generating tickets.\n\n' "$flag_count"
    else
      printf -- '- Ticket found no internal concerns while generating tickets.\n\n'
    fi

    printf '## Missing Counterparts\n\n'
    _render_grouped_flag_section "$flat_entries_json" 'map(select(.kind == "missing_counterpart"))' "No missing counterparts flagged."

    printf '## Weak Tickets\n\n'
    _render_grouped_flag_section "$flat_entries_json" 'map(select(.kind == "weak_ticket"))' "No weak tickets flagged."

    printf '## Overlap Or Scope Risks\n\n'
    _render_grouped_flag_section "$flat_entries_json" 'map(select(.kind == "overlap" or .kind == "scope_risk"))' "No overlap or scope risks flagged."

    printf '## Timing Risks\n\n'
    _render_grouped_flag_section "$flat_entries_json" 'map(select(.kind == "timing_risk"))' "No timing risks flagged."
  } > "$output_file"
}

_render_slice_grouped_flags_markdown() {
  local groups_json="$1"
  local output_file="$2"
  local flat_entries_json
  local flag_count

  flat_entries_json=$(_grouped_flags_flat_entries "$groups_json")
  flag_count=$(printf '%s' "$flat_entries_json" | jq 'length')

  {
    printf '# Slice Flags\n\n'

    printf '## Coverage Warnings\n\n'
    if [[ "$flag_count" -gt 0 ]]; then
      printf -- '- Slice analysis raised %s planning concern(s) before ticket generation.\n\n' "$flag_count"
    else
      printf -- '- Slice analysis found no planning concerns before ticket generation.\n\n'
    fi

    printf '## Missing Counterparts\n\n'
    _render_grouped_flag_section "$flat_entries_json" 'map(select(.kind == "missing_counterpart"))' "No missing counterparts flagged."

    printf '## Weak Or Broad Slices\n\n'
    _render_grouped_flag_section "$flat_entries_json" 'map(select(.kind == "weak_ticket"))' "No weak or broad slices flagged."

    printf '## Overlap Or Scope Risks\n\n'
    _render_grouped_flag_section "$flat_entries_json" 'map(select(.kind == "overlap" or .kind == "scope_risk"))' "No overlap or scope risks flagged."

    printf '## Timing Risks\n\n'
    _render_grouped_flag_section "$flat_entries_json" 'map(select(.kind == "timing_risk"))' "No timing risks flagged."
  } > "$output_file"
}
