#!/usr/bin/env bats
# tests/unit/prompts.bats — prompt wiring tests

@test "prompt files use the command layout" {
  [ -f "$BATS_TEST_DIRNAME/../../prompts/commands/SCAN.md" ]
  [ -f "$BATS_TEST_DIRNAME/../../prompts/commands/ASSESS.md" ]
  [ -f "$BATS_TEST_DIRNAME/../../prompts/commands/DELEGATE.md" ]
  [ -f "$BATS_TEST_DIRNAME/../../prompts/commands/SLICE.md" ]
  [ -f "$BATS_TEST_DIRNAME/../../prompts/commands/TICKET.md" ]
  [ -f "$BATS_TEST_DIRNAME/../../prompts/commands/SOURCE_RESOLVE.md" ]
  [ -f "$BATS_TEST_DIRNAME/../../prompts/REPAIR.md" ]
  [ ! -d "$BATS_TEST_DIRNAME/../../prompts/agent" ]
  [ ! -d "$BATS_TEST_DIRNAME/../../prompts/llm" ]
}

@test "source resolver prompt preserves narrow path-only contract" {
  prompt_file="$BATS_TEST_DIRNAME/../../prompts/commands/SOURCE_RESOLVE.md"

  grep -q 'map the user' "$prompt_file"
  grep -q 'resolved_paths' "$prompt_file"
  grep -q 'must contain only existing local files or folders' "$prompt_file"
  grep -q 'Do not assess the product idea' "$prompt_file"
}

@test "wired prompts use current paths" {
  run bash -lc "cd '$BATS_TEST_DIRNAME/../..' && ! grep -RhoE 'prompts/(agent|llm)/[A-Za-z0-9_-]+\.md' *.sh funcs"
  [ "$status" -eq 0 ]
}

@test "all prompt assets are referenced by runtime prompt wiring" {
  run bash -lc '
    set -euo pipefail
    cd "$1"
    find prompts -type f -name "*.md" | sort | while IFS= read -r prompt_file; do
      grep -R -F -- "$prompt_file" *.sh funcs >/dev/null || {
        printf "Unreferenced prompt asset: %s\n" "$prompt_file" >&2
        exit 1
      }
    done
  ' bash "$BATS_TEST_DIRNAME/../.."
  [ "$status" -eq 0 ]
}

@test "ticket prompts share size and priority standards" {
  prompt_file="$BATS_TEST_DIRNAME/../../prompts/commands/TICKET.md"

  for expected_line in \
    '**Priority Standards:**' \
    'If uncertain, default to `P2`, not `P1`.' \
    '**Size Standards** (agent execution time):' \
    'If uncertain, default to `M`.' \
    'Do not default every ticket to `M / P1`.'
  do
    run grep -nF -- "$expected_line" "$prompt_file"
    [ "$status" -eq 0 ]
  done
}
