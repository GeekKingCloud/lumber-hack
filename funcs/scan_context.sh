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
    /^#+/ { next }
    tolower($0) ~ label_regex {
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
        if (index(value, "/") || index(value, "\\") || index(value, ".") ||
            value ~ /package.json|README|Makefile|Dockerfile|Gemfile|Cargo.toml|pyproject.toml/) {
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
