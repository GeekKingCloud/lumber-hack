#!/usr/bin/env bats
# tests/unit/json.bats - tests for funcs/json.sh

load '../helpers/setup.bash'

setup() {
  setup_project
  source "$LUMBERHACK_DIR/funcs/json.sh"
}

teardown() {
  teardown_project
}

@test "json extract: extracts JSON from markdown code blocks" {
  test_input='Here is the JSON:
```json
{"key": "value"}
```
Done.'

  run _json_extract "$test_input"
  [ "$status" -eq 0 ]
  [ "$output" = '{"key": "value"}' ]
}

@test "json extract: handles plain JSON" {
  test_input='{"direct": true}'

  run _json_extract "$test_input"
  [ "$status" -eq 0 ]
  [ "$output" = '{"direct": true}' ]
}

@test "json extract: handles malformed JSON gracefully" {
  test_input='This is not JSON'

  run _json_extract "$test_input"
  [ "$status" -eq 1 ]
  [[ "$output" == *"could not extract valid JSON"* ]]
}

@test "json extract: returns empty array for empty input" {
  run _json_extract ""
  [ "$status" -eq 0 ]
  [ "$output" = "[]" ]
}

@test "json extract: handles nested JSON objects" {
  test_input='```json
{"outer": {"inner": [1, 2, 3]}}
```'

  run _json_extract "$test_input"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.outer.inner[2] == 3' > /dev/null
}

@test "json extract: extracts embedded JSON from prose" {
  test_input='The agent says: {"answers":{"1":"Use local defaults","2":"Keep it small"}} and stops.'

  run _json_extract "$test_input"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.answers["1"] == "Use local defaults"' > /dev/null
}

@test "json extract: prefers the larger embedded payload over earlier fragments" {
  test_input='First {"kind":"note"} then the real payload {"answers":{"1":"Use defaults","2":"Keep MVP scope"}}.'

  run _json_extract "$test_input"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.answers["2"] == "Keep MVP scope"' > /dev/null
}
