#!/usr/bin/env bats
# tests/unit/package.bats - npm-compatible package metadata

load '../helpers/setup.bash'

@test "package: metadata exposes public bin entries" {
  expected_version="$(cat "$LUMBERHACK_REPO_DIR/VERSION")"

  jq -e \
    --arg expected_version "$expected_version" \
    '.name == "lumber-hak"
     and .version == $expected_version
     and .license == "GPL-3.0-only"
     and .bin.lumberhack == "bin/lumberhack.js"
     and .bin.lumber == "bin/lumberhack.js"
     and .bin.lh == "bin/lumberhack.js"
     and .bin["lumber-hack"] == "bin/lumberhack.js"' \
    "$LUMBERHACK_REPO_DIR/package.json" >/dev/null
}

@test "package: VERSION matches package.json version" {
  run bash -c 'printf "%s" "$(cat "$1")"' _ "$LUMBERHACK_REPO_DIR/VERSION"
  [ "$status" -eq 0 ]
  [ "$output" = "$(jq -r '.version' "$LUMBERHACK_REPO_DIR/package.json")" ]
}

_node_bash_path() {
  local bash_path
  bash_path="$(command -v bash)"
  if command -v cygpath >/dev/null 2>&1; then
    cygpath -w "$bash_path"
  else
    printf '%s' "$bash_path"
  fi
}

@test "package: node launcher prints version" {
  command -v node >/dev/null 2>&1 || skip "node not available"
  expected_version="$(cat "$LUMBERHACK_REPO_DIR/VERSION")"

  run node "$LUMBERHACK_REPO_DIR/bin/lumberhack.js" version
  [ "$status" -eq 0 ]
  [ "$output" = "lumber-hack $expected_version" ]
}

@test "package: node launcher honors LUMBERHACK_BASH override" {
  command -v node >/dev/null 2>&1 || skip "node not available"
  command -v bash >/dev/null 2>&1 || skip "bash not available"
  expected_version="$(cat "$LUMBERHACK_REPO_DIR/VERSION")"

  run env LUMBERHACK_BASH="$(_node_bash_path)" node "$LUMBERHACK_REPO_DIR/bin/lumberhack.js" version
  [ "$status" -eq 0 ]
  [ "$output" = "lumber-hack $expected_version" ]
}

@test "package: node launcher explains missing Bash dependency" {
  command -v node >/dev/null 2>&1 || skip "node not available"

  run env LUMBERHACK_BASH="$BATS_TEST_TMPDIR/missing-bash" node "$LUMBERHACK_REPO_DIR/bin/lumberhack.js" version
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: failed to launch "*"/missing-bash:"* ]]
  [[ "$output" == *"lumber-hack package installs require Bash 4.3 or newer."* ]]
  [[ "$output" == *"On Windows, install Git Bash or set LUMBERHACK_BASH to a Bash executable."* ]]
}

@test "package: dry-run tarball includes runtime files and excludes test files" {
  command -v npm >/dev/null 2>&1 || skip "npm not available"

  run bash -c 'npm pack "$1" --dry-run --json --pack-destination "$2" 2>/dev/null' _ "$LUMBERHACK_REPO_DIR" "$BATS_TEST_TMPDIR"
  [ "$status" -eq 0 ]

  printf '%s' "$output" > "$BATS_TEST_TMPDIR/npm-pack.json"
  jq -e '
    (if type == "array" then .[0] else .["lumber-hak"] end).files
    | map(.path) as $paths
    | ($paths | index("package.json"))
    and ($paths | index("lumber-hack.sh"))
    and ($paths | index("resume.sh"))
    and ($paths | index("retry.sh"))
    and ($paths | index("clean.sh"))
    and ($paths | index("bin/lumberhack.js"))
    and ($paths | index("bin/lumberhack"))
    and ($paths | index("bin/lumber"))
    and ($paths | index("bin/lh"))
    and ($paths | index("bin/lumber-hack"))
    and ($paths | index("funcs/helpers.sh"))
    and ($paths | index("funcs/help/run.txt"))
    and ($paths | index("funcs/run_cleanup.sh"))
    and ($paths | index("funcs/run_retry.sh"))
    and ($paths | index("prompts/commands/ASSESS.md"))
    and ($paths | index("adapters/coding_agents/codex/adapter.sh"))
    and ($paths | index(".lumber-hack.example/config.env"))
    and all($paths[]; startswith("tests/") | not)
    and all($paths[]; startswith(".github/") | not)
  ' "$BATS_TEST_TMPDIR/npm-pack.json" >/dev/null
}

@test "package: subcommands keep the selected Bash even with an unusable bash on PATH" {
  local chosen
  chosen=$(_node_bash_path)
  printf '#!/bin/sh\nexit 77\n' > "$BATS_TEST_TMPDIR/bash"
  chmod +x "$BATS_TEST_TMPDIR/bash"
  run env PATH="$BATS_TEST_TMPDIR:$PATH" LUMBERHACK_BASH="$chosen" node "$LUMBERHACK_REPO_DIR/bin/lumberhack.js" resume --help
  [ "$status" -eq 0 ]
  [[ "$output" == *Usage:* ]]
}
