#!/usr/bin/env bats
# tests/unit/dependency_registry.bats — tests for funcs/dependency_registry.sh

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  ORIGINAL_PATH="$PATH"
  _lh_dependency_registry_reset
}

teardown() {
  PATH="$ORIGINAL_PATH"
  teardown_project
}

@test "buildDeps publishes production dependency functions without hidden overrides" {
  deps_config="${BATS_TEST_TMPDIR}/deps.env"

  cat > "$deps_config" <<'EOF'
LUMBERHACK_DEP_CODING_AGENT_RUN="_deps_phase2_agent_run"
LUMBERHACK_DEP_POLICY_ADAPTER_LIST="critical"
EOF

  buildDeps "$deps_config" "phase2-mode"

  [[ "${LH_DEP_FN_MAP[coding_agent.run]}" == "_deps_default_coding_agent_run" ]]
  [[ "${LH_DEP_FN_MAP[adapter.list]}" == "_deps_default_adapter_list" ]]
}

@test "depsCall invokes mapped functions and fails for missing or unresolved keys" {
  _deps_phase2_invoke() {
    printf 'called:%s' "$1"
  }

  LH_DEP_FN_MAP["phase2.call"]="_deps_phase2_invoke"
  LH_DEP_FN_MAP["phase2.broken"]="no_such_dependency_function"

  run depsCall "phase2.call" "ready"
  [ "$status" -eq 0 ]
  [ "$output" = "called:ready" ]

  run depsCall "phase2.broken"
  [ "$status" -eq 1 ]

  run depsCall "phase2.missing"
  [ "$status" -eq 1 ]
}
