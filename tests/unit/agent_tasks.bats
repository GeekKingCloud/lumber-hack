#!/usr/bin/env bats
# tests/unit/agent_tasks.bats - coding-agent task artifact helper tests

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  source "$LUMBERHACK_DIR/funcs/json_extract.sh"
  source "$LUMBERHACK_DIR/funcs/agent_tasks.sh"
}

teardown() {
  teardown_project
}

_coding_agent_prompt_header() {
  printf 'Task kind: %s\n\n' "$1"
}

_coding_agent_require_available() {
  return 0
}

@test "_agent_task_write_prompt records task files and mutation boundaries" {
  request_file="$TEST_PROJECT_DIR/request.json"
  output_file="$TEST_PROJECT_DIR/output.json"
  prompt_file="$TEST_PROJECT_DIR/prompt.md"
  printf '{}\n' > "$request_file"

  _agent_task_write_prompt "$prompt_file" "prompts/commands/DELEGATE.md" "$request_file" "$output_file" "delegate"

  grep -q '^Task kind: delegate$' "$prompt_file"
  grep -q "Request JSON: \`$request_file\`" "$prompt_file"
  grep -q "Task output file: \`$output_file\`" "$prompt_file"
  grep -q 'If the sandbox is read-only or file writes are blocked' "$prompt_file"
  grep -q 'Do not mutate canonical lumber-hack run artifacts' "$prompt_file"
}

@test "_agent_task_run_json prefers output file and normalizes fenced JSON" {
  request_file="$TEST_PROJECT_DIR/request.json"
  output_file="$TEST_PROJECT_DIR/output.json"
  printf '{}\n' > "$request_file"

  _coding_agent_run() {
    [ "$1" = "artifact" ]
    local task_output_file
    task_output_file=$(printf '%s\n' "$3" | sed -n 's/^- Task output file: `\(.*\)`$/\1/p' | head -n 1)
    cat > "$task_output_file" <<'JSON'
```json
{"ok":true,"source":"file"}
```
JSON
    printf '{"ok":false,"source":"response"}\n'
  }

  _agent_task_run_json "delegate" "prompts/commands/DELEGATE.md" "$request_file" "$output_file" "$TEST_PROJECT_DIR" "30" "delegate"

  [ "$(jq -r '.ok' "$output_file")" = "true" ]
  [ "$(jq -r '.source' "$output_file")" = "file" ]
}

@test "_agent_task_run_json falls back to response text when output file is empty" {
  request_file="$TEST_PROJECT_DIR/request.json"
  output_file="$TEST_PROJECT_DIR/output.json"
  printf '{}\n' > "$request_file"

  _coding_agent_run() {
    printf 'agent said {"ok":true,"source":"response"}\n'
  }

  _agent_task_run_json "delegate" "prompts/commands/DELEGATE.md" "$request_file" "$output_file" "$TEST_PROJECT_DIR" "30" "delegate"

  [ "$(jq -r '.ok' "$output_file")" = "true" ]
  [ "$(jq -r '.source' "$output_file")" = "response" ]
}

@test "_agent_task_run_json rejects invalid JSON output" {
  request_file="$TEST_PROJECT_DIR/request.json"
  output_file="$TEST_PROJECT_DIR/output.json"
  printf '{}\n' > "$request_file"

  _coding_agent_run() {
    printf 'not json\n'
  }

  run _agent_task_run_json "delegate" "prompts/commands/DELEGATE.md" "$request_file" "$output_file" "$TEST_PROJECT_DIR" "30" "delegate"

  [ "$status" -ne 0 ]
}

@test "_agent_task_run_json retries one transient coding-agent failure" {
  request_file="$TEST_PROJECT_DIR/request.json"
  output_file="$TEST_PROJECT_DIR/output.json"
  attempts_file="$TEST_PROJECT_DIR/attempts.txt"
  printf '{}\n' > "$request_file"
  printf '0\n' > "$attempts_file"

  _coding_agent_run() {
    local attempts
    attempts=$(cat "$attempts_file")
    attempts=$((attempts + 1))
    printf '%s\n' "$attempts" > "$attempts_file"
    if [[ "$attempts" -eq 1 ]]; then
      printf 'transient failure\n' >&2
      return 1
    fi
    printf '{"ok":true,"attempts":%s}\n' "$attempts"
  }

  _agent_task_run_json "delegate" "prompts/commands/DELEGATE.md" "$request_file" "$output_file" "$TEST_PROJECT_DIR" "30" "delegate"

  [ "$(jq -r '.ok' "$output_file")" = "true" ]
  [ "$(jq -r '.attempts' "$output_file")" = "2" ]
}

@test "_agent_task_run_json retries one coding-agent timeout" {
  request_file="$TEST_PROJECT_DIR/request.json"
  output_file="$TEST_PROJECT_DIR/output.json"
  attempts_file="$TEST_PROJECT_DIR/attempts.txt"
  printf '{}\n' > "$request_file"
  printf '0\n' > "$attempts_file"

  _coding_agent_run() {
    local attempts
    attempts=$(cat "$attempts_file")
    attempts=$((attempts + 1))
    printf '%s\n' "$attempts" > "$attempts_file"
    if [[ "$attempts" -eq 1 ]]; then
      printf 'Error: Coding agent adapter '\''test'\'' timed out after 1s. Timeout context: timeout.md\n' >&2
      return 124
    fi
    printf '{"ok":true,"attempts":%s}\n' "$attempts"
  }

  _agent_task_run_json "delegate" "prompts/commands/DELEGATE.md" "$request_file" "$output_file" "$TEST_PROJECT_DIR" "30" "delegate"

  [ "$(jq -r '.ok' "$output_file")" = "true" ]
  [ "$(jq -r '.attempts' "$output_file")" = "2" ]
}

@test "_agent_task_run_json ignores hidden env retry overrides" {
  request_file="$TEST_PROJECT_DIR/request.json"
  output_file="$TEST_PROJECT_DIR/output.json"
  attempts_file="$TEST_PROJECT_DIR/attempts.txt"
  printf '{}\n' > "$request_file"
  printf '0\n' > "$attempts_file"

  _coding_agent_run() {
    local attempts
    attempts=$(cat "$attempts_file")
    attempts=$((attempts + 1))
    printf '%s\n' "$attempts" > "$attempts_file"
    if [[ "$attempts" -eq 1 ]]; then
      printf 'transient failure\n' >&2
      return 1
    fi
    printf '{"ok":true,"attempts":%s}\n' "$attempts"
  }

  LUMBERHACK_AGENT_TASK_ATTEMPTS=1 \
    _agent_task_run_json "delegate" "prompts/commands/DELEGATE.md" "$request_file" "$output_file" "$TEST_PROJECT_DIR" "30" "delegate"

  [ "$(jq -r '.ok' "$output_file")" = "true" ]
  [ "$(jq -r '.attempts' "$output_file")" = "2" ]
}

@test "_agent_task_run_text falls back to response text when output file is empty" {
  request_file="$TEST_PROJECT_DIR/request.json"
  output_file="$TEST_PROJECT_DIR/output.md"
  printf '{}\n' > "$request_file"

  _coding_agent_run() {
    printf 'markdown result\n'
  }

  _agent_task_run_text "assess_generation" "prompts/commands/ASSESS.md" "$request_file" "$output_file" "$TEST_PROJECT_DIR" "30" "assess"

  [ "$(cat "$output_file")" = "markdown result" ]
}
