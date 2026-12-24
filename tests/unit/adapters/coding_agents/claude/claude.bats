#!/usr/bin/env bats
# tests/unit/adapters/coding_agents/claude/claude.bats — claude coding-agent adapter contract

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../../../../.." && pwd)"
  RUNNER="$REPO_ROOT/adapters/coding_agents/claude/adapter.sh"
  TEST_PROJECT_DIR="$(mktemp -d)"
  BIN_DIR="$TEST_PROJECT_DIR/bin"
  mkdir -p "$BIN_DIR"
  PROMPT_FILE="$BATS_TEST_DIRNAME/../prompt.md"
  OUTPUT_FILE="$TEST_PROJECT_DIR/output.md"
}

teardown() {
  [[ -n "${TEST_PROJECT_DIR:-}" ]] && rm -rf "$TEST_PROJECT_DIR"
}

@test "claude coding-agent adapter reports its name" {
  run bash "$RUNNER" --name
  [ "$status" -eq 0 ]
  [ "$output" = "claude" ]
}

@test "claude coding-agent adapter availability uses PATH command" {
  cat > "$BIN_DIR/claude" <<'SCRIPT'
#!/usr/bin/env bash
exit 0
SCRIPT
  chmod +x "$BIN_DIR/claude"

  run env PATH="$BIN_DIR:$PATH" CLAUDE_CMD=missing-claude bash "$RUNNER" --check
  [ "$status" -eq 0 ]
}

@test "claude coding-agent adapter writes the requested output file" {
  cat > "$BIN_DIR/claude" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
printf 'args=%s\n' "$*"
cat
SCRIPT
  chmod +x "$BIN_DIR/claude"

  run env PATH="$BIN_DIR:$PATH" CLAUDE_CMD=missing-claude bash "$RUNNER" inspect "$TEST_PROJECT_DIR" "$PROMPT_FILE" "$OUTPUT_FILE" 30 1 scan
  [ "$status" -eq 0 ]
  grep -q -- '--print --output-format text --bare' "$OUTPUT_FILE"
  grep -q -- '--permission-mode plan' "$OUTPUT_FILE"
  ! grep -q -- 'acceptEdits' "$OUTPUT_FILE"
  grep -q "Inspect the project." "$OUTPUT_FILE"
}

@test "claude streams large prompts byte for byte without putting them in argv" {
  cat > "$BIN_DIR/claude" <<'SCRIPT'
#!/usr/bin/env bash
[[ "$*" != *aaaa* ]] || exit 1
cat
SCRIPT
  chmod +x "$BIN_DIR/claude"
  cd "$TEST_PROJECT_DIR"
  printf '%200000s\n\n' '' | tr ' ' a > large
  run env PATH="$BIN_DIR:$PATH" bash "$RUNNER" inspect "$PWD" "$PWD/large" "$OUTPUT_FILE"
  [ "$status" -eq 0 ]
  cmp large "$OUTPUT_FILE"
}
