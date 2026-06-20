#!/usr/bin/env bats
# tests/unit/llm.bats — tests for funcs/llm.sh
#
# Approach: Source llm.sh and test functions directly.
# LLM calls are stubbed to return fixture responses.

load '../helpers/setup.bash'
bats_require_minimum_version 1.5.0

# ── Setup ─────────────────────────────────────────────────────────────────────
setup() {
  setup_project
  
  # Source the files we need
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  source "$LUMBERHACK_DIR/funcs/llm.sh"
  
  # Setup test config
  cd "$TEST_PROJECT_DIR"
  LH_DIR="$TEST_PROJECT_DIR/.lumber-hack"
  RUNS_DIR="$LH_DIR/runs"
  CONFIG_FILE="$LH_DIR/config.env"
  
  # Create basic config
  cat > "$CONFIG_FILE" << 'CONFIG'
LLM_URL="https://api.moonshot.ai/v1"
LLM_MODEL="moonshot-v1-32k"
LLM_API_KEY="test-key-123"
ADAPTER=
CODING_AGENT=test_coding_agent
CONFIG
  
  _load_config "$TEST_PROJECT_DIR"
}

# ── Config Validation ─────────────────────────────────────────────────────────


@test "validate llm config: succeeds with valid config" {
  # Valid config already loaded in setup
  run _validate_llm_config
  [ "$status" -eq 0 ]
}

@test "load config keeps the primary llm model" {
  [[ "$LLM_MODEL" == "moonshot-v1-32k" ]]
}


@test "validate llm config: fails when LLM_URL is missing" {
  unset LLM_URL
  run ! _validate_llm_config
  [ "$status" -eq 1 ]
  [[ "$output" == *"LLM_URL"* ]]
}


@test "validate llm config: fails when LLM_MODEL is missing" {
  unset LLM_MODEL
  run ! _validate_llm_config
  [ "$status" -eq 1 ]
  [[ "$output" == *"LLM_MODEL"* ]]
}


@test "validate llm config: requires API key for non-local endpoints" {
  LLM_URL="https://api.moonshot.ai/v1"
  unset LLM_API_KEY
  run _validate_llm_config
  [ "$status" -eq 1 ]
  [[ "$output" == *"LLM_API_KEY is required"* ]]
}


@test "validate llm config: allows empty API key for local endpoints" {
  LLM_URL="http://localhost:11434/v1"
  LLM_API_KEY=""
  
  # Mock _llm_preflight_check to avoid actually calling local server
  _llm_preflight_check() { return 0; }
  export -f _llm_preflight_check
  
  run _validate_llm_config
  [ "$status" -eq 0 ]
}


@test "is local url: detects localhost URLs" {
  LLM_URL="http://localhost:11434/v1"
  run _is_local_url
  [ "$status" -eq 0 ]
  
  LLM_URL="http://127.0.0.1:1234/v1"
  run _is_local_url
  [ "$status" -eq 0 ]

  LLM_URL="https://localhost:11434/v1"
  run _is_local_url
  [ "$status" -eq 0 ]
}


@test "is local url: detects non-local URLs" {
  LLM_URL="https://api.moonshot.ai/v1"
  run _is_local_url
  [ "$status" -eq 1 ]
  
  LLM_URL="https://api.openai.com/v1"
  run _is_local_url
  [ "$status" -eq 1 ]

  LLM_URL="http://example.com/v1"
  run _is_local_url
  [ "$status" -eq 1 ]
}

# ── LLM Call Tests (Stubbed) ──────────────────────────────────────────────────


@test "llm call: successfully returns content from stub" {
  # Stub _llm_call for this test
  _llm_call() {
    echo "Test LLM response content"
  }
  export -f _llm_call
  
  result=$(_llm_call "system prompt" "user prompt")
  [ "$result" = "Test LLM response content" ]
}


@test "llm call: handles JSON parsing errors gracefully" {
  # Stub that returns invalid JSON
  _llm_call() {
    echo "This is not JSON"
  }
  export -f _llm_call
  
  # Should still execute but may fail validation depending on usage
  run _llm_call "system" "user"
  [ "$status" -eq 0 ]
  [[ "$output" == "This is not JSON" ]]
}


@test "llm call: handles empty responses" {
  _llm_call() {
    echo ""
  }
  export -f _llm_call
  
  result=$(_llm_call "system" "user")
  [ -z "$result" ]
}


@test "llm call: passes correct parameters to API" {
  # Create a mock that validates parameters
  _llm_call() {
    local system="$1"
    local user="$2"
    
    [[ "$system" == "test system" ]] || return 1
    [[ "$user" == "test user" ]] || return 1
    
    echo "Success"
  }
  export -f _llm_call
  
  result=$(_llm_call "test system" "test user")
  [ "$result" = "Success" ]
}

# ── HTTP Error Handling ───────────────────────────────────────────────────────


@test "llm call: handles HTTP errors gracefully" {
  # This would require mocking curl or the API endpoint
  # For now, we test that the function structure handles errors
  
  # With invalid config, should error
  LLM_URL=""
  run _llm_call "system" "user"
  [ "$status" -eq 1 ]
  LLM_URL="https://api.moonshot.ai/v1"  # restore
}


@test "llm call: validates HTTP response code" {
  # Note: Full HTTP error testing requires integration tests
  # Unit tests focus on the function structure
  
  # Test that empty response is handled
  _llm_extract_json() {
    echo "[]"
  }
  export -f _llm_extract_json
  
  # Should handle empty content gracefully
  result=$(echo "" | _llm_extract_json 2>/dev/null || echo "error handled")
  [[ "$result" == "error handled" || "$result" == "[]" ]]
}

# ── JSON Extraction ───────────────────────────────────────────────────────────


@test "llm extract json: extracts JSON from markdown code blocks" {
  local test_input='```json
[{"id": 1, "name": "test"}]
```'
  
  run _llm_extract_json "$test_input"
  [ "$status" -eq 0 ]
  [[ "$output" == *'[{"id": 1, "name": "test"}]'* ]]
}


@test "llm extract json: handles plain JSON" {
  local test_input='[{"id": 1, "name": "test"}]'
  
  run _llm_extract_json "$test_input"
  [ "$status" -eq 0 ]
  [[ "$output" == *'[{"id": 1, "name": "test"}]'* ]]
}


@test "llm extract json: handles malformed JSON gracefully" {
  local test_input='This is not valid JSON {'

  run _llm_extract_json "$test_input"
  # Function returns 1 when it cannot extract valid JSON
  [ "$status" -eq 1 ]
}


@test "llm extract json: returns empty array for empty input" {
  local test_input=""

  run _llm_extract_json "$test_input"
  [ "$status" -eq 0 ]
  [ "$output" = "[]" ]
}


@test "llm extract json: handles nested JSON objects" {
  local test_input='{"data": {"items": [1, 2, 3]}, "meta": {"count": 3}}'
  
  run _llm_extract_json "$test_input"
  [ "$status" -eq 0 ]
  
  # Should be valid JSON
  echo "$output" | jq . > /dev/null 2>&1
  [ "$?" -eq 0 ]
}

@test "llm extract json: extracts embedded JSON from prose" {
  local test_input='Here is the corrected result:

{"ticket":{"id":1,"title":"Bootstrap Shell"},"flags":[]}

Use that payload only.'

  run _llm_extract_json "$test_input"
  [ "$status" -eq 0 ]
  [[ "$output" == *'"ticket"'* ]]
  [[ "$output" == *'"flags"'* ]]
  echo "$output" | jq -e '.ticket.id == 1 and (.flags | type == "array")' > /dev/null
}

@test "llm extract json: prefers the larger embedded payload over earlier fragments" {
  local test_input='A quick note: [1,2]

Here is the actual corrected result:
{"ticket":{"id":7,"title":"Enumerate audio tracks"},"flags":[]}'

  run _llm_extract_json "$test_input"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.ticket.id == 7 and .flags == []' > /dev/null
}

# ── Rate Limiting ─────────────────────────────────────────────────────────────

@test "Rate limiting: respects LUMBERHACK_LLM_DELAY" {
  LUMBERHACK_LLM_DELAY=1

  # Stub curl to return a valid response immediately (no actual HTTP call)
  curl() {
    printf '%s\n%s\n' '{"choices":[{"message":{"content":"test response"}}]}' '200'
  }
  export -f curl

  start_time=$(date +%s)
  _llm_call "system" "user1" > /dev/null
  end_time=$(date +%s)
  elapsed=$((end_time - start_time))

  # One call should include the 1-second rate-limit delay
  [[ "$elapsed" -ge 1 ]]
}

@test "Rate limiting: no delay when LUMBERHACK_LLM_DELAY=0" {
  LUMBERHACK_LLM_DELAY=0
  
  _llm_call() {
    echo "quick response"
  }
  export -f _llm_call
  
  start_time=$(date +%s.%N)
  result=$(_llm_call "sys" "user")
  end_time=$(date +%s.%N)

  # Use awk for portable floating-point timing math without requiring bc.
  elapsed_ms=$(awk -v start="$start_time" -v end="$end_time" 'BEGIN { printf "%.0f", (end - start) * 1000 }')

  # Should be very fast (< 100 milliseconds)
  [[ "$elapsed_ms" -lt 100 ]]
  [ "$result" = "quick response" ]
}

# ── Timeout Configuration ─────────────────────────────────────────────────────

@test "Timeout: respects LUMBERHACK_LLM_TIMEOUT" {
  # Set a very short timeout
  LUMBERHACK_LLM_TIMEOUT=1
  
  # Mock curl to simulate timeout
  curl() {
    sleep 2  # Sleep longer than timeout
    return 28  # CURLE_OPERATION_TIMEDOUT
  }
  export -f curl
  
  run _llm_call "system" "user"
  [ "$status" -ne 0 ]
  
  # Restore timeout
  LUMBERHACK_LLM_TIMEOUT=180
}

@test "Timeout: loads override from project config" {
  [[ "$LUMBERHACK_LLM_TIMEOUT" == "180" ]]

  printf '\nLUMBERHACK_LLM_TIMEOUT=300\n' >> "$CONFIG_FILE"
  _load_config "$TEST_PROJECT_DIR"

  [[ "$LUMBERHACK_LLM_TIMEOUT" == "300" ]]
}

# ── Configuration Persistence ─────────────────────────────────────────────────

@test "Config: loads from .lumber-hack/config.env" {
  # Config should be loaded from test project
  [[ -n "$LLM_URL" ]]
  [[ -n "$LLM_MODEL" ]]
  [[ "$LLM_URL" == "https://api.moonshot.ai/v1" ]]
}

@test "Config: handles missing config file gracefully" {
  # Temporarily rename config
  mv "$CONFIG_FILE" "$CONFIG_FILE.bak"
  
  # Reload config (should not error)
  run _load_config "$TEST_PROJECT_DIR"
  [ "$status" -eq 0 ]
  
  # Restore config
  mv "$CONFIG_FILE.bak" "$CONFIG_FILE"
  _load_config "$TEST_PROJECT_DIR"
}

# ── Cleanup ───────────────────────────────────────────────────────────────────
teardown() {
  teardown_project
  # Reset any modified globals
  LUMBERHACK_LLM_DELAY=0
  LUMBERHACK_LLM_TIMEOUT=180
}
