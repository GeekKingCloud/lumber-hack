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

  [[ -d ".lumber-hack/runs/001" ]]
}

@test "scan generates meta.json" {
  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh"
  [ "$status" -eq 0 ]

  [[ -f ".lumber-hack/runs/001/meta.json" ]]
  run jq '.run_id' .lumber-hack/runs/001/meta.json
  [ "$output" == '"001"' ]
}

@test "scan generates project_context.md" {
  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh"
  [ "$status" -eq 0 ]

  [[ -f ".lumber-hack/runs/001/project_context.md" ]]
  [[ -f ".lumber-hack/runs/001/execution_memory.md" ]]
  [[ -f ".lumber-hack/runs/001/scan_metadata.json" ]]
  [[ -f ".lumber-hack/runs/001/project-context/analysis.md" ]]
  [[ -f ".lumber-hack/runs/001/project-context/metadata.json" ]]
  [[ -s ".lumber-hack/runs/001/project_context.md" ]]
  grep -q "^# Project Context" .lumber-hack/runs/001/project_context.md
  grep -q "^# Execution Memory" .lumber-hack/runs/001/execution_memory.md
  grep -q "^## Original Ask" .lumber-hack/runs/001/project_context.md
  grep -q "^## Scan Findings" .lumber-hack/runs/001/project_context.md
  grep -q "Future-state concept is captured in development_plan.md by assess." .lumber-hack/runs/001/project_context.md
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

  [[ ! -f ".lumber-hack/runs/001/scan.md" ]]
  grep -q "Test coding-agent scan" .lumber-hack/runs/001/project_context.md
  jq -e '.classification == "existing prototype"' .lumber-hack/runs/001/scan_metadata.json > /dev/null
  jq -e '.evidence | length > 0' .lumber-hack/runs/001/scan_metadata.json > /dev/null
}

@test "scan rejects --deep flag" {
  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh" --deep
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: unknown option for scan: --deep"* ]]
}

@test "scan captures planning implications inside project_context.md" {
  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh"
  [ "$status" -eq 0 ]

  grep -q "Planning Implication" "$TEST_PROJECT_DIR/.lumber-hack/runs/001/project_context.md"
  grep -q "Treat existing implementation" "$TEST_PROJECT_DIR/.lumber-hack/runs/001/project_context.md"
}

@test "scan JSON output includes correct fields" {
  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/lumber-hack.sh" scan --json
  [ "$status" -eq 0 ]

  json_output="$(printf '%s\n' "$output" | awk 'found || /^\{/ { found=1; print }')"
  echo "$json_output" | jq -e '.run_dir' > /dev/null
  echo "$json_output" | jq -e '.execution_memory_file' > /dev/null
  echo "$json_output" | jq -e '.scan_metadata_file' > /dev/null
  echo "$json_output" | jq -e '.status' > /dev/null
  [[ $(echo "$json_output" | jq -r '.status') == "scan_complete" ]]
}

@test "scan accepts repeated --from source files and folders" {
  mkdir -p notes
  printf '# Current Architecture\n\nExisting service inventory.\n' > notes/architecture.md
  printf '# Current Schema\n\nExisting database tables.\n' > notes/schema.md
  prompt_log="$TEST_PROJECT_DIR/scan-prompt.log"

  run env PATH="$MOCK_BIN_DIR:$PATH" SCAN_PROMPT_LOG="$prompt_log" bash "$LUMBERHACK_DIR/scan.sh" --from notes/architecture.md --from notes
  [ "$status" -eq 0 ]

  grep -q "Request JSON" "$prompt_log"
  jq -e '.source_paths | length == 2' ".lumber-hack/runs/001/scan_reports/001/request.json" > /dev/null
  [[ -f ".lumber-hack/runs/001/project-context/references.json" ]]
  [[ -d ".lumber-hack/runs/001/project-context/references" ]]
  jq -e 'length == 2' ".lumber-hack/runs/001/project-context/references.json" > /dev/null
  jq -e 'map(.source_path | contains("notes")) | all' ".lumber-hack/runs/001/project-context/references.json" > /dev/null
  jq -e 'map(.copied_path | contains("/project-context/references/")) | all' ".lumber-hack/runs/001/project-context/references.json" > /dev/null
  while IFS= read -r copied_path; do
    [[ -e "$copied_path" ]]
    [[ "$copied_path" == "$TEST_PROJECT_DIR/.lumber-hack/runs/001/project-context/references/"* ]]
  done < <(jq -r '.[].copied_path' ".lumber-hack/runs/001/project-context/references.json")
}

@test "scan --from reruns merge into latest run by default" {
  mkdir -p docs
  printf 'first source\n' > docs/first.md
  printf 'second source\n' > docs/second.md

  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh" --from docs/first.md
  [ "$status" -eq 0 ]
  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh" --from docs/second.md
  [ "$status" -eq 0 ]

  [[ -d ".lumber-hack/runs/001" ]]
  [[ ! -d ".lumber-hack/runs/002" ]]
  jq -e 'map(.source_path | endswith("/docs/first.md")) | any' ".lumber-hack/runs/001/project-context/references.json" > /dev/null
  jq -e 'map(.source_path | endswith("/docs/second.md")) | any' ".lumber-hack/runs/001/project-context/references.json" > /dev/null
}

@test "scan --from rejects missing source paths clearly" {
  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh" --from missing/context.md
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: Missing context source: missing/context.md"* ]]
}

@test "scan fails when coding agent inspection fails" {
  _set_config_var "$CONFIG_FILE" "CODING_AGENT" "missing-test"

  run env PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Coding agent adapter 'missing-test' is not available"* ]]
}
