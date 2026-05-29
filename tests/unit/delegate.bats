#!/usr/bin/env bats
# tests/unit/delegate.bats — tests for delegate.sh

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"

  # Create required input from fixtures
  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumber-hack/runs/001/

  # Source llm.sh to get all function definitions
  source "$LUMBERHACK_DIR/funcs/llm.sh"

  # Stub _llm_call to return disciplines fixture
  _llm_call() {
    cat "$BATS_TEST_DIRNAME/../fixtures/ai_responses/disciplines.json"
  }
  export -f _llm_call
  export -f _llm_extract_json
  export BATS_TEST_DIRNAME
  # Prevent subprocess from re-sourcing llm.sh (which would overwrite stub)
  export _LLM_SH_LOADED=1
}

teardown() {
  teardown_project
}

@test "delegate creates disciplines.json" {
  run bash "$LUMBERHACK_DIR/delegate.sh" --quiet
  [ "$status" -eq 0 ]

  [[ -f ".lumber-hack/runs/001/disciplines.json" ]]
  [[ -s ".lumber-hack/runs/001/disciplines.json" ]]
}

@test "delegate supports command-local json output" {
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet delegate --json
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.run_id')" = "001" ]
  [ "$(printf '%s\n' "$output" | jq -r '.next')" = "slice" ]
}

@test "delegate outputs valid JSON array" {
  run bash "$LUMBERHACK_DIR/delegate.sh" --quiet
  [ "$status" -eq 0 ]

  # Validate JSON structure
  jq -e '. | length > 0' .lumber-hack/runs/001/disciplines.json
  jq -e '.[0].discipline' .lumber-hack/runs/001/disciplines.json
  jq -e '.[0].context | type == "string"' .lumber-hack/runs/001/disciplines.json
}

@test "delegate includes the focused desktop MVP disciplines only" {
  run bash "$LUMBERHACK_DIR/delegate.sh" --quiet
  [ "$status" -eq 0 ]

  actual=$(jq -r '.[].discipline' .lumber-hack/runs/001/disciplines.json | tr -d '\r')
  expected="Architecture
Core
Frontend"
  [ "$actual" = "$expected" ]
}

@test "delegate omits devops and qa when the fixture only supports a local MVP" {
  run bash "$LUMBERHACK_DIR/delegate.sh" --quiet
  [ "$status" -eq 0 ]

  actual=$(jq -r '.[].discipline' .lumber-hack/runs/001/disciplines.json | tr -d '\r')
  [[ "$actual" == *"Architecture"* ]]
  [[ "$actual" == *"Core"* ]]
  [[ "$actual" == *"Frontend"* ]]
  [[ "$actual" != *"DevOps"* ]]
  [[ "$actual" != *"QA"* ]]
}

@test "delegate writes discipline briefs instead of ticket estimates" {
  run bash "$LUMBERHACK_DIR/delegate.sh" --quiet
  [ "$status" -eq 0 ]

  jq -e 'all(.[]; (.context | gsub("\\s"; "") | length) > 0)' .lumber-hack/runs/001/disciplines.json > /dev/null
  jq -e 'all(.[]; has("estimated_tickets") | not)' .lumber-hack/runs/001/disciplines.json > /dev/null
  jq -e 'all(.[]; has("priority") | not)' .lumber-hack/runs/001/disciplines.json > /dev/null
}

@test "delegate normalizes disciplines into canonical dependency order" {
  run bash "$LUMBERHACK_DIR/delegate.sh" --quiet
  [ "$status" -eq 0 ]

  actual=$(jq -r '.[].discipline' .lumber-hack/runs/001/disciplines.json | tr -d '\r')
  expected="Architecture
Core
Frontend"
  [ "$actual" = "$expected" ]
}

@test "delegate relies on project_context and development_plan directly" {
  run bash "$LUMBERHACK_DIR/delegate.sh" --quiet
  [ "$status" -eq 0 ]
  [[ ! -f ".lumber-hack/runs/001/execution-context.md" ]]
  [[ -f ".lumber-hack/runs/001/execution_memory.md" ]]
  grep -q '^# Execution Memory' .lumber-hack/runs/001/execution_memory.md
}

@test "delegate updates meta.json" {
  run bash "$LUMBERHACK_DIR/delegate.sh" --quiet
  [ "$status" -eq 0 ]

  [[ -f ".lumber-hack/runs/001/meta.json" ]]
  jq -e '.status == "delegation_complete"' .lumber-hack/runs/001/meta.json > /dev/null
}

@test "delegate supports --run latest" {
  create_run_fixture 002
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/002/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumber-hack/runs/002/

  run bash "$LUMBERHACK_DIR/delegate.sh" --quiet --run latest
  [ "$status" -eq 0 ]

  [[ -f ".lumber-hack/runs/002/disciplines.json" ]]
  [[ ! -f ".lumber-hack/runs/001/disciplines.json" ]]
}

@test "delegate supports --run 001" {
  create_run_fixture 002
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/002/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumber-hack/runs/002/

  run bash "$LUMBERHACK_DIR/delegate.sh" --quiet --run 001
  [ "$status" -eq 0 ]

  [[ -f ".lumber-hack/runs/001/disciplines.json" ]]
  [[ ! -f ".lumber-hack/runs/002/disciplines.json" ]]
}

@test "delegate retries when first response has the wrong schema" {
  call_count_file="$TEST_PROJECT_DIR/delegate-call-count"
  printf '0\n' > "$call_count_file"
  export call_count_file

  _llm_call() {
    count=$(cat "$call_count_file")
    count=$((count + 1))
    printf '%s\n' "$count" > "$call_count_file"
    if [[ "$count" -eq 1 ]]; then
      cat <<'EOF'
```json
[
  "Architecture",
  "Core",
  "Frontend"
]
```
EOF
    else
      cat "$BATS_TEST_DIRNAME/../fixtures/ai_responses/disciplines-minimal.json"
    fi
  }
  export -f _llm_call

  run bash "$LUMBERHACK_DIR/delegate.sh" --quiet
  [ "$status" -eq 0 ]
  [[ "$(cat "$call_count_file")" -eq 2 ]]
  jq -e '.[0].discipline' .lumber-hack/runs/001/disciplines.json > /dev/null
  jq -e '.[0].context' .lumber-hack/runs/001/disciplines.json > /dev/null
}
