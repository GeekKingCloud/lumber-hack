#!/usr/bin/env bats
# tests/unit/scan_context.bats — tests for funcs/scan_context.sh

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
}

teardown() {
  teardown_project
}

@test "_write_project_context preserves user-owned sections and refreshes scan findings" {
  project_context_file="${BATS_TEST_TMPDIR}/project_context.md"

  cat > "$project_context_file" <<'EOF'
# Project Context

## Original Ask

Keep the original user ask.

## Scan Findings

Old scan findings.

## Current State Notes

- Preserve this note.

## Constraints

- Preserve this constraint.

## Planning Notes

Keep this planning note.
EOF

  scan_findings=$'### Repo Classification\n\n- **Classification**: existing prototype'
  _write_project_context "$scan_findings" "$project_context_file"

  grep -q 'Keep the original user ask\.' "$project_context_file"
  grep -q '\*\*Classification\*\*: existing prototype' "$project_context_file"
  grep -q 'Preserve this note\.' "$project_context_file"
  grep -q 'Preserve this constraint\.' "$project_context_file"
  grep -q 'Keep this planning note\.' "$project_context_file"
}

@test "_write_project_context uses explicit defaults for a new context file" {
  project_context_file="${BATS_TEST_TMPDIR}/project_context.md"

  _write_project_context "Agent-created scan findings." "$project_context_file"

  grep -q 'Future-state concept is captured in development_plan.md by assess\.' "$project_context_file"
  grep -q 'Agent-created scan findings\.' "$project_context_file"
  grep -q 'No additional user context provided yet\.' "$project_context_file"
  grep -q 'Timeline / milestone: not provided' "$project_context_file"
  grep -q 'delivery intent' "$project_context_file"
}
@test "_write_scan_metadata extracts structured scan signals" {
  metadata_file="${BATS_TEST_TMPDIR}/scan_metadata.json"
  scan_findings=$'### Repo Classification\n\n- **Classification**: mature existing system\n- **Evidence**: Existing tests and CI are present.\n- **Files scanned**: 8\n- **Missing Foundation**: No release checklist is committed.\n- **Verification Command**: bats tests/unit\n- **Key File**: `src/app.sh`'

  _write_scan_metadata "$scan_findings" "$metadata_file"

  jq -e '.classification == "mature existing system"' "$metadata_file" > /dev/null
  jq -e '.evidence[0] == "Existing tests and CI are present."' "$metadata_file" > /dev/null
  jq -e '.evidence | index("8") == null' "$metadata_file" > /dev/null
  jq -e '.missing_foundations[0] == "No release checklist is committed."' "$metadata_file" > /dev/null
  jq -e '.verification_commands | type == "array"' "$metadata_file" > /dev/null
  run _scan_findings_line_values "$scan_findings" "verification|test command|check command|lint|test"
  [ "$status" -eq 0 ]
  [[ "$output" == *"bats tests/unit"* ]]
  jq -e '.key_files[0] == "src/app.sh"' "$metadata_file" > /dev/null
}
