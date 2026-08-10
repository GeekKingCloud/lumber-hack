#!/usr/bin/env bats
# tests/unit/source_resolver.bats — interactive source-hint resolution tests

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  MOCK_BIN_DIR=$(create_mock_coding_agent)
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  _setup
}

teardown() {
  teardown_project
}

@test "source resolver accepts exact paths without invoking a coding-agent task" {
  mkdir -p docs
  printf '# Current Architecture\n' > docs/current.md

  run _source_hint_resolve_paths "scan" "docs/current.md"
  [ "$status" -eq 0 ]

  [[ "$output" == *"/docs/current.md"* ]]
  [[ ! -d ".lumber-hack/runtime/source-resolve" ]]
}

@test "source resolver maps a natural-language hint to a local source file" {
  printf 'bitmap fixture\n' > "Player Character Concept Art.bmp"

  run _source_hint_resolve_paths "assess" "There is character concept art in this folder"
  [ "$status" -eq 0 ]

  [[ "$output" == *"Resolving source hint with coding agent"* ]]
  [[ "$output" == *"/Player Character Concept Art.bmp"* ]]
  request_file="$(find .lumber-hack/runtime/source-resolve -name request.json | head -n 1)"
  [[ -f "$request_file" ]]
  jq -e '.stage == "assess" and (.hint | contains("character concept"))' "$request_file" >/dev/null
}

@test "source resolver ignores unresolved natural-language hints without failing" {
  mkdir -p docs
  printf '# Nothing relevant\n' > docs/readme.md

  run _source_hint_resolve_paths "assess" "Some unrelated material that is not here"
  [ "$status" -eq 0 ]

  [[ "$output" == *"Resolving source hint with coding agent"* ]]
  [[ "$output" == *"No matching source was resolved for hint"* ]]
  [[ "$output" != *"Missing context source"* ]]
}
