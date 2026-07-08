#!/usr/bin/env bats
# tests/unit/update.bats — tests for update.sh

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  MOCK_BIN_DIR="$TEST_PROJECT_DIR/mockbin"
  UPDATE_HOME="$TEST_PROJECT_DIR/home"
  mkdir -p "$MOCK_BIN_DIR"
  mkdir -p "$UPDATE_HOME"

  cat > "$MOCK_BIN_DIR/curl" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ -n "${UPDATE_TEST_CURL_LOG:-}" ]]; then
  printf '%s\n' "$*" >> "$UPDATE_TEST_CURL_LOG"
fi
cat <<'SCRIPT'
#!/usr/bin/env bash
set -euo pipefail
if [[ -n "${UPDATE_TEST_INSTALLER_MARKER:-}" ]]; then
  printf 'installer-ran\n' > "$UPDATE_TEST_INSTALLER_MARKER"
fi
SCRIPT
EOF
  chmod +x "$MOCK_BIN_DIR/curl"

  cat > "$MOCK_BIN_DIR/git" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ -n "${UPDATE_TEST_GIT_LOG:-}" ]]; then
  printf '%s\n' "$*" >> "$UPDATE_TEST_GIT_LOG"
fi
if [[ "${1:-}" == "-C" ]]; then
  shift 2
fi
case "${1:-}" in
  rev-parse)
    count_file="${UPDATE_TEST_GIT_REV_PARSE_COUNT_FILE:-}"
    count=0
    if [[ -n "$count_file" && -f "$count_file" ]]; then
      count=$(cat "$count_file")
    fi
    count=$((count + 1))
    if [[ -n "$count_file" ]]; then
      printf '%s' "$count" > "$count_file"
    fi
    if [[ "${UPDATE_TEST_GIT_ADVANCE_HEAD:-0}" == "1" && "$count" -ge 2 ]]; then
      printf '%s\n' "${UPDATE_TEST_GIT_HEAD_AFTER:-bbb222}"
    else
      printf '%s\n' "${UPDATE_TEST_GIT_HEAD_BEFORE:-aaa111}"
    fi
    ;;
  pull)
    exit 0
    ;;
  log)
    printf '%s\n' "${UPDATE_TEST_GIT_LOG_OUTPUT:-abc123 Update lumber-hack fixtures}"
    ;;
  *)
    exit 0
    ;;
esac
EOF
  chmod +x "$MOCK_BIN_DIR/git"
}

teardown() {
  teardown_project
}

@test "update --walk resolves project root from a nested directory" {
  mkdir -p "$TEST_PROJECT_DIR/sub/dir"
  cd "$TEST_PROJECT_DIR/sub/dir"

  run env \
    HOME="$UPDATE_HOME" \
    PATH="$MOCK_BIN_DIR:$PATH" \
    bash "$LUMBERHACK_DIR/update.sh" --walk

  [ "$status" -eq 0 ]
  [[ -d "$TEST_PROJECT_DIR/.lumber-hack" ]]
}

@test "update pulls from an installed git checkout and preserves the current config" {
  git_log="$TEST_PROJECT_DIR/git.log"
  git_rev_parse_count="$TEST_PROJECT_DIR/git-rev-parse-count"
  mkdir -p "$UPDATE_HOME/lumber-hack/.git"

  run env \
    HOME="$UPDATE_HOME" \
    PATH="$MOCK_BIN_DIR:$PATH" \
    UPDATE_TEST_GIT_LOG="$git_log" \
    UPDATE_TEST_GIT_REV_PARSE_COUNT_FILE="$git_rev_parse_count" \
    bash "$LUMBERHACK_DIR/update.sh"

  [ "$status" -eq 0 ]
  grep -q 'pull --ff-only$' "$git_log"
  [[ "$(cat "$git_rev_parse_count")" == "2" ]]
  grep -q '^CODING_AGENT=$' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
  ! grep -q 'LLM' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
}

@test "update records CLI changes when git pull advances HEAD" {
  git_log="$TEST_PROJECT_DIR/git.log"
  git_rev_parse_count="$TEST_PROJECT_DIR/git-rev-parse-count"
  mkdir -p "$UPDATE_HOME/lumber-hack/.git"

  run env \
    HOME="$UPDATE_HOME" \
    PATH="$MOCK_BIN_DIR:$PATH" \
    UPDATE_TEST_GIT_LOG="$git_log" \
    UPDATE_TEST_GIT_REV_PARSE_COUNT_FILE="$git_rev_parse_count" \
    UPDATE_TEST_GIT_ADVANCE_HEAD=1 \
    UPDATE_TEST_GIT_HEAD_BEFORE=aaa111 \
    UPDATE_TEST_GIT_HEAD_AFTER=bbb222 \
    UPDATE_TEST_GIT_LOG_OUTPUT='abc123 Refresh update coverage' \
    bash "$LUMBERHACK_DIR/update.sh"

  [ "$status" -eq 0 ]
  grep -q 'log --oneline aaa111..bbb222$' "$git_log"
  [[ "$(cat "$git_rev_parse_count")" == "2" ]]
}

@test "update warns with manual reinstall instructions when no git checkout is present" {
  curl_log="$TEST_PROJECT_DIR/curl.log"

  run env \
    HOME="$UPDATE_HOME" \
    PATH="$MOCK_BIN_DIR:$PATH" \
    UPDATE_TEST_CURL_LOG="$curl_log" \
    bash "$LUMBERHACK_DIR/update.sh"

  [ "$status" -eq 0 ]
  [[ ! -f "$curl_log" ]]
  [[ "$output" == *"No git repo at $UPDATE_HOME/lumber-hack."* ]]
  [[ "$output" == *'Automatic update is available only for git checkout installs.'* ]]
  [[ "$output" == *'Re-run manually: curl -fsSL https://raw.githubusercontent.com/GeekKingCloud/lumber-hack/main/install.sh | bash'* ]]
  grep -q '^CODING_AGENT=$' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
  ! grep -q 'LLM' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
}

@test "update detects package installs before legacy checkout paths" {
  mkdir -p "$UPDATE_HOME/lumber-hack/.git"
  printf '{"name":"stale-checkout"}\n' > "$UPDATE_HOME/lumber-hack/package.json"
  printf '{"name":"lumber-hack"}\n' > "$LUMBERHACK_DIR/package.json"
  rm -rf "$LUMBERHACK_DIR/.git"

  run env \
    HOME="$UPDATE_HOME" \
    PATH="$MOCK_BIN_DIR:$PATH" \
    bash "$LUMBERHACK_DIR/update.sh"

  [ "$status" -eq 0 ]
  [[ "$output" == *"package-manager install"* ]]
  [[ "$output" == *"npm update -g lumber-hack"* ]]
  grep -q '^CODING_AGENT=$' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
  ! grep -q 'LLM' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
}

@test "update warning does not depend on curl availability" {
  cat > "$TEST_PROJECT_DIR/no-curl.bashenv" <<'EOF'
command() {
  if [[ "${1:-}" == "-v" && "${2:-}" == "curl" ]]; then
    return 1
  fi
  builtin command "$@"
}
EOF

  run env \
    HOME="$UPDATE_HOME" \
    BASH_ENV="$TEST_PROJECT_DIR/no-curl.bashenv" \
    PATH="$MOCK_BIN_DIR:$PATH" \
    bash "$LUMBERHACK_DIR/update.sh"

  [ "$status" -eq 0 ]
  [[ "$output" == *"No git repo at $UPDATE_HOME/lumber-hack."* ]]
  [[ "$output" == *'Automatic update is available only for git checkout installs.'* ]]
  [[ "$output" == *'Re-run manually: curl -fsSL https://raw.githubusercontent.com/GeekKingCloud/lumber-hack/main/install.sh | bash'* ]]
}

@test "update syncs missing config keys into config.env" {
  cat > "$TEST_PROJECT_DIR/.lumber-hack/config.env" <<'EOF'
ADAPTER=atoshell
PIPELINE_TIMEOUT_SCAN=77
LLM_URL=http://old.example
EOF

  run env \
    HOME="$UPDATE_HOME" \
    PATH="$MOCK_BIN_DIR:$PATH" \
    bash "$LUMBERHACK_DIR/update.sh"

  [ "$status" -eq 0 ]
  grep -q '^# .lumber-hack/config.env - lumber-hack project configuration$' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
  grep -q '^# ── Adapters ' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
  grep -q '^LUMBERHACK_ASSESS_MAX_ROUNDS=' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
  grep -q '^PIPELINE_TIMEOUT_SCAN=77$' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
  grep -q '^PIPELINE_TIMEOUT_GENERAL=' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
  grep -q '^PIPELINE_WRAPUP_TIMEOUT_SECONDS=' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
  grep -q '^ADAPTER="atoshell"$' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
  grep -q '^CODING_AGENT=$' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
  grep -q '^VERBOSE_OUTPUT=false$' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
  ! grep -q 'LLM' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
  ! grep -q 'Added by lumber-hack update' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
}

@test "update reruns idempotently without duplicating synced config keys" {
  cat > "$TEST_PROJECT_DIR/.lumber-hack/config.env" <<'EOF'
CODING_AGENT=codex
EOF

  run env \
    HOME="$UPDATE_HOME" \
    PATH="$MOCK_BIN_DIR:$PATH" \
    bash "$LUMBERHACK_DIR/update.sh"
  [ "$status" -eq 0 ]

  run env \
    HOME="$UPDATE_HOME" \
    PATH="$MOCK_BIN_DIR:$PATH" \
    bash "$LUMBERHACK_DIR/update.sh"
  [ "$status" -eq 0 ]

  ! grep -q 'Added by lumber-hack update' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
  [[ "$(grep -c '^PIPELINE_TIMEOUT_SCAN=' "$TEST_PROJECT_DIR/.lumber-hack/config.env")" == "1" ]]
  [[ "$(grep -c '^CODING_AGENT=' "$TEST_PROJECT_DIR/.lumber-hack/config.env")" == "1" ]]
  grep -q '^CODING_AGENT="codex"$' "$TEST_PROJECT_DIR/.lumber-hack/config.env"
  [[ "$(grep -c '^VERBOSE_OUTPUT=' "$TEST_PROJECT_DIR/.lumber-hack/config.env")" == "1" ]]
}

@test "update skips project sync when not inside a lumber-hack project" {
  mkdir -p "$TEST_PROJECT_DIR/outside"
  cd "$TEST_PROJECT_DIR/outside"

  run env \
    HOME="$UPDATE_HOME" \
    PATH="$MOCK_BIN_DIR:$PATH" \
    bash "$LUMBERHACK_DIR/update.sh"

  [ "$status" -eq 0 ]
  [[ "$output" == *'Not inside a lumber-hack project'* ]]
  [[ ! -d "$TEST_PROJECT_DIR/outside/.lumber-hack" ]]
}

@test "update works through a custom wrapper alias" {
  wrapper_path="$(create_dispatch_wrapper lumber)"

  run env PATH="$(dirname "$wrapper_path"):$PATH" "$wrapper_path" update --help

  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
}

@test "update --help prints usage" {
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" update --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
}

@test "update rejects json flags" {
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" update --json
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: unknown option for update: --json"* ]]

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" update -j
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: unknown option for update: -j"* ]]

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" update -j --help
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: unknown option for update: -j"* ]]
  [[ "$output" != *"Usage:"* ]]
}
