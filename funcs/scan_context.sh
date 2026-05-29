#!/usr/bin/env bash
# scan_context.sh — project_context scaffolding and scan metadata helpers

if [[ -n "${_SCAN_CONTEXT_SH_LOADED:-}" ]]; then
  return 0
fi
_SCAN_CONTEXT_SH_LOADED=1

_project_context_default_current_state_notes() {
  cat <<'EOF'
No additional user context provided yet.
EOF
}

_project_context_default_constraints() {
  cat <<'EOF'
- Timeline / milestone: not provided
- Team / ownership: not provided
- Integration / compliance notes: not provided
- Non-goals / out of scope: not provided
EOF
}

_project_context_default_planning_notes() {
  cat <<'EOF'
Add details the repository scan cannot infer, such as delivery intent, rollout constraints, domain assumptions, or how aggressively existing code may be replaced.
EOF
}

_scan_metadata_json_array_from_lines() {
  jq -Rcs 'split("\n") | map(gsub("^[[:space:]-]*"; "") | gsub("[[:space:]]+$"; "")) | map(select(length > 0 and (test("^[0-9]+$") | not)))'
}

_scan_findings_line_values() {
  local findings="$1"
  local label_regex="$2"

  printf '%s\n' "$findings" | awk -v label_regex="$label_regex" '
    BEGIN { IGNORECASE = 1 }
    /^#+/ { next }
    $0 ~ label_regex {
      line = $0
      sub(/^[[:space:]-]*/, "", line)
      sub(/^\*\*[^*]+\*\*:[[:space:]]*/, "", line)
      sub(/^[^:]+:[[:space:]]*/, "", line)
      print line
    }
  '
}

_scan_findings_backtick_values() {
  local findings="$1"

  printf '%s\n' "$findings" | awk '
    {
      line = $0
      while (match(line, /`[^`]+`/)) {
        value = substr(line, RSTART + 1, RLENGTH - 2)
        if (value ~ /[/\\.]|package.json|README|Makefile|Dockerfile|Gemfile|Cargo.toml|pyproject.toml/) {
          print value
        }
        line = substr(line, RSTART + RLENGTH)
      }
    }
  '
}

_scan_findings_classification() {
  local findings="$1"
  local line=""
  local lower=""

  line="$(_scan_findings_line_values "$findings" "classification" | head -n 1)"
  lower="${line,,}"
  case "$lower" in
    *greenfield*) printf 'greenfield' ;;
    *existing*prototype*) printf 'existing prototype' ;;
    *mature*existing*system*) printf 'mature existing system' ;;
    *) printf 'existing prototype' ;;
  esac
}

_write_scan_metadata() {
  local scan_findings="$1"
  local output_file="$2"
  local classification=""
  local evidence_json="[]"
  local key_files_json="[]"
  local missing_json="[]"
  local constraints_json="[]"
  local verification_json="[]"

  classification="$(_scan_findings_classification "$scan_findings")"
  evidence_json="$(_scan_findings_line_values "$scan_findings" "evidence|planning implication|files scanned|maturity signal" | _scan_metadata_json_array_from_lines)"
  key_files_json="$(_scan_findings_backtick_values "$scan_findings" | _scan_metadata_json_array_from_lines)"
  missing_json="$(_scan_findings_line_values "$scan_findings" "missing|absent|not configured|gap|foundation" | _scan_metadata_json_array_from_lines)"
  constraints_json="$(_scan_findings_line_values "$scan_findings" "constraint|risk|non-goal" | _scan_metadata_json_array_from_lines)"
  verification_json="$(_scan_findings_line_values "$scan_findings" "verification|test command|check command|lint|test" | _scan_metadata_json_array_from_lines)"

  jq -n \
    --arg classification "$classification" \
    --argjson evidence "$evidence_json" \
    --argjson key_files "$key_files_json" \
    --argjson missing_foundations "$missing_json" \
    --argjson constraints "$constraints_json" \
    --argjson verification_commands "$verification_json" \
    '{
      classification: $classification,
      evidence: $evidence,
      key_files: $key_files,
      missing_foundations: $missing_foundations,
      constraints: $constraints,
      verification_commands: $verification_commands
  }' > "$output_file"
}

_scan_output_json() {
  local output_text="$1"

  if [[ -z "${output_text//[[:space:]]/}" ]]; then
    jq -nc '{ok:false,error:"Scan did not return output JSON."}'
    return 0
  fi
  if ! printf '%s\n' "$output_text" | jq -e '
    type == "object"
    and ((.ok // false) | type == "boolean")
    and (
      (.ok == false and ((.error // "") | type == "string"))
      or
      (.ok == true
       and ((.project_context // "") | type == "string")
       and ((.project_context // "") | length > 0)
       and ((.summary // "") | type == "string")
       and (((.references // []) | type) == "array"))
    )
  ' > /dev/null 2>&1; then
    jq -nc '{ok:false,error:"Scan returned invalid output JSON."}'
    return 0
  fi
  printf '%s\n' "$output_text" | jq -c '.'
}

_scan_output_metadata_is_valid() {
  local output_json="$1"

  printf '%s\n' "$output_json" | jq -e '
    (.metadata // null) as $metadata
    | ($metadata | type) == "object"
    and (
      $metadata.classification == "greenfield"
      or $metadata.classification == "existing prototype"
      or $metadata.classification == "mature existing system"
    )
    and (($metadata.evidence // []) | type == "array")
    and (($metadata.key_files // []) | type == "array")
    and (($metadata.missing_foundations // []) | type == "array")
    and (($metadata.constraints // []) | type == "array")
    and (($metadata.verification_commands // []) | type == "array")
    and all(($metadata.evidence // [])[]; type == "string")
    and all(($metadata.key_files // [])[]; type == "string")
    and all(($metadata.missing_foundations // [])[]; type == "string")
    and all(($metadata.constraints // [])[]; type == "string")
    and all(($metadata.verification_commands // [])[]; type == "string")
  ' > /dev/null 2>&1
}

_scan_write_output_metadata() {
  local output_json="$1"
  local output_file="$2"

  printf '%s\n' "$output_json" | jq '{
    classification: .metadata.classification,
    evidence: (.metadata.evidence // []),
    key_files: (.metadata.key_files // []),
    missing_foundations: (.metadata.missing_foundations // []),
    constraints: (.metadata.constraints // []),
    verification_commands: (.metadata.verification_commands // [])
  }' > "$output_file"
}

_shared_project_context_file() {
  printf '%s/project_context.md' "$RUN_DIR"
}

_shared_project_context_dir() {
  printf '%s/project-context' "$RUN_DIR"
}

_shared_project_context_analysis_file() {
  printf '%s/analysis.md' "$(_shared_project_context_dir)"
}

_shared_project_context_metadata_file() {
  printf '%s/metadata.json' "$(_shared_project_context_dir)"
}

_shared_project_context_references_dir() {
  printf '%s/references' "$(_shared_project_context_dir)"
}

_shared_project_context_references_index_file() {
  printf '%s/references.json' "$(_shared_project_context_dir)"
}

_shared_project_context_current_file() {
  local legacy_file analysis_file
  legacy_file="$(_shared_project_context_file)"
  analysis_file="$(_shared_project_context_analysis_file)"

  if [[ -s "$legacy_file" && ( ! -s "$analysis_file" || "$legacy_file" -nt "$analysis_file" ) ]]; then
    printf '%s\n' "$legacy_file"
  elif [[ -s "$analysis_file" ]]; then
    printf '%s\n' "$analysis_file"
  else
    printf '%s\n' "$legacy_file"
  fi
}

_ensure_json_array_file() {
  local file="$1"
  mkdir -p "$(dirname "$file")"
  if [[ ! -s "$file" ]] || ! jq -e 'type == "array"' "$file" > /dev/null 2>&1; then
    printf '[]\n' > "$file"
  fi
}

_scan_require_readable_source() {
  local path="$1"

  [[ -f "$path" || -d "$path" ]] || _error "Missing context source: $path"
}

_scan_absolute_source_path() {
  local path="$1"
  local dir=""

  if [[ -d "$path" ]]; then
    (cd "$path" && pwd -P)
  else
    dir="$(cd "$(dirname "$path")" && pwd -P)"
    printf '%s/%s\n' "$dir" "$(basename "$path")"
  fi
}

_reference_slug() {
  local value="$1"
  value="$(basename "$value")"
  value="$(printf '%s' "$value" | tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9._-]+/-/g; s/^-+//; s/-+$//')"
  [[ -n "$value" ]] || value='reference'
  printf '%s\n' "$value"
}

_copy_reference_material() {
  local source_path="$1" destination_dir="$2" slug destination
  [[ -e "$source_path" ]] || return 1
  mkdir -p "$destination_dir"
  slug="$(_reference_slug "$source_path")"
  destination="$destination_dir/$slug"
  if [[ -e "$destination" ]]; then
    local index=2
    while [[ -e "${destination_dir}/${index}-${slug}" ]]; do
      index=$((index + 1))
    done
    destination="${destination_dir}/${index}-${slug}"
  fi
  if [[ -d "$source_path" ]]; then
    cp -R "$source_path" "$destination"
  else
    cp "$source_path" "$destination"
  fi
  printf '%s\n' "$destination"
}

_physical_existing_path() {
  local path="$1" dir
  if [[ -d "$path" ]]; then
    (cd "$path" && pwd -P)
  elif [[ -e "$path" ]]; then
    dir="$(cd "$(dirname "$path")" && pwd -P)"
    printf '%s/%s\n' "$dir" "$(basename "$path")"
  else
    printf '%s\n' "$path"
  fi
}

_path_is_allowed_reference_source() {
  local source_path="$1" allowed_sources_json="${2:-[]}" count i allowed source_real allowed_real
  source_real="$(_physical_existing_path "$source_path")"
  count="$(printf '%s\n' "$allowed_sources_json" | jq 'if type == "array" then length else 0 end' 2>/dev/null || printf '0')"
  i=0
  while (( i < count )); do
    allowed="$(printf '%s\n' "$allowed_sources_json" | jq -r --argjson i "$i" '.[$i] // empty')"
    if [[ -n "$allowed" ]]; then
      allowed_real="$(_physical_existing_path "$allowed")"
      if [[ -e "$source_path" && -e "$allowed" && "$source_path" -ef "$allowed" ]]; then
        return 0
      fi
      if [[ "$source_path" == "$allowed" || "$source_path" == "$allowed"/* || "$source_real" == "$allowed_real" || "$source_real" == "$allowed_real"/* ]]; then
        return 0
      fi
    fi
    i=$((i + 1))
  done
  return 1
}

_merge_reference_index_from_output() {
  local output_json="$1" index_file="$2" references_dir="$3" allowed_sources_json="${4:-[]}" temp_file new_file new_refs indexed_refs count i source_path copied_path
  mkdir -p "$references_dir"
  _ensure_json_array_file "$index_file"
  temp_file="${index_file}.tmp.$$"
  new_file="${index_file}.new.$$"
  new_refs="$(printf '%s\n' "$output_json" | jq -c '(.references // []) | if type == "array" then map(select(type == "object")) else [] end')"
  indexed_refs='[]'
  count="$(printf '%s\n' "$new_refs" | jq 'length')"
  i=0
  while (( i < count )); do
    source_path="$(printf '%s\n' "$new_refs" | jq -r --argjson i "$i" '.[$i].source_path // .[$i].path // empty')"
    copied_path=""
    if [[ -z "$copied_path" && -n "$source_path" && -e "$source_path" ]] && _path_is_allowed_reference_source "$source_path" "$allowed_sources_json"; then
      copied_path="$(_copy_reference_material "$source_path" "$references_dir" 2>/dev/null || true)"
    fi
    indexed_refs="$(printf '%s\n' "$new_refs" | jq -c \
      --argjson existing "$indexed_refs" \
      --argjson i "$i" \
      --arg copied_path "$copied_path" \
      '$existing + [(.[$i] + {
        copied_path: (if $copied_path == "" then null else $copied_path end)
      })]')"
    i=$((i + 1))
  done
  printf '%s\n' "$indexed_refs" > "$new_file"
  jq -s '.[0] + .[1]' "$index_file" "$new_file" > "$temp_file"
  rm -f "$new_file"
  mv "$temp_file" "$index_file"
}

_write_project_context_bundle() {
  local run_dir="$1"
  local project_context_file="${run_dir}/project_context.md"
  local metadata_file="${run_dir}/scan_metadata.json"
  local bundle_dir="${run_dir}/project-context"

  mkdir -p "$bundle_dir" "${bundle_dir}/references"
  [[ -f "$project_context_file" ]] && cp "$project_context_file" "${bundle_dir}/analysis.md"
  [[ -f "$metadata_file" ]] && cp "$metadata_file" "${bundle_dir}/metadata.json"
  [[ -f "${bundle_dir}/references.json" ]] || printf '[]\n' > "${bundle_dir}/references.json"
}

_project_context_section_body() {
  local file="$1"
  local heading="$2"

  if declare -F _md_section_body > /dev/null; then
    _md_section_body "$file" "$heading"
    return 0
  fi

  [[ -f "$file" ]] || return 0

  awk -v heading="$heading" '
    $0 == heading { capture=1; next }
    capture && /^## / { exit }
    capture { print }
  ' "$file"
}

_project_context_existing_or_default() {
  local file="$1"
  local heading="$2"
  local default_value="$3"
  local existing=""

  existing=$(_project_context_section_body "$file" "$heading")
  if [[ -n "${existing//[[:space:]]/}" ]]; then
    printf '%s\n' "$existing"
  else
    printf '%s\n' "$default_value"
  fi
}

_write_project_context() {
  local scan_findings="$1"
  local file="$2"
  local original_ask current_state constraints planning_notes

  original_ask=$(_project_context_existing_or_default "$file" "## Original Ask" "Future-state concept is captured in development_plan.md by assess.")
  current_state=$(_project_context_existing_or_default "$file" "## Current State Notes" "$(_project_context_default_current_state_notes)")
  constraints=$(_project_context_existing_or_default "$file" "## Constraints" "$(_project_context_default_constraints)")
  planning_notes=$(_project_context_existing_or_default "$file" "## Planning Notes" "$(_project_context_default_planning_notes)")

  cat > "$file" <<EOF
# Project Context

## Original Ask

${original_ask}

## Scan Findings

${scan_findings}

## Current State Notes

${current_state}

## Constraints

${constraints}

## Planning Notes

${planning_notes}
EOF
}
