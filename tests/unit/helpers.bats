#!/usr/bin/env bats
# tests/unit/helpers.bats — tests for funcs/helpers.sh
#
# Tests helper functions: config loading, banners, errors, setup/cleanup

load '../helpers/setup.bash'

# -- Setup ---------------------------------------------------------------------
setup() {
  setup_project
  
  # Source the files we need
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  
  cd "$TEST_PROJECT_DIR"
}

# -- Config Loading ------------------------------------------------------------

@test "_load_config: loads from .lumber-hack/config.env" {
  # Call directly so env vars are set in the current shell
  _load_config "$TEST_PROJECT_DIR"

  [[ -n "$LLM_URL" ]]
  [[ -n "$LLM_MODEL" ]]
  [[ "$ADAPTER" == "" ]]
  [[ "$CODING_AGENT" == "" ]]
}

@test "_load_config: handles missing config file gracefully" {
  # Temporarily move config
  mv "$CONFIG_FILE" "$CONFIG_FILE.bak"
  
  # Should not error (uses || true pattern)
  run _load_config "$TEST_PROJECT_DIR"
  [ "$status" -eq 0 ]
  
  # Restore config
  mv "$CONFIG_FILE.bak" "$CONFIG_FILE"
}

@test "_load_config: sets up directory paths" {
  _load_config "$TEST_PROJECT_DIR"
  
  [[ "$LH_DIR" == *".lumber-hack" ]]
  [[ -d "$LH_DIR" ]]
  [[ -d "$RUNS_DIR" ]]
}

@test "_setup: runs complete setup" {
  # Call directly so env vars are set in the current shell
  _setup

  [[ -d "$LH_DIR" ]]
  [[ -n "$LLM_URL" ]]
}

@test "_setup: handles missing config file gracefully" {
  # Remove config but keep .lumber-hack directory
  rm -f "$LH_DIR/config.env"

  # _load_config uses || true for missing file, so _setup succeeds
  _setup

  [[ -d "$LH_DIR" ]]
}

# -- Error Handling ------------------------------------------------------------

@test "_error: prints error message and exits" {
  run bash -c 'source "$0"; _error "Test error message"' "$LUMBERHACK_DIR/funcs/helpers.sh"
  
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: Test error message"* ]]
}

@test "_error: works when sourced" {
  # Wrap in bash -c to test exit behavior
  run bash -c '
    source "$0"
    _error "Another test error"
  ' "$LUMBERHACK_DIR/funcs/helpers.sh"
  
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: Another test error"* ]]
}

# -- Run-Based File Paths ------------------------------------------------------

@test "_get_run_dir: returns run directory path" {
  # Create a run first
  _setup_run > /dev/null 2>&1
  
  run _get_run_dir "$RUN_ID"
  [ "$status" -eq 0 ]
  [[ "$output" == */"runs/$RUN_ID" ]]
}

@test "_get_run_dir: returns error for nonexistent run_id" {
  # Non-existent run directory returns exit 1
  run _get_run_dir "999"
  [ "$status" -eq 1 ]
}

@test "_get_run_file: returns full path in run directory" {
  _setup_run > /dev/null 2>&1
  
  run _get_run_file "test.md"
  [ "$status" -eq 0 ]
  [[ "$output" == */"runs/$RUN_ID/test.md" ]]
}

@test "_get_run_file: works with complex filenames" {
  _setup_run > /dev/null 2>&1
  
  run _get_run_file "complex-file_name.test.json"
  [ "$status" -eq 0 ]
  [[ "$output" == *"complex-file_name.test.json" ]]
}

@test "_get_run_file: returns error for invalid run" {
  _setup_run > /dev/null 2>&1
  first_id="$RUN_ID"
  
  # Create second run
  _setup_run > /dev/null 2>&1
  
  # Get first run explicitly
  run _get_run_file "test.md" "$first_id"
  [ "$status" -eq 0 ]
  [[ "$output" == */"runs/$first_id/test.md" ]]
}

# -- Path Resolution -----------------------------------------------------------

@test "_resolve_project: finds .lumber-hack in current directory" {
  # Already in test project which has .lumber-hack
  run _resolve_project
  [ "$status" -eq 0 ]
  [ "$output" = "$TEST_PROJECT_DIR" ]
}

@test "_resolve_project: searches parent directories" {
  mkdir -p "$TEST_PROJECT_DIR/sub/dir"
  cd "$TEST_PROJECT_DIR/sub/dir"

  run _resolve_project true
  [ "$status" -eq 0 ]
  [ "$output" = "$TEST_PROJECT_DIR" ]
}

@test "_resolve_project: exits when no .lumber-hack found" {
  cd "$BATS_TEST_TMPDIR"

  run _resolve_project
  [ "$status" -ne 0 ]
}

@test "_load_config: loads canonical LLM timeout and delay from config" {
  cat > "$CONFIG_FILE" <<'EOF'
LLM_URL="https://example.com/v1"
LLM_MODEL="test-model"
LLM_API_KEY="test-key"
LUMBERHACK_LLM_TIMEOUT=77
LUMBERHACK_LLM_DELAY=5
LUMBERHACK_ASSESS_MAX_ROUNDS=4
EOF

  _load_config "$TEST_PROJECT_DIR"

  [[ "$LUMBERHACK_LLM_TIMEOUT" == "77" ]]
  [[ "$LUMBERHACK_LLM_DELAY" == "5" ]]
  [[ "$LUMBERHACK_ASSESS_MAX_ROUNDS" == "4" ]]
}

@test "_load_config: treats config.env as inert key-value data" {
  marker="$TEST_PROJECT_DIR/config-executed"
  cat > "$CONFIG_FILE" <<EOF
LLM_URL="https://example.com/v1"
LUMBERHACK_LLM_TIMEOUT=\$(printf executed > "$marker")
ADAPTER="atoshell"
UNKNOWN_KEY="ignored"
EOF

  _load_config "$TEST_PROJECT_DIR"

  [[ ! -f "$marker" ]]
  [[ "$LLM_URL" == "https://example.com/v1" ]]
  [[ "$ADAPTER" == "atoshell" ]]
  [[ "$LUMBERHACK_LLM_TIMEOUT" == "180" ]]
  [[ -z "${UNKNOWN_KEY:-}" ]]
}

@test "_load_config: ignores unsafe unquoted config syntax" {
  cat > "$CONFIG_FILE" <<'EOF'
LLM_URL=https://example.com/v1
LLM_MODEL=bad;value
CODING_AGENT=codex
EOF

  _load_config "$TEST_PROJECT_DIR"

  [[ "$LLM_URL" == "https://example.com/v1" ]]
  [[ "$LLM_MODEL" == "moonshot-v1-32k" ]]
  [[ "$CODING_AGENT" == "codex" ]]
}

@test "config defaults: config_vars defaults are loaded" {
  [[ "$ADAPTER" == "" ]]
  [[ "$CODING_AGENT" == "" ]]
  [[ "$LUMBERHACK_LLM_TIMEOUT" == "180" ]]
  [[ "$TIMEOUT_XS" == "300" ]]
  [[ "$TIMEOUT_XL" == "2700" ]]
  [[ "$PIPELINE_TIMEOUT_SCAN" == "1800" ]]
  [[ "$PIPELINE_TIMEOUT_GENERAL" == "900" ]]
  [[ "$PIPELINE_WRAPUP_TIMEOUT_SECONDS" == "120" ]]
  [[ "$LUMBERHACK_ASSESS_MAX_ROUNDS" == "8" ]]
}

@test "_config_template: renders designed config from config vars" {
  result="$(_config_template)"
  adapter_line=$(printf '%s\n' "$result" | grep -n '^# -- Adapters' | cut -d: -f1)
  llm_line=$(printf '%s\n' "$result" | grep -n '^# -- LLM settings' | cut -d: -f1)

  [[ "$result" == *"# .lumber-hack/config.env - lumber-hack project configuration"* ]]
  [[ "$result" == *$'# -- Adapters'* ]]
  [[ "$result" == *'Available: atoshell, clickup, github-projects, jira'* ]]
  [[ "$result" == *$'ADAPTER=\n'* ]]
  [[ "$result" == *'Available: claude, codex'* ]]
  [[ "$result" == *$'CODING_AGENT='* ]]
  [[ "$result" == *"# -- LLM settings"* ]]
  [[ "$result" == *'LLM_URL="https://api.moonshot.ai/v1"'* ]]
  [[ "$result" == *'LUMBERHACK_ASSESS_MAX_ROUNDS=8'* ]]
  [[ "$result" == *'PIPELINE_WRAPUP_TIMEOUT_SECONDS=120'* ]]
  [[ "$adapter_line" -lt "$llm_line" ]]
}

@test "_config_template matches shipped example config layout" {
  example="$LUMBERHACK_REPO_DIR/.lumber-hack.example/config.env"
  original_lumberhack_dir="$LUMBERHACK_DIR"

  LUMBERHACK_DIR="$LUMBERHACK_REPO_DIR"
  result="$(_config_template)"
  LUMBERHACK_DIR="$original_lumberhack_dir"

  diff -u <(printf '%s\n' "$result") "$example"
}
@test "_ensure_config: fallback without template uses designed config" {
  fake_root="$(mktemp -d)"
  target="$TEST_PROJECT_DIR/fallback-config.env"
  original_lumberhack_dir="$LUMBERHACK_DIR"

  LUMBERHACK_DIR="$fake_root"
  run _ensure_config "$target"
  LUMBERHACK_DIR="$original_lumberhack_dir"

  [ "$status" -eq 0 ]
  grep -q '^# .lumber-hack/config.env - lumber-hack project configuration$' "$target"
  [[ "$(grep -n '^ADAPTER=' "$target" | cut -d: -f1)" -lt "$(grep -n '^LLM_URL=' "$target" | cut -d: -f1)" ]]
  grep -q '^LLM_URL="https://api.moonshot.ai/v1"$' "$target"
  grep -q '^CODING_AGENT=$' "$target"
}

@test "_set_config_var: writes numeric values bare and strings quoted" {
  target="$TEST_PROJECT_DIR/set-config.env"
  cat > "$target" <<'EOF'
PIPELINE_TIMEOUT_SCAN=1800
ADAPTER=
CODING_AGENT=codex
EOF

  _set_config_var "$target" "PIPELINE_TIMEOUT_SCAN" "77"
  _set_config_var "$target" "ADAPTER" "atoshell"
  _set_config_var "$target" "CODING_AGENT" ""

  grep -q '^PIPELINE_TIMEOUT_SCAN=77$' "$target"
  grep -q '^ADAPTER="atoshell"$' "$target"
  grep -q '^CODING_AGENT=$' "$target"
}

@test "_sync_config_vars: commented keys count as existing and are not duplicated" {
  cat > "$CONFIG_FILE" <<'EOF'
#LLM_URL="https://example.com/v1"
LLM_MODEL="test-model"
LLM_API_KEY="test-key"
EOF

  _sync_config_vars "$CONFIG_FILE"
  _sync_config_vars "$CONFIG_FILE"

  [[ "$(grep -c '^[#]*LLM_URL=' "$CONFIG_FILE")" == "1" ]]
  [[ "$(grep -c '^PIPELINE_TIMEOUT_SCAN=' "$CONFIG_FILE")" == "1" ]]
}

# -- Cleanup -------------------------------------------------------------------
teardown() {
  teardown_project
}
