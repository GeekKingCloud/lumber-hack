#!/usr/bin/env bats
# tests/unit/public_config_boundaries.bats — ambient env vars must not control behavior

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  MOCK_BIN_DIR="$(create_mock_coding_agent)"
}

teardown() {
  teardown_project
}

@test "ambient LH_QUIET does not make scan quiet" {
  run env LH_QUIET=1 PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Scanning codebase"* ]]
  [[ "$output" == *"Scan complete"* ]]
}

@test "ambient LH_JSON does not enable JSON output" {
  run env LH_JSON=1 PATH="$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/scan.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Scan complete"* ]]
  [[ "$output" != "{"* ]]
}

@test "ambient LUMBERHACK_RUN_ID does not select a run" {
  create_run_fixture "001"
  create_run_fixture "002"
  cp "$LUMBERHACK_DIR/tests/fixtures/ai_responses/project_context.md" "$TEST_PROJECT_DIR/.lumber-hack/runs/001/"
  cp "$LUMBERHACK_DIR/tests/fixtures/ai_responses/development_plan.md" "$TEST_PROJECT_DIR/.lumber-hack/runs/001/"
  cp "$LUMBERHACK_DIR/tests/fixtures/ai_responses/project_context.md" "$TEST_PROJECT_DIR/.lumber-hack/runs/002/"

  run env LUMBERHACK_RUN_ID=001 bash "$LUMBERHACK_DIR/delegate.sh" --json
  [ "$status" -ne 0 ]
  [[ "$output" == *"Missing development_plan.md in run 002"* ]]
}

@test "ambient dependency override env vars do not replace production dependency map" {
  LUMBERHACK_DEP_CODING_AGENT_RUN="_fake_agent_run"
  LUMBERHACK_DEP_POLICY_ADAPTER_LIST="critical"
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  _load_config "$TEST_PROJECT_DIR"
  buildDeps "$CONFIG_FILE" "lumber-hack"

  [[ "${LH_DEP_FN_MAP[coding_agent.run]}" == "_deps_default_coding_agent_run" ]]
  [[ "${LH_DEP_FN_MAP[adapter.list]}" == "_deps_default_adapter_list" ]]
}

@test "project config must be a regular non-link file before loading" {
  config_target="$BATS_TEST_TMPDIR/config-target.env"
  cp "$CONFIG_FILE" "$config_target"
  rm "$CONFIG_FILE"
  ln -s "$config_target" "$CONFIG_FILE" 2>/dev/null || skip "symbolic links are unavailable"
  [[ -L "$CONFIG_FILE" ]] || skip "symbolic links are not represented as links by this shell"

  run _load_config "$TEST_PROJECT_DIR"

  [ "$status" -ne 0 ]
  [[ "$output" == *"project config must be a regular non-link file"* ]]
}
