#!/usr/bin/env bats
# tests/unit/prompts.bats — prompt wiring tests

@test "all prompt files are referenced by runtime scripts" {
  expected=$(cd "$BATS_TEST_DIRNAME/../.." && find prompts -mindepth 2 -maxdepth 2 -type f -name '*.md' | sort)
  referenced=$(grep -RhoE 'prompts/(agent|llm)/[A-Za-z0-9_-]+\.md' "$BATS_TEST_DIRNAME/../../"*.sh "$BATS_TEST_DIRNAME/../../funcs" \
    | sort -u)

  [ "$referenced" = "$expected" ]
}

@test "ticket prompts share size and priority standards" {
  prompt_file="$BATS_TEST_DIRNAME/../../prompts/llm/TICKET.md"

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
