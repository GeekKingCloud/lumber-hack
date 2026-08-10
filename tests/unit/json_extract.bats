#!/usr/bin/env bats
# tests/unit/json_extract.bats - tests for funcs/json_extract.sh

load '../helpers/setup.bash'

setup() {
  setup_project
  source "$LUMBERHACK_DIR/funcs/json_extract.sh"
}

teardown() {
  teardown_project
}

@test "json extract: extracts JSON from markdown code blocks" {
  input=$'Here is JSON:\n```json\n{"key":"value","number":42}\n```'

  run _extract_json "$input"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.key == "value" and .number == 42' >/dev/null
}

@test "json extract: handles plain JSON" {
  run _extract_json '{"status":"ok","items":[1,2,3]}'
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.status == "ok" and (.items | length == 3)' >/dev/null
}

@test "json extract: handles malformed JSON gracefully" {
  run _extract_json 'not json at all'
  [ "$status" -eq 1 ]
}

@test "json extract: returns empty array for empty input" {
  run _extract_json ''
  [ "$status" -eq 0 ]
  [ "$output" = '[]' ]
}

@test "json extract: handles nested JSON objects" {
  input='{"outer":{"inner":{"value":"test"}},"array":[{"id":1},{"id":2}]}'

  run _extract_json "$input"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.outer.inner.value == "test" and (.array | length == 2)' >/dev/null
}

@test "json extract: extracts embedded JSON from prose" {
  input='The task result is {"ok":true,"count":3} and that is all.'

  run _extract_json "$input"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.ok == true and .count == 3' >/dev/null
}

@test "json extract: prefers the larger embedded payload over earlier fragments" {
  input='First {"note":"small"}. Final {"items":[{"id":1},{"id":2}],"ok":true}.'

  run _extract_json "$input"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.ok == true and (.items | length == 2)' >/dev/null
}
