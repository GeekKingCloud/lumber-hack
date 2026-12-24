#!/usr/bin/env bats
# tests/unit/adapters/coding_agents/codex/codex.bats — codex coding-agent adapter contract

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../../../../.." && pwd)"
  RUNNER="$REPO_ROOT/adapters/coding_agents/codex/adapter.sh"
  TEST_PROJECT_DIR="$(mktemp -d)"
  BIN_DIR="$TEST_PROJECT_DIR/bin"
  mkdir -p "$BIN_DIR"
  PROMPT_FILE="$BATS_TEST_DIRNAME/../prompt.md"
  OUTPUT_FILE="$TEST_PROJECT_DIR/output.md"
}

teardown() {
  [[ -n "${TEST_PROJECT_DIR:-}" ]] && rm -rf "$TEST_PROJECT_DIR"
}

@test "codex coding-agent adapter reports its name" {
  run bash "$RUNNER" --name
  [ "$status" -eq 0 ]
  [ "$output" = "codex" ]
}

@test "codex coding-agent adapter availability uses PATH command" {
  cat > "$BIN_DIR/codex" <<'SCRIPT'
#!/usr/bin/env bash
exit 0
SCRIPT
  chmod +x "$BIN_DIR/codex"

  run env PATH="$BIN_DIR:$PATH" CODEX_CMD=missing-codex bash "$RUNNER" --check
  [ "$status" -eq 0 ]
}

@test "codex coding-agent adapter writes the requested output file" {
  cat > "$BIN_DIR/codex" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
out=""
cwd=""
ignore_user_config=0
read_only=0
workspace_write=0
dangerous=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --output-last-message)
      out="$2"
      shift 2 ;;
    --cd)
      cwd="$2"
      shift 2 ;;
    --ignore-user-config)
      ignore_user_config=1
      shift ;;
    --sandbox)
      [[ "${2:-}" == "read-only" ]] && read_only=1
      [[ "${2:-}" == "workspace-write" ]] && workspace_write=1
      shift 2 ;;
    --dangerously-bypass-approvals-and-sandbox)
      dangerous=1
      shift ;;
    *)
      shift ;;
  esac
done
prompt="$(cat)"
printf 'cwd=%s\nignore_user_config=%s\nread_only=%s\nworkspace_write=%s\ndangerous=%s\nprompt=%s\n' "$cwd" "$ignore_user_config" "$read_only" "$workspace_write" "$dangerous" "$prompt" > "$out"
SCRIPT
  chmod +x "$BIN_DIR/codex"

  run env PATH="$BIN_DIR:$PATH" CODEX_CMD=missing-codex bash "$RUNNER" inspect "$TEST_PROJECT_DIR" "$PROMPT_FILE" "$OUTPUT_FILE" 30 1 scan
  [ "$status" -eq 0 ]
  grep -q "cwd=$TEST_PROJECT_DIR" "$OUTPUT_FILE"
  grep -q "ignore_user_config=1" "$OUTPUT_FILE"
  grep -q "read_only=1" "$OUTPUT_FILE"
  grep -q "workspace_write=0" "$OUTPUT_FILE"
  grep -q "dangerous=0" "$OUTPUT_FILE"
  grep -q "Inspect the project." "$OUTPUT_FILE"
}

@test "codex coding-agent adapter uses workspace-write sandbox for artifact mode" {
  cat > "$BIN_DIR/codex" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
out=""
read_only=0
workspace_write=0
dangerous=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --output-last-message)
      out="$2"
      shift 2 ;;
    --sandbox)
      [[ "${2:-}" == "read-only" ]] && read_only=1
      [[ "${2:-}" == "workspace-write" ]] && workspace_write=1
      shift 2 ;;
    --dangerously-bypass-approvals-and-sandbox)
      dangerous=1
      shift ;;
    *)
      shift ;;
  esac
done
cat > /dev/null
printf 'read_only=%s\nworkspace_write=%s\ndangerous=%s\n' "$read_only" "$workspace_write" "$dangerous" > "$out"
SCRIPT
  chmod +x "$BIN_DIR/codex"

  run env PATH="$BIN_DIR:$PATH" CODEX_CMD=missing-codex bash "$RUNNER" artifact "$TEST_PROJECT_DIR" "$PROMPT_FILE" "$OUTPUT_FILE" 30 1 ticket
  [ "$status" -eq 0 ]
  grep -q "read_only=0" "$OUTPUT_FILE"
  grep -q "workspace_write=1" "$OUTPUT_FILE"
  grep -q "dangerous=0" "$OUTPUT_FILE"
}

@test "codex coding-agent adapter cannot bypass the sandbox even if passed execute" {
  cat > "$BIN_DIR/codex" <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
out=""
read_only=0
dangerous=0
while [[ $# -gt 0 ]]; do
  case "$1" in
    --output-last-message)
      out="$2"
      shift 2 ;;
    --sandbox)
      [[ "${2:-}" == "read-only" ]] && read_only=1
      shift 2 ;;
    --dangerously-bypass-approvals-and-sandbox)
      dangerous=1
      shift ;;
    *)
      shift ;;
  esac
done
cat > /dev/null
printf 'read_only=%s\ndangerous=%s\n' "$read_only" "$dangerous" > "$out"
SCRIPT
  chmod +x "$BIN_DIR/codex"

  run env PATH="$BIN_DIR:$PATH" CODEX_CMD=missing-codex bash "$RUNNER" execute "$TEST_PROJECT_DIR" "$PROMPT_FILE" "$OUTPUT_FILE" 30 1 realign
  [ "$status" -eq 0 ]
  grep -q "read_only=1" "$OUTPUT_FILE"
  grep -q "dangerous=0" "$OUTPUT_FILE"
}
