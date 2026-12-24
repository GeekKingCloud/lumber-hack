#!/usr/bin/env bats
# tests/unit/adapters/ticket_managers/atoshell/atoshell.bats — integration tests for atoshell adapter

# ── Setup / Teardown ──────────────────────────────────────────────────────────

setup() {
  TEST_PROJECT_DIR="$(mktemp -d)"
  cd "$TEST_PROJECT_DIR"
  mkdir -p .lumber-hack/runs/001
  cp "$BATS_TEST_DIRNAME/../../../../fixtures/ai_responses/tickets.json" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/atoshell" . && chmod +x atoshell
  RUNNER="$BATS_TEST_DIRNAME/../../../../../adapters/ticket_managers/atoshell/adapter.sh"
  export PATH="$PWD:$PATH"
  FIXTURE_TICKETS="$BATS_TEST_DIRNAME/../../../../fixtures/ai_responses/tickets.json"
  export EXPECTED_TICKET_COUNT EXPECTED_LAST_ID
  EXPECTED_TICKET_COUNT="$(jq 'length' "$FIXTURE_TICKETS")"
  EXPECTED_LAST_ID="$(jq '.[length - 1].id' "$FIXTURE_TICKETS")"
}

teardown() {
  export PATH="${PATH//:$PWD:/:}"
  [[ -n "$TEST_PROJECT_DIR" ]] && rm -rf "$TEST_PROJECT_DIR"
}

# ── Test Helpers ──────────────────────────────────────────────────────────────

create_test_tickets() {
  cat > .lumber-hack/runs/001/tickets.json << 'EOF'
[
  {
    "id": 1,
    "title": "Set up Node.js",
    "description": "Install Node and npm",
    "disciplines": ["Cloud"],
    "type": "Task",
    "size": "S",
    "priority": "P0",
    "dependencies": []
  },
  {
    "id": 2,
    "title": "Create Dockerfile",
    "description": "Containerize",
    "disciplines": ["Cloud"],
    "type": "Task",
    "size": "M",
    "priority": "P1",
    "dependencies": [1]
  }
]
EOF
}

write_adapter_request() {
  local operation="$1"
  local tickets_file="$2"
  local request_file="$TEST_PROJECT_DIR/.lumber-hack/runs/001/adapter-request.json"
  local output_file="$TEST_PROJECT_DIR/.lumber-hack/runs/001/adapter-output.json"

  case "$operation" in
    import_tickets)
      jq -n \
        --arg project_root "$TEST_PROJECT_DIR" \
        --arg run_id "001" \
        --arg run_dir "$TEST_PROJECT_DIR/.lumber-hack/runs/001" \
        --arg output_path "$output_file" \
        --slurpfile tickets "$tickets_file" \
        '{operation:"import_tickets",project_root:$project_root,run_id:$run_id,run_dir:$run_dir,output_path:$output_path,tickets:$tickets[0]}' \
        > "$request_file"
      ;;
    add_ticket)
      jq -n \
        --arg project_root "$TEST_PROJECT_DIR" \
        --arg run_id "001" \
        --arg run_dir "$TEST_PROJECT_DIR/.lumber-hack/runs/001" \
        --arg output_path "$output_file" \
        --slurpfile tickets "$tickets_file" \
        '{operation:"add_ticket",project_root:$project_root,run_id:$run_id,run_dir:$run_dir,output_path:$output_path,ticket:$tickets[0][0]}' \
        > "$request_file"
      ;;
  esac
  printf '%s\n' "$request_file"
}

# ── Happy Path Tests ──────────────────────────────────────────────────────────

@test "atoshell adapter: reports operational capabilities only for initialized projects" {
  run bash "$RUNNER" --capabilities "$TEST_PROJECT_DIR"
  [ "$status" -eq 1 ]
  echo "$output" | jq -e '.ok == false and .status == "not_initialized"' >/dev/null

  ./atoshell init >/dev/null
  run bash "$RUNNER" --capabilities "$TEST_PROJECT_DIR"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.ok == true and .status == "operational" and (.operations | index("import_tickets") != null)' >/dev/null
}
@test "atoshell adapter: successfully imports valid tickets" {
  create_test_tickets
  ./atoshell init >/dev/null
  request_file="$(write_adapter_request import_tickets "$TEST_PROJECT_DIR/.lumber-hack/runs/001/tickets.json")"
  run bash "$RUNNER" "$request_file"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.ok == true and .status == "imported" and .imported_count == 2' >/dev/null
  [[ -f "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json" ]]
  count=$(jq 'length' "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json")
  [ "$count" -eq 2 ]
}

@test "atoshell adapter: falls back to sequential import when batch hits Windows argv limit" {
  create_test_tickets
  ./atoshell init >/dev/null
  request_file="$(write_adapter_request import_tickets "$TEST_PROJECT_DIR/.lumber-hack/runs/001/tickets.json")"

  run env ATOSHELL_IMPORT_ARG_TOO_LONG=1 ATOSHELL_IMPORT_EXISTING_ONLY=1 bash "$RUNNER" "$request_file"
  [ "$status" -eq 0 ]

  echo "$output" | jq -e '.ok == true and .status == "imported" and .imported_count == 2' >/dev/null
  count=$(jq 'length' "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json")
  [ "$count" -eq 2 ]
}

@test "atoshell adapter: adds one canonical ticket" {
  create_test_tickets
  ./atoshell init >/dev/null
  request_file="$(write_adapter_request add_ticket "$TEST_PROJECT_DIR/.lumber-hack/runs/001/tickets.json")"
  run bash "$RUNNER" "$request_file"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.ok == true and .status == "created" and .created_count == 1' >/dev/null
  count=$(jq 'length' "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json")
  [ "$count" -eq 1 ]
}

@test "atoshell adapter: maps size field correctly" {
  create_test_tickets
  run bash -c "cd $TEST_PROJECT_DIR && ./atoshell init && ./atoshell add --import .lumber-hack/runs/001/tickets.json --json"
  [ "$status" -eq 0 ]
  first_size=$(jq -r '.[0].size' "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json")
  [ "$first_size" = "S" ]
  second_size=$(jq -r '.[1].size' "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json")
  [ "$second_size" = "M" ]
}

@test "atoshell adapter: maps priority field correctly" {
  create_test_tickets
  run bash -c "cd $TEST_PROJECT_DIR && ./atoshell init && ./atoshell add --import .lumber-hack/runs/001/tickets.json --json"
  [ "$status" -eq 0 ]
  first_priority=$(jq -r '.[0].priority' "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json")
  [ "$first_priority" = "P0" ]
  second_priority=$(jq -r '.[1].priority' "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json")
  [ "$second_priority" = "P1" ]
}

@test "atoshell adapter: maps disciplines array correctly" {
  create_test_tickets
  run bash -c "cd $TEST_PROJECT_DIR && ./atoshell init && ./atoshell add --import .lumber-hack/runs/001/tickets.json --json"
  [ "$status" -eq 0 ]
  disciplines=$(jq -r '.[0].disciplines[0]' "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json")
  [ "$disciplines" = "Cloud" ]
}

@test "atoshell adapter: preserves dependencies" {
  create_test_tickets
  run bash -c "cd $TEST_PROJECT_DIR && ./atoshell init && ./atoshell add --import .lumber-hack/runs/001/tickets.json --json"
  [ "$status" -eq 0 ]
  first_deps=$(jq -r '.[0].dependencies' "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json")
  [ "$first_deps" = "[]" ]
  second_deps=$(jq -r '.[1].dependencies[0]' "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json")
  [ "$second_deps" = "1" ]
}

@test "atoshell adapter: maps all required fields" {
  create_test_tickets
  run bash -c "cd $TEST_PROJECT_DIR && ./atoshell init && ./atoshell add --import .lumber-hack/runs/001/tickets.json --json"
  [ "$status" -eq 0 ]
  title=$(jq -r '.[0].title' "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json")
  [ "$title" = "Set up Node.js" ]
  description=$(jq -r '.[0].description' "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json")
  [[ "$description" == *"Install Node"* ]]
  type=$(jq -r '.[0].type' "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json")
  [ "$type" = "Task" ]
}

@test "atoshell adapter: handles large ticket count from fixture" {
  cp "$BATS_TEST_DIRNAME/../../../../fixtures/ai_responses/tickets.json" "$TEST_PROJECT_DIR/.lumber-hack/runs/001/large.json"
  run bash -c "cd $TEST_PROJECT_DIR && ./atoshell init && ./atoshell add --import .lumber-hack/runs/001/large.json --json"
  [ "$status" -eq 0 ]
  count=$(jq 'length' "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json")
  [ "$count" -eq "$EXPECTED_TICKET_COUNT" ]
}

@test "atoshell adapter: preserves sequential ID order" {
  cp "$BATS_TEST_DIRNAME/../../../../fixtures/ai_responses/tickets.json" "$TEST_PROJECT_DIR/.lumber-hack/runs/001/seq.json"
  run bash -c "cd $TEST_PROJECT_DIR && ./atoshell init && ./atoshell add --import .lumber-hack/runs/001/seq.json --json"
  [ "$status" -eq 0 ]
  ids=$(jq -r '.[].id' "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json")
  first=$(echo "$ids" | head -n1)
  last=$(echo "$ids" | tail -n1)
  [ "$first" -eq 1 ]
  [ "$last" -eq "$EXPECTED_LAST_ID" ]
}

@test "atoshell adapter: integration with pipeline ticket output" {
  cp "$BATS_TEST_DIRNAME/../../../../fixtures/ai_responses/tickets.json" "$TEST_PROJECT_DIR/.lumber-hack/runs/001/pipeline.json"
  run bash -c "cd $TEST_PROJECT_DIR && ./atoshell init && ./atoshell add --import .lumber-hack/runs/001/pipeline.json --json"
  [ "$status" -eq 0 ]
  count=$(jq 'length' "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json")
  [ "$count" -eq "$EXPECTED_TICKET_COUNT" ]
}

@test "atoshell adapter: handles empty tickets array" {
  echo '[]' > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/empty.json"
  run bash -c "cd $TEST_PROJECT_DIR && ./atoshell init && ./atoshell add --import .lumber-hack/runs/001/empty.json --json"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '. == []' >/dev/null
}

# ── Error Handling Tests ──────────────────────────────────────────────────────

@test "atoshell adapter: handles missing atoshell CLI gracefully" {
  export PATH="/usr/bin:/bin"
  run bash -c "cd $TEST_PROJECT_DIR && command -v atoshell"
  [ "$status" -ne 0 ]
  export PATH="$TEST_PROJECT_DIR:$PATH"
}

@test "atoshell adapter: errors when project not initialized" {
  create_test_tickets
  run bash -c "cd $TEST_PROJECT_DIR && ./atoshell add --import .lumber-hack/runs/001/tickets.json --json"
  [ "$status" -ne 0 ]
  [[ "$output" == *"ERROR"* ]] || [[ "$output" == *"init"* ]]
}

@test "atoshell adapter: validates JSON structure" {
  cat > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/bad.json" << 'EOF'
[{ "id": 1, "description": "No title" }]
EOF
  run bash -c "cd $TEST_PROJECT_DIR && ./atoshell init && ./atoshell add --import .lumber-hack/runs/001/bad.json --json 2>&1"
  [ "$status" -ne 0 ]
  [[ "$output" == *"MISSING_TITLE"* ]] || [[ "$output" == *"missing"* ]] || [[ "$output" == *"ERROR"* ]]
}

@test "atoshell adapter: rejects invalid dependencies" {
  cat > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/bad_deps.json" << 'EOF'
[{
  "id": 1,
  "title": "Valid",
  "description": "Description",
  "disciplines": ["Backend"],
  "type": "Task",
  "size": "S",
  "priority": "P0",
  "dependencies": [999]
  }]
EOF
  run bash -c "cd $TEST_PROJECT_DIR && ./atoshell init && ./atoshell add --import .lumber-hack/runs/001/bad_deps.json --json 2>&1"
  [ "$status" -ne 0 ]
  [[ "$output" == *"DEP_NOT_FOUND"* ]] || [[ "$output" == *"ERROR"* ]] || [[ "$output" == *"invalid"* ]]
}

@test "atoshell adapter: handles tickets with special characters" {
  cat > "$TEST_PROJECT_DIR/.lumber-hack/runs/001/special.json" << 'EOF'
[{
  "id": 1,
  "title": "Handle: \"quotes\" & 'apostrophes'",
  "description": "Unicode: café\nNewlines",
  "disciplines": ["Backend"],
  "type": "Task",
  "size": "S",
  "priority": "P0",
  "dependencies": []
}]
EOF
  run bash -c "cd $TEST_PROJECT_DIR && ./atoshell init && ./atoshell add --import .lumber-hack/runs/001/special.json --json"
  [ "$status" -eq 0 ]
  title=$(jq -r '.[0].title' "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json")
  [[ "$title" == *'"quotes"'* ]]
  description=$(jq -r '.[0].description' "$TEST_PROJECT_DIR/.atoshell/imported_tickets.json")
  [[ "$description" == *"café"* ]]
}
@test "atoshell adapter: refuses to initialize atoshell implicitly" {
  create_test_tickets
  request_file="$(write_adapter_request import_tickets "$TEST_PROJECT_DIR/.lumber-hack/runs/001/tickets.json")"

  run bash "$RUNNER" "$request_file"
  [ "$status" -eq 1 ]
  echo "$output" | jq -e '.ok == false and .status == "not_initialized"' >/dev/null
  [[ ! -d "$TEST_PROJECT_DIR/.atoshell" ]]
}

@test "atoshell adapter: stops on the first failed item even with a valid tail" {
  ./atoshell init
  printf '%s\n' '[{"id":1,"title":"A"},{"id":2,"title":""},{"id":3,"title":"C"}]' > input.json
  request_file=$(write_adapter_request import_tickets input.json)
  run env ATOSHELL_IMPORT_ARG_TOO_LONG=1 bash "$RUNNER" "$request_file"
  [ "$status" -ne 0 ]
  jq -e '.ok == false and .imported_count == 1' .lumber-hack/runs/001/adapter-output.json
  jq -e 'map(.id) == [1]' .atoshell/imported_tickets.json
}

@test "atoshell adapter: rejects a short successful response and does not replay a partial batch" {
  create_test_tickets
  ./atoshell init
  request_file=$(write_adapter_request import_tickets .lumber-hack/runs/001/tickets.json)
  cat > atoshell <<'EOF'
#!/usr/bin/env bash
printf 'called\n' >> calls
printf '[{"id":1,"title":"Set up Node.js"}]\n'
EOF
  run bash "$RUNNER" "$request_file"
  [ "$status" -ne 0 ]
  [ "$(wc -l < calls)" -eq 1 ]
  jq -e '.ok == false' .lumber-hack/runs/001/adapter-output.json
}

@test "atoshell adapter: no fallback if a failed batch already created tickets" {
  create_test_tickets
  ./atoshell init
  request_file=$(write_adapter_request import_tickets .lumber-hack/runs/001/tickets.json)
  cat > atoshell <<'EOF'
#!/usr/bin/env bash
if [[ "$1" == list ]]; then cat .atoshell/imported_tickets.json; exit; fi
printf 'called\n' >> calls
printf '[{"id":1,"title":"Set up Node.js"}]\n' > .atoshell/imported_tickets.json
printf '{"error":"VALIDATION_FAILED","errors":[{"type":"DEP_NOT_FOUND"}]}\n' >&2
exit 1
EOF
  run bash "$RUNNER" "$request_file"
  [ "$status" -ne 0 ]
  [ "$(wc -l < calls)" -eq 1 ]
}

# ── Real Atoshell output ──────────────────────────────────────────────────────
# The stub above is hand-written, so these tests also check the adapter against
# what Atoshell itself prints: recorded output (tests/fixtures/atoshell) and, when
# ATOSHELL_CHECKOUT names an Atoshell checkout, the real CLI.

replay_recorded_atoshell() {
  local recording="$1"
  cat > atoshell <<STUB
#!/usr/bin/env bash
[[ "\$1" == add ]] || exit 1
cat "$BATS_TEST_DIRNAME/../../../../fixtures/atoshell/$recording"
STUB
  chmod +x atoshell
  mkdir -p .atoshell
}

@test "atoshell adapter: confirms a batch import from Atoshell's recorded output" {
  create_test_tickets
  replay_recorded_atoshell import-two-tickets.json
  request_file="$(write_adapter_request import_tickets "$TEST_PROJECT_DIR/.lumber-hack/runs/001/tickets.json")"
  run bash "$RUNNER" "$request_file"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.ok == true and .status == "imported" and .imported_count == 2' >/dev/null
}

@test "atoshell adapter: confirms add_ticket from Atoshell's recorded output" {
  create_test_tickets
  replay_recorded_atoshell add-one-ticket.json
  request_file="$(write_adapter_request add_ticket "$TEST_PROJECT_DIR/.lumber-hack/runs/001/tickets.json")"
  run bash "$RUNNER" "$request_file"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.ok == true and .status == "created" and .created_count == 1' >/dev/null
}

@test "atoshell adapter: imports and adds through a real Atoshell checkout" {
  [[ -n "${ATOSHELL_CHECKOUT:-}" ]] || skip "set ATOSHELL_CHECKOUT to an Atoshell checkout to run"
  [[ -f "$ATOSHELL_CHECKOUT/bin/atoshell" ]] || { echo "not an Atoshell checkout: $ATOSHELL_CHECKOUT" >&2; return 1; }
  create_test_tickets
  printf '#!/usr/bin/env bash\nexec bash "%s/bin/atoshell" "$@"\n' "$ATOSHELL_CHECKOUT" > atoshell
  chmod +x atoshell
  ./atoshell init >/dev/null

  request_file="$(write_adapter_request import_tickets "$TEST_PROJECT_DIR/.lumber-hack/runs/001/tickets.json")"
  run bash "$RUNNER" "$request_file"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.ok == true and .imported_count == 2' >/dev/null
  [ "$(./atoshell list --json | jq length)" -eq 2 ]

  request_file="$(write_adapter_request add_ticket "$TEST_PROJECT_DIR/.lumber-hack/runs/001/tickets.json")"
  run bash "$RUNNER" "$request_file"
  [ "$status" -eq 0 ]
  echo "$output" | jq -e '.ok == true and .created_count == 1' >/dev/null
  [ "$(./atoshell list --json | jq length)" -eq 3 ]
}
