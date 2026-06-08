#!/usr/bin/env bats
# tests/unit/init.bats — tests for init.sh

load '../helpers/setup.bash'

setup() {
  TEST_ROOT="$(mktemp -d)"
  MOCK_BIN_DIR="$TEST_ROOT/mockbin"
  mkdir -p "$MOCK_BIN_DIR"

  cat > "$MOCK_BIN_DIR/git" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ -n "${INIT_TEST_GIT_LOG:-}" ]]; then
  printf '%s\n' "$*" >> "$INIT_TEST_GIT_LOG"
fi
if [[ "${1:-}" == "-C" ]]; then
  shift 2
fi
case "${1:-}" in
  rev-parse)
    count_file="${INIT_TEST_GIT_REV_PARSE_COUNT_FILE:-}"
    count=0
    if [[ -n "$count_file" && -f "$count_file" ]]; then
      count=$(cat "$count_file")
    fi
    count=$((count + 1))
    if [[ -n "$count_file" ]]; then
      printf '%s' "$count" > "$count_file"
    fi
    printf '%s\n' "${INIT_TEST_GIT_HEAD:-abc123}"
    ;;
  pull)
    exit 0
    ;;
  log)
    printf '%s\n' 'abc123 Init update handoff'
    ;;
  *)
    exit 0
    ;;
esac
EOF
  chmod +x "$MOCK_BIN_DIR/git"

  cd "$TEST_ROOT"
}

teardown() {
  [[ -n "${TEST_ROOT:-}" ]] && rm -rf "$TEST_ROOT"
}

@test "init creates project structure and syncs config defaults" {
  touch .gitignore

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" init
  [ "$status" -eq 0 ]

  [[ -d ".lumber-hack" ]]
  [[ -d ".lumber-hack/runs" ]]
  [[ -f ".lumber-hack/config.env" ]]
  grep -q '^LUMBERHACK_LLM_TIMEOUT=' .lumber-hack/config.env
  grep -q '^LUMBERHACK_LLM_DELAY=' .lumber-hack/config.env
  grep -q '^LUMBERHACK_ASSESS_MAX_ROUNDS=' .lumber-hack/config.env
  grep -q '^PIPELINE_TIMEOUT_SCAN=' .lumber-hack/config.env
  grep -q '^PIPELINE_TIMEOUT_GENERAL=' .lumber-hack/config.env
  grep -q '^PIPELINE_WRAPUP_TIMEOUT_SECONDS=' .lumber-hack/config.env
  grep -q '^ADAPTER=$' .lumber-hack/config.env
  grep -q '^CODING_AGENT=$' .lumber-hack/config.env
  [[ "$(grep -n '^ADAPTER=' .lumber-hack/config.env | cut -d: -f1)" -lt "$(grep -n '^LLM_URL=' .lumber-hack/config.env | cut -d: -f1)" ]]
  grep -qF '.lumber-hack/config.env' .gitignore
}

@test "init honors quiet mode via dispatcher" {
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" --quiet init
  [ "$status" -eq 0 ]
  [[ "$output" != *"lumber-hack — init"* ]]
}

@test "init --help is rejected" {
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" init --help
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: unknown option for init: --help"* ]]
}

@test "init rejects json mode" {
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" init --json
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: unknown option for init: --json"* ]]
  [[ ! -d ".lumber-hack" ]]

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" init -j
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: unknown option for init: -j"* ]]
  [[ ! -d ".lumber-hack" ]]
}

@test "init reruns existing projects through update without overwriting config or runs" {
  git_log="$TEST_ROOT/git.log"
  git_rev_parse_count="$TEST_ROOT/git-rev-parse-count"

  mkdir -p .lumber-hack/runs/007 "$TEST_ROOT/home/lumber-hack/.git"
  cat > .lumber-hack/config.env <<'EOF'
LLM_URL="https://example.com/custom"
LLM_MODEL="custom-model"
LLM_API_KEY="custom-key"
ADAPTER="test_ticket_manager"
EOF
  printf '.lumber-hack/config.env\n' > .gitignore
  printf 'keep me\n' > .lumber-hack/runs/007/marker.txt

  run env \
    PATH="$MOCK_BIN_DIR:$PATH" \
    HOME="$TEST_ROOT/home" \
    INIT_TEST_GIT_LOG="$git_log" \
    INIT_TEST_GIT_REV_PARSE_COUNT_FILE="$git_rev_parse_count" \
    bash "$LUMBERHACK_DIR/init.sh"

  [ "$status" -eq 0 ]
  grep -q '^LLM_URL="https://example.com/custom"$' .lumber-hack/config.env
  grep -q '^LLM_MODEL="custom-model"$' .lumber-hack/config.env
  grep -q '^LLM_API_KEY="custom-key"$' .lumber-hack/config.env
  grep -q '^ADAPTER="test_ticket_manager"$' .lumber-hack/config.env
  grep -q '^CODING_AGENT=$' .lumber-hack/config.env
  [[ "$(grep -c '^\.lumber-hack/config\.env$' .gitignore)" == "1" ]]
  [[ -f ".lumber-hack/runs/007/marker.txt" ]]
  grep -q 'pull --ff-only$' "$git_log"
  [[ "$(cat "$git_rev_parse_count")" == "2" ]]
}

@test "interactive adapter configuration writes ticket-manager and available coding-agent selections" {
  fake_lh="$TEST_ROOT/fake-lumber-hack"
  mkdir -p \
    "$fake_lh/adapters/ticket_managers/atoshell" \
    "$fake_lh/adapters/ticket_managers/z-other" \
    "$fake_lh/adapters/coding_agents/alpha" \
    "$fake_lh/adapters/coding_agents/codex"

  touch "$fake_lh/adapters/ticket_managers/atoshell/AGENTS.md"
  touch "$fake_lh/adapters/ticket_managers/z-other/AGENTS.md"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$fake_lh/adapters/ticket_managers/atoshell/adapter.sh"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$fake_lh/adapters/ticket_managers/z-other/adapter.sh"
  printf '#!/usr/bin/env bash\nexit 1\n' > "$fake_lh/adapters/coding_agents/alpha/adapter.sh"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$fake_lh/adapters/coding_agents/codex/adapter.sh"
  chmod +x \
    "$fake_lh/adapters/ticket_managers/atoshell/adapter.sh" \
    "$fake_lh/adapters/ticket_managers/z-other/adapter.sh" \
    "$fake_lh/adapters/coding_agents/alpha/adapter.sh" \
    "$fake_lh/adapters/coding_agents/codex/adapter.sh"

  config_file="$TEST_ROOT/config.env"
  printf 'ADAPTER=\nCODING_AGENT=\n' > "$config_file"

  LUMBERHACK_DIR="$fake_lh"
  source "$LUMBERHACK_REPO_DIR/funcs/adapter_registry.sh"
  source "$LUMBERHACK_REPO_DIR/funcs/init_config.sh"
  _outf() { printf "$@"; }
  ask_pick() {
    local label="$1" default="$2"
    shift 2
    local options=("$@")
    printf '%s' "${options[$default]}"
  }

  _init_configure_adapters "$config_file"

  grep -q '^ADAPTER="atoshell"$' "$config_file"
  grep -q '^CODING_AGENT="codex"$' "$config_file"
}
