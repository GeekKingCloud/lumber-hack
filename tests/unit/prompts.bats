#!/usr/bin/env bats
# tests/unit/prompts.bats — prompt wiring tests

@test "prompt files use the command layout" {
  [ -f "$BATS_TEST_DIRNAME/../../prompts/commands/SCAN.md" ]
  [ -f "$BATS_TEST_DIRNAME/../../prompts/commands/ASSESS.md" ]
  [ -f "$BATS_TEST_DIRNAME/../../prompts/commands/DELEGATE.md" ]
  [ -f "$BATS_TEST_DIRNAME/../../prompts/commands/SLICE.md" ]
  [ -f "$BATS_TEST_DIRNAME/../../prompts/commands/SLICE_DEPENDENCIES.md" ]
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

  grep -Eq 'Priority Standards' "$prompt_file"
  grep -Eq 'default.*`P2`' "$prompt_file"
  grep -Eq 'Size Standards' "$prompt_file"
  grep -Eq 'default.*`M`' "$prompt_file"
  grep -Eq 'Do not default every ticket to `M / P1`' "$prompt_file"
}

@test "ticket prompt allocates expensive proof without banning legitimate re-proof" {
  prompt_file="$BATS_TEST_DIRNAME/../../prompts/commands/TICKET.md"

  grep -Fq -- '`slices_file`' "$prompt_file"
  grep -Fq -- 'Repeating a cheap existing regression command is allowed' "$prompt_file"
  grep -Fq -- 'one primary owner for the same unchanged behavior and environment' "$prompt_file"
  grep -Fq -- 'materially changes the proven behavior' "$prompt_file"
  grep -Fq -- 'the `overlap` flag must include their IDs in `ticket_ids`' "$prompt_file"
  grep -Fq -- 'identify unique proof already present in the selected slice' "$prompt_file"
}

@test "ticket prompt gives acceptance slices a non-implementation proof contract" {
  prompt_file="$BATS_TEST_DIRNAME/../../prompts/commands/TICKET.md"

  run grep -F 'For `acceptance`, do not add product implementation scope.' "$prompt_file"
  [ "$status" -eq 0 ]
  run grep -F 'Treat `acceptance_for` as proof-ownership context' "$prompt_file"
  [ "$status" -eq 0 ]
}

@test "ticket prompt sizes only uniquely owned work after verification allocation" {
  prompt_file="$BATS_TEST_DIRNAME/../../prompts/commands/TICKET.md"

  grep -Fq -- 'Choose `size` only after the Verification Ownership Pass' "$prompt_file"
  grep -Fq -- '`M` is the normal starting point for one focused browser-component behavior' "$prompt_file"
  grep -Fq -- '`XL` is exceptional' "$prompt_file"
  grep -Fq -- 'does not by itself justify `L` or `XL`' "$prompt_file"
}

@test "realign prompt constrains repairs to declared ticket fields" {
  prompt_file="$BATS_TEST_DIRNAME/../../prompts/REPAIR.md"

  grep -Fq -- "findings for each ticket as its edit budget" "$prompt_file"
  grep -Fq -- 'only `size`, `dependencies`, or `## Dependency Gates` as applicable' "$prompt_file"
  grep -Fq -- 'verification contract, and execution policy byte-for-byte unchanged' "$prompt_file"
  grep -Fq -- 'Never copy or substitute `## Local Verification`, `## Verification Contract`,' "$prompt_file"
  grep -Fq -- 'compare every final ticket with its draft counterpart' "$prompt_file"
  grep -Fq -- 'exact fields or description sections changed for every tweaked ticket' "$prompt_file"
}
