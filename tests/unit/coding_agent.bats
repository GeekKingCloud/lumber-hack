#!/usr/bin/env bats
# tests/unit/coding_agent.bats — tests for coding-agent adapter dispatch

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
}

teardown() {
  teardown_project
}

make_fake_coding_agent_adapter() {
  local root="$1"
  local adapter="$2"
  local runner_dir="$root/adapters/coding_agents/$adapter"
  mkdir -p "$runner_dir"
  cat > "$runner_dir/adapter.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  --check)
    exit 0
    ;;
esac

mode="$1"
cwd="$2"
prompt_file="$3"
output_file="$4"
timeout_seconds="$5"
wrapup_seconds="$6"
stage_label="$7"

printf '%s|%s|%s|%s|%s\n' "$mode" "$cwd" "$timeout_seconds" "$wrapup_seconds" "$stage_label" > "$cwd/adapter-args.log"
cat "$prompt_file" > "$cwd/adapter-prompt.log"
if [[ -n "${TIMEOUT_DURATION_LOG:-}" && -n "${LUMBERHACK_ACTIVE_TIMEOUT_SECONDS:-}" ]]; then
  printf '%ss\n' "$LUMBERHACK_ACTIVE_TIMEOUT_SECONDS" > "$TIMEOUT_DURATION_LOG"
fi
printf 'ADAPTER FINAL RESPONSE\n' > "$output_file"
printf 'TRANSCRIPT SHOULD NOT APPEAR\n'
EOF
}

@test "_coding_agent_run dispatches through the selected adapter runner" {
  fake_root="${BATS_TEST_TMPDIR}/fake-lumber-hack"
  make_fake_coding_agent_adapter "$fake_root" "alpha"
  LUMBERHACK_DIR="$fake_root"
  CODING_AGENT=alpha

  result=$(_coding_agent_run "inspect" "$TEST_PROJECT_DIR" "inspect prompt" "42" "scan")

  [[ "$result" == "ADAPTER FINAL RESPONSE" ]]
  [[ "$result" != *"TRANSCRIPT SHOULD NOT APPEAR"* ]]
  [[ "$(cat "$TEST_PROJECT_DIR/adapter-args.log")" == "inspect|$TEST_PROJECT_DIR|42|120|scan" ]]
  [[ "$(cat "$TEST_PROJECT_DIR/adapter-prompt.log")" == "inspect prompt" ]]
}

@test "_coding_agent_run fails when adapter exits nonzero even after writing output" {
  fake_root="${BATS_TEST_TMPDIR}/fake-lumber-hack"
  make_fake_coding_agent_adapter "$fake_root" "alpha"
  cat >> "$fake_root/adapters/coding_agents/alpha/adapter.sh" <<'EOF'
exit 1
EOF
  LUMBERHACK_DIR="$fake_root"
  CODING_AGENT=alpha

  run _coding_agent_run "execute" "$TEST_PROJECT_DIR" "execute prompt"

  [ "$status" -eq 1 ]
  [[ "$output" == *"Coding agent adapter 'alpha' failed with exit code 1"* ]]
  [[ "$output" != *"ADAPTER FINAL RESPONSE"* ]]
}

@test "_coding_agent_prompt_header tells agents to read AGENTS.md files" {
  run _coding_agent_prompt_header "scan"
  [ "$status" -eq 0 ]
  [[ "$output" == *"## Repository Instructions"* ]]
  [[ "$output" == *"read and follow every project-owned AGENTS.md"* ]]
  [[ "$output" == *"Task kind: scan"* ]]
}

@test "_coding_agent_timeout_seconds defaults to PIPELINE_TIMEOUT_GENERAL and resolves stage hints" {
  export TIMEOUT_M=9999
  export PIPELINE_TIMEOUT_GENERAL=1337
  export PIPELINE_TIMEOUT_SCAN=2448

  [[ "$(_coding_agent_timeout_seconds)" == "1337" ]]
  [[ "$(_coding_agent_timeout_seconds "" scan)" == "2448" ]]
  [[ "$(_coding_agent_timeout_seconds 42)" == "42" ]]
}

@test "_coding_agent_run passes configured timeout to the adapter process" {
  fake_root="${BATS_TEST_TMPDIR}/fake-lumber-hack"
  make_fake_coding_agent_adapter "$fake_root" "alpha"
  LUMBERHACK_DIR="$fake_root"
  CODING_AGENT=alpha
  export PIPELINE_TIMEOUT_GENERAL=1337
  export TIMEOUT_DURATION_LOG="$TEST_PROJECT_DIR/timeout-duration.log"

  result=$(_coding_agent_run "inspect" "$TEST_PROJECT_DIR" "inspect prompt")

  [[ "$result" == "ADAPTER FINAL RESPONSE" ]]
  [[ "$(cat "$TIMEOUT_DURATION_LOG")" == "1337s" ]]
}

@test "_coding_agent_run records timeout context during the wrap-up window" {
  create_run_fixture 001
  _use_run 001
  fake_root="${BATS_TEST_TMPDIR}/fake-lumber-hack"
  runner_dir="$fake_root/adapters/coding_agents/slow"
  mkdir -p "$runner_dir"
  cat > "$runner_dir/adapter.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  --check) exit 0 ;;
esac
output_file="$4"
trap 'printf "Wrap-up summary: adapter timed out while inspecting.\n" > "$output_file"; printf "adapter blocker: waiting on timeout\n" >&2; exit 0' TERM
sleep 5
EOF
  LUMBERHACK_DIR="$fake_root"
  CODING_AGENT=slow
  export PIPELINE_TIMEOUT_SCAN=1
  export PIPELINE_WRAPUP_TIMEOUT_SECONDS=1

  prompt="$(_coding_agent_prompt_header "scan")Inspect the repository."
  run _coding_agent_run "inspect" "$TEST_PROJECT_DIR" "$prompt" "" "scan"
  [ "$status" -eq 124 ]
  [[ "$output" == *"timed out after 1s."* ]]
  [[ "$output" == *"Timeout context:"* ]]

  timeout_context_file=$(printf '%s\n' "$output" | sed -n 's/^Error: .*Timeout context: //p' | tail -n 1)
  [[ -f "$timeout_context_file" ]]
  grep -q '^# Coding Agent Timeout Context$' "$timeout_context_file"
  grep -q 'Wrap-up window: 1s' "$timeout_context_file"
  grep -q '^- Wrap-up context captured: ' "$timeout_context_file"
}

@test "adapter failures run once per dispatch and only twice under task retry" {
  make_fake_coding_agent_adapter "$TEST_PROJECT_DIR" alpha
  LUMBERHACK_DIR="$TEST_PROJECT_DIR"
  CODING_AGENT=alpha
  buildDeps
  printf 'echo called >> calls\nexit 23\n' >> adapters/coding_agents/alpha/adapter.sh
  run _coding_agent_run inspect "$PWD" inspect 0 scan
  [ "$status" -ne 0 ]
  [ "$(wc -l < calls)" -eq 1 ]
  : > calls
  printf 'draft' > prompt
  run _agent_task_run_agent_with_retry response ticket "$PWD" prompt 0 ticket result
  [ "$status" -ne 0 ]
  [ "$(wc -l < calls)" -eq 2 ]
}
