#!/usr/bin/env bats
# tests/unit/adapter_registry.bats — tests for adapter registry helpers

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
}

teardown() {
  teardown_project
}

make_fake_adapter_root() {
  local root="$1"

  mkdir -p "$root/adapters/ticket_managers/alpha" "$root/adapters/ticket_managers/beta" "$root/adapters/ticket_managers/zeta"
  printf '# Alpha adapter\n' > "$root/adapters/ticket_managers/alpha/AGENTS.md"
  printf '# Beta adapter\n' > "$root/adapters/ticket_managers/beta/AGENTS.md"
  printf '# Zeta adapter\n' > "$root/adapters/ticket_managers/zeta/AGENTS.md"
  cat > "$root/adapters/ticket_managers/alpha/adapter.sh" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--capabilities" ]]; then
  jq -n '{ok:true,status:"operational",operations:["import_tickets"],error:null}'
  exit 0
fi
exit 0
EOF
  cat > "$root/adapters/ticket_managers/beta/adapter.sh" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--capabilities" ]]; then
  jq -n '{ok:true,status:"operational",operations:["import_tickets"],error:null}'
  exit 0
fi
exit 0
EOF
  cat > "$root/adapters/ticket_managers/zeta/adapter.sh" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "--capabilities" ]]; then
  jq -n '{ok:false,status:"scaffold",operations:[],error:"not ready"}'
  exit 1
fi
exit 0
EOF
  printf 'BETA_URL=\n' > "$root/adapters/ticket_managers/beta/config.env"

  mkdir -p "$root/adapters/coding_agents/gamma"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$root/adapters/coding_agents/gamma/adapter.sh"
}

@test "ticket-manager adapter path helpers resolve inside nested adapter root" {
  fake_root="${BATS_TEST_TMPDIR}/fake-lumber-hack"
  make_fake_adapter_root "$fake_root"
  LUMBERHACK_DIR="$fake_root"

  [ "$(_adapter_root)" = "$fake_root/adapters" ]
  [ "$(_ticket_manager_adapter_root)" = "$fake_root/adapters/ticket_managers" ]
  [ "$(_ticket_manager_adapter_dir "beta")" = "$fake_root/adapters/ticket_managers/beta" ]
  [ "$(_ticket_manager_adapter_guide_path "beta")" = "$fake_root/adapters/ticket_managers/beta/AGENTS.md" ]
  [ "$(_ticket_manager_adapter_runner_path "beta")" = "$fake_root/adapters/ticket_managers/beta/adapter.sh" ]
  [ "$(_ticket_manager_adapter_config_path "beta")" = "$fake_root/adapters/ticket_managers/beta/config.env" ]
  [ "$(_adapter_discover_local "beta")" = "$fake_root/adapters/ticket_managers/beta/AGENTS.md" ]
}

@test "coding-agent adapter path helpers resolve inside nested adapter root" {
  fake_root="${BATS_TEST_TMPDIR}/fake-lumber-hack"
  make_fake_adapter_root "$fake_root"
  LUMBERHACK_DIR="$fake_root"

  [ "$(_coding_agent_adapter_root)" = "$fake_root/adapters/coding_agents" ]
  [ "$(_coding_agent_adapter_dir "gamma")" = "$fake_root/adapters/coding_agents/gamma" ]
  [ "$(_coding_agent_adapter_runner_path "gamma")" = "$fake_root/adapters/coding_agents/gamma/adapter.sh" ]
}

@test "_adapter_list_local returns stable sorted ticket-manager adapter names" {
  fake_root="${BATS_TEST_TMPDIR}/fake-lumber-hack"
  make_fake_adapter_root "$fake_root"
  LUMBERHACK_DIR="$fake_root"

  run _adapter_list_local
  [ "$status" -eq 0 ]
  [ "$output" = $'alpha\nbeta\nzeta' ]
}

@test "_coding_agent_adapter_list_local returns stable sorted coding-agent adapter names" {
  fake_root="${BATS_TEST_TMPDIR}/fake-lumber-hack"
  make_fake_adapter_root "$fake_root"
  LUMBERHACK_DIR="$fake_root"

  run _coding_agent_adapter_list_local
  [ "$status" -eq 0 ]
  [ "$output" = "gamma" ]
}

@test "adapter require helpers return clear failure messages" {
  fake_root="${BATS_TEST_TMPDIR}/fake-lumber-hack"
  make_fake_adapter_root "$fake_root"
  LUMBERHACK_DIR="$fake_root"

  run _adapter_require_local ""
  [ "$status" -eq 1 ]
  [[ "$output" == *"No adapter configured. Set ADAPTER in .lumber-hack/config.env."* ]]

  run _adapter_require_local "missing"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Adapter 'missing' is not available or has an unsafe path."* ]]
  [[ "$output" == *"Expected $fake_root/adapters/ticket_managers/missing/adapter.sh and $fake_root/adapters/ticket_managers/missing/AGENTS.md as regular non-link files"* ]]

  run _coding_agent_adapter_require_local ""
  [ "$status" -eq 1 ]
  [[ "$output" == *"No coding agent adapter configured. Set CODING_AGENT in .lumber-hack/config.env."* ]]

  run _coding_agent_adapter_require_local "missing"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Coding agent adapter 'missing' is not available or has an unsafe path."* ]]
  [[ "$output" == *"Expected $fake_root/adapters/coding_agents/missing/adapter.sh as a regular non-link file"* ]]
}

@test "adapter identifiers reject traversal and non-slug names" {
  fake_root="${BATS_TEST_TMPDIR}/fake-lumber-hack"
  make_fake_adapter_root "$fake_root"
  LUMBERHACK_DIR="$fake_root"

  for adapter in ../alpha alpha/beta 'alpha\beta' .alpha alpha. alpha--beta Alpha 'alpha beta'; do
    run _adapter_require_local "$adapter"
    [ "$status" -eq 1 ]
    [[ "$output" == *"identifier '$adapter' is invalid"* ]]

    run _coding_agent_adapter_require_local "$adapter"
    [ "$status" -eq 1 ]
    [[ "$output" == *"identifier '$adapter' is invalid"* ]]
  done
}

@test "adapter directories and files must remain canonical regular non-links" {
  fake_root="${BATS_TEST_TMPDIR}/fake-lumber-hack"
  make_fake_adapter_root "$fake_root"
  mkdir -p "$fake_root/outside/linked"
  printf '# Outside guide\n' > "$fake_root/outside/linked/AGENTS.md"
  printf '#!/usr/bin/env bash\nexit 0\n' > "$fake_root/outside/linked/adapter.sh"
  printf 'OUTSIDE=true\n' > "$fake_root/outside/config.env"
  ln -s "$fake_root/outside/linked" "$fake_root/adapters/ticket_managers/linked" 2>/dev/null || skip "symbolic links are unavailable"
  [[ -L "$fake_root/adapters/ticket_managers/linked" ]] || skip "symbolic links are not represented as links by this shell"
  LUMBERHACK_DIR="$fake_root"

  run _adapter_require_local linked
  [ "$status" -eq 1 ]
  [[ "$output" == *"unsafe path"* ]]

  rm "$fake_root/adapters/ticket_managers/alpha/adapter.sh"
  ln -s "$fake_root/outside/linked/adapter.sh" "$fake_root/adapters/ticket_managers/alpha/adapter.sh"
  run _adapter_require_local alpha
  [ "$status" -eq 1 ]

  rm "$fake_root/adapters/ticket_managers/beta/AGENTS.md"
  ln -s "$fake_root/outside/linked/AGENTS.md" "$fake_root/adapters/ticket_managers/beta/AGENTS.md"
  run _adapter_require_local beta
  [ "$status" -eq 1 ]

  rm "$fake_root/adapters/ticket_managers/zeta/config.env" 2>/dev/null || true
  ln -s "$fake_root/outside/config.env" "$fake_root/adapters/ticket_managers/zeta/config.env"
  run _adapter_require_local zeta
  [ "$status" -eq 1 ]

  run _adapter_list_local
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "adapter capabilities helpers reject scaffold adapters before apply" {
  fake_root="${BATS_TEST_TMPDIR}/fake-lumber-hack"
  make_fake_adapter_root "$fake_root"
  LUMBERHACK_DIR="$fake_root"

  run _adapter_capabilities_json "beta" "$TEST_PROJECT_DIR"
  [ "$status" -eq 0 ]
  [[ "$(printf '%s\n' "$output" | jq -r '.status')" == "operational" ]]
  [[ "$(printf '%s\n' "$output" | jq -r '.operations[0]')" == "import_tickets" ]]

  run _adapter_require_operational "zeta" "$TEST_PROJECT_DIR"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Adapter 'zeta' is not operational (scaffold): not ready"* ]]
}
