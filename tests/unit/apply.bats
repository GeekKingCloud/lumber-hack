#!/usr/bin/env bats
# tests/unit/apply.bats — tests for apply.sh

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"

  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-approved.json" .lumber-hack/runs/001/tickets.json
  _set_config_var "$CONFIG_FILE" "ADAPTER" "test_ticket_manager"
}

teardown() {
  teardown_project
}

@test "apply imports through the selected ticket-manager adapter" {
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" apply --run 001 --json
  [ "$status" -eq 0 ]

  json_output="$(printf '%s\n' "$output" | awk 'found || /^\{/ { found=1; print }')"
  [[ $(echo "$json_output" | jq -r '.status') == "adapter_apply_complete" ]]
  [[ $(echo "$json_output" | jq -r '.adapter') == "test_ticket_manager" ]]
  [[ $(echo "$json_output" | jq -r '.adapter_result.imported_count') == "$(jq 'length' .lumber-hack/runs/001/tickets.json)" ]]
  jq -e '.apply.status == "completed"' .lumber-hack/runs/001/meta.json > /dev/null
  jq -e '.apply.adapter_result.ok == true' .lumber-hack/runs/001/meta.json > /dev/null
  [[ -f ./adapter-apply.log ]]
  [[ $(tail -n 1 ./adapter-apply.log | cut -d'|' -f1) == "import_tickets" ]]
  [[ $(tail -n 1 ./adapter-apply.log | cut -d'|' -f2) == "001" ]]
}

@test "apply records large adapter reports without hitting argv limits" {
  run env APPLY_REPORT_BYTES=3000000 bash "$LUMBERHACK_DIR/lumber-hack.sh" apply --run 001 --json
  [ "$status" -eq 0 ]

  jq -e '.status == "adapter_apply_complete"' .lumber-hack/runs/001/meta.json > /dev/null
  run jq -r '.apply.adapter_result.items[0].notes | length' .lumber-hack/runs/001/meta.json
  [ "$status" -eq 0 ]
  [[ "$output" -ge 3000000 ]]
}

@test "apply writes an adapter request with canonical tickets" {
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" apply --run 001 --json
  [ "$status" -eq 0 ]

  jq -e '.operation == "import_tickets"' .lumber-hack/runs/001/adapter-request.json > /dev/null
  jq -e '.tickets == input' .lumber-hack/runs/001/adapter-request.json .lumber-hack/runs/001/tickets.json > /dev/null
  jq -e '.ok == true and .status == "imported"' .lumber-hack/runs/001/adapter-output.json > /dev/null
}

@test "apply errors when tickets.json is missing" {
  rm -f .lumber-hack/runs/001/tickets.json

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" apply --run 001
  [ "$status" -eq 1 ]
  [[ "$output" == *"Missing tickets.json"* ]]
}

@test "apply requires a configured adapter" {
  _set_config_var "$CONFIG_FILE" "ADAPTER" ""

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" apply --run 001
  [ "$status" -eq 1 ]
  [[ "$output" == *"No adapter configured"* ]]
}

@test "apply rejects adapter override flag" {
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" apply --run 001 --adapter test_ticket_manager
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: unknown option for apply: --adapter"* ]]
}
@test "apply fails before writing request for scaffold adapters" {
  mkdir -p "$TEST_LH_INSTALL_DIR/adapters/ticket_managers/scaffold"
  printf '# Scaffold\n' > "$TEST_LH_INSTALL_DIR/adapters/ticket_managers/scaffold/AGENTS.md"
  cat > "$TEST_LH_INSTALL_DIR/adapters/ticket_managers/scaffold/adapter.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
if [[ "${1:-}" == "--capabilities" ]]; then
  jq -n '{ok:false,status:"scaffold",operations:[],error:"scaffold adapter is not ready"}'
  exit 1
fi
exit 99
EOF
  chmod +x "$TEST_LH_INSTALL_DIR/adapters/ticket_managers/scaffold/adapter.sh"
  _set_config_var "$CONFIG_FILE" "ADAPTER" "scaffold"

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" apply --run 001
  [ "$status" -eq 1 ]
  [[ "$output" == *"Adapter 'scaffold' is not operational (scaffold): scaffold adapter is not ready"* ]]
  [[ ! -f .lumber-hack/runs/001/adapter-request.json ]]
}
