#!/usr/bin/env bats
# tests/unit/scan.bats — tests for scan command

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  MOCK_BIN_DIR=$(create_mock_coding_agent)

  mkdir -p apps/desktop/src apps/web/src packages/shared/src

  cat > package.json <<'EOF'
{
  "name": "trackshift",
  "private": true,
  "workspaces": ["apps/*", "packages/*"],
  "scripts": {
    "lint": "echo \"lint not configured yet\"",
    "test": "echo \"tests not configured yet\""
  }
}
EOF

  cat > pnpm-workspace.yaml <<'EOF'
packages:
  - apps/*
  - packages/*
EOF

  cat > README.md <<'EOF'
# TrackShift

Desktop-first project for aligning captured media clips, transcript notes, and export-ready segment timing.
EOF

  cat > apps/desktop/package.json <<'EOF'
{
  "name": "@trackshift/desktop",
  "private": true,
  "dependencies": {
    "@tauri-apps/api": "^2.0.0",
    "zod": "^3.23.8"
  },
  "devDependencies": {
    "typescript": "^5.6.3"
  }
}
EOF

  cat > apps/desktop/src/main.ts <<'EOF'
import { z } from "zod";

export const clipSchema = z.object({
  id: z.string(),
  startMs: z.number(),
  endMs: z.number()
});
EOF

  cat > apps/web/package.json <<'EOF'
{
  "name": "@trackshift/web",
  "private": true,
  "dependencies": {
    "react": "^18.3.1",
    "react-dom": "^18.3.1"
  },
  "devDependencies": {
    "vite": "^5.4.10",
    "typescript": "^5.6.3"
  }
}
EOF

  cat > apps/web/src/App.tsx <<'EOF'
export default function App() {
  return <main>TrackShift Review</main>;
}
EOF
}

teardown() {
  teardown_project
}

@test "scan creates run directory" {
  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh"
  [ "$status" -eq 0 ]

  [[ -d ".lumberhack/runs/001" ]]
}

@test "scan generates meta.json" {
  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh"
  [ "$status" -eq 0 ]

  [[ -f ".lumberhack/runs/001/meta.json" ]]
  run jq '.run_id' .lumberhack/runs/001/meta.json
  [ "$output" == '"001"' ]
}

@test "scan generates project_context.md" {
  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh"
  [ "$status" -eq 0 ]

  [[ -f ".lumberhack/runs/001/project_context.md" ]]
  [[ -f ".lumberhack/runs/001/project-context/analysis.md" ]]
  [[ -f ".lumberhack/runs/001/execution_memory.md" ]]
  [[ -f ".lumberhack/runs/001/scan_metadata.json" ]]
  [[ -f ".lumberhack/runs/001/project-context/metadata.json" ]]
  [[ -s ".lumberhack/runs/001/project_context.md" ]]
  grep -q "^# Project Context" .lumberhack/runs/001/project_context.md
  grep -q "^# Project Context" .lumberhack/runs/001/project-context/analysis.md
  grep -q "^# Execution Memory" .lumberhack/runs/001/execution_memory.md
  grep -q "^## Original Ask" .lumberhack/runs/001/project_context.md
  grep -q "^## Scan Findings" .lumberhack/runs/001/project_context.md
  grep -q "Future-state concept is captured in development_plan.md by assess." .lumberhack/runs/001/project_context.md
  cmp -s .lumberhack/runs/001/project_context.md .lumberhack/runs/001/project-context/analysis.md
  cmp -s .lumberhack/runs/001/scan_metadata.json .lumberhack/runs/001/project-context/metadata.json
}

@test "scan from asks coding agent to distill canonical context source" {
  cat > imported-context.md <<'EOF'
# Project Context

## Original Ask

Imported ask.

## Scan Findings

### Repo Classification

- **Classification**: mature existing system
- **Evidence**: imported evidence

## Current State Notes

Imported current notes.

## Constraints

- Imported constraint

## Planning Notes

Imported planning notes.
EOF
  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh" --from imported-context.md --json
  [ "$status" -eq 0 ]
  json_output="$(printf '%s\n' "$output" | awk 'found || /^\{/ { found=1; print }')"
  [ "$(echo "$json_output" | jq -r '.context_source')" = "imported-context.md" ]
  grep -q "Test coding-agent scan inspected the working tree." .lumberhack/runs/001/project_context.md
  grep -q "Test coding-agent scan inspected the working tree." .lumberhack/runs/001/project-context/analysis.md
  jq -e '.classification == "existing prototype"' .lumberhack/runs/001/scan_metadata.json > /dev/null
  jq -e '.classification == "existing prototype"' .lumberhack/runs/001/project-context/metadata.json > /dev/null
}

@test "scan from project-context folder passes portable bundle to coding agent" {
  mkdir -p project-context
  cat > project-context/analysis.md <<'EOF'
# Project Context

Bundled current-state notes.
EOF
  cat > project-context/metadata.json <<'JSON'
{"classification":"mature existing system"}
JSON

  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh" --from project-context --json
  [ "$status" -eq 0 ]
  json_output="$(printf '%s\n' "$output" | awk 'found || /^\{/ { found=1; print }')"
  [ "$(echo "$json_output" | jq -r '.context_source')" = "project-context" ]
  [[ "$(echo "$json_output" | jq -r '.project_context_file')" == */project-context/analysis.md ]]
  [[ "$(echo "$json_output" | jq -r '.analysis_file')" == */project-context/analysis.md ]]
  [[ "$(echo "$json_output" | jq -r '.metadata_file')" == */project-context/metadata.json ]]
  [[ "$(echo "$json_output" | jq -r '.legacy_project_context_file')" == */project_context.md ]]
  grep -q "Test coding-agent scan inspected the working tree." .lumberhack/runs/001/project-context/analysis.md
  jq -e '.classification == "existing prototype"' .lumberhack/runs/001/project-context/metadata.json > /dev/null
}

@test "scan form asks coding agent to distill free-form context source" {
  cat > imported-notes.md <<'EOF'
Free-form current-state notes.
EOF

  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh" --form imported-notes.md
  [ "$status" -eq 0 ]
  grep -q "^# Project Context" .lumberhack/runs/001/project_context.md
  grep -q "Test coding-agent scan inspected the working tree." .lumberhack/runs/001/project_context.md
  jq -e '.classification == "existing prototype"' .lumberhack/runs/001/scan_metadata.json > /dev/null
}

@test "scan rejects missing from value" {
  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh" --from
  [ "$status" -eq 1 ]
  [[ "$output" == *"missing value for --from"* ]]
}

@test "scan passes PIPELINE_TIMEOUT_SCAN to the coding agent" {
  timeout_duration_log="$TEST_PROJECT_DIR/scan-timeout-duration.log"
  _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_SCAN" "77"

  run env \
    PATH="$MOCK_BIN_DIR:$PATH" \
    TIMEOUT_DURATION_LOG="$timeout_duration_log" \
    bash "$LUMBERHACK_DIR/scan.sh"
  [ "$status" -eq 0 ]
  [[ "$(cat "$timeout_duration_log")" == "77s" ]]
}

@test "scan does not generate scan.md as a separate artifact" {
  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh"
  [ "$status" -eq 0 ]

  [[ ! -f ".lumberhack/runs/001/scan.md" ]]
  grep -q "Test coding-agent scan" .lumberhack/runs/001/project_context.md
  jq -e '.classification == "existing prototype"' .lumberhack/runs/001/scan_metadata.json > /dev/null
  jq -e '.evidence | length > 0' .lumberhack/runs/001/scan_metadata.json > /dev/null
}

@test "scan rejects --deep flag" {
  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh" --deep
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: unknown option for scan: --deep"* ]]
}

@test "scan captures planning implications inside project_context.md" {
  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh"
  [ "$status" -eq 0 ]

  grep -q "Planning Implication" "$TEST_PROJECT_DIR/.lumberhack/runs/001/project_context.md"
  grep -q "Treat existing implementation" "$TEST_PROJECT_DIR/.lumberhack/runs/001/project_context.md"
}

@test "scan JSON output includes correct fields" {
  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumberhack.sh" scan --json
  [ "$status" -eq 0 ]

  json_output="$(printf '%s\n' "$output" | awk 'found || /^\{/ { found=1; print }')"
  echo "$json_output" | jq -e '.run_dir' > /dev/null
  echo "$json_output" | jq -e '.execution_memory_file' > /dev/null
  echo "$json_output" | jq -e '.scan_metadata_file' > /dev/null
  echo "$json_output" | jq -e '.project_context_dir' > /dev/null
  echo "$json_output" | jq -e '.analysis_file' > /dev/null
  echo "$json_output" | jq -e '.metadata_file' > /dev/null
  echo "$json_output" | jq -e '.status' > /dev/null
  [[ $(echo "$json_output" | jq -r '.status') == "scan_complete" ]]
  [[ "$(echo "$json_output" | jq -r '.project_context_file')" == */project-context/analysis.md ]]
  [[ "$(echo "$json_output" | jq -r '.analysis_file')" == */project-context/analysis.md ]]
  [[ "$(echo "$json_output" | jq -r '.scan_metadata_file')" == */project-context/metadata.json ]]
  [[ "$(echo "$json_output" | jq -r '.metadata_file')" == */project-context/metadata.json ]]
  [[ "$(echo "$json_output" | jq -r '.legacy_project_context_file')" == */project_context.md ]]
  [[ "$(echo "$json_output" | jq -r '.legacy_scan_metadata_file')" == */scan_metadata.json ]]
}

@test "scan fails when coding agent inspection fails" {
  _set_config_var "$CONFIG_FILE" "CODING_AGENT" "missing-test"

  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Coding agent adapter 'missing-test' is not available"* ]]
}
