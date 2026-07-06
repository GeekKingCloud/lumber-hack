#!/usr/bin/env bats
# tests/unit/fixtures.bats — tests for fixture maintenance tooling

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  TEST_ROOT="$(mktemp -d)"
  mkdir -p "$TEST_ROOT/tests/fixtures"
  cp "$REPO_ROOT/tests/fixtures/regenerate_fixtures.sh" "$TEST_ROOT/tests/fixtures/regenerate_fixtures.sh"
}

teardown() {
  [[ -n "${TEST_ROOT:-}" ]] && rm -rf "$TEST_ROOT"
}

@test "fixture regeneration requires an explicit or root project config" {
  run bash "$TEST_ROOT/tests/fixtures/regenerate_fixtures.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: fixture regeneration requires config. Provide --config <path> or create"* ]]
}
