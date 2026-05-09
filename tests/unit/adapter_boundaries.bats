#!/usr/bin/env bats
# tests/unit/adapter_boundaries.bats — guard adapter-specific names out of core

load '../helpers/setup.bash'

@test "core files do not contain concrete adapter names or stale coding-agent config" {
  run bash -lc '
    set -euo pipefail
    cd "$1"
    product_pattern="ato""shell|ji""ra|click""up|github-projects|co""dex|cla""ude"
    stale_pattern="CODING_AGENT""_CMD|LUMBERHACK_DEFAULT_CODING_AGENT""_CMD|_coding_agent_""split|_coding_agent_""name|CODING_AGENT""_CMD_PARTS"
    violations=$(
      grep -RInE "${product_pattern}|${stale_pattern}" \
        ./*.sh funcs prompts README.md STYLE.md CHANGELOG.md 2>/dev/null || true
    )
    if [[ -n "$violations" ]]; then
      printf "%s\n" "$violations"
      exit 1
    fi
  ' _ "$LUMBERHACK_DIR"
  [ "$status" -eq 0 ]
}
@test "adapter-specific tests live under adapter kind folders" {
  run bash -lc '
    set -euo pipefail
    cd "$1"
    [[ ! -d tests/adapters ]]
    ! find adapters -mindepth 2 -maxdepth 3 -type d -name tests | grep .
    [[ -d tests/unit/adapters ]]
    unexpected="$(
      find tests/unit/adapters -mindepth 1 -maxdepth 1 -type d \
        ! -name ticket_managers \
        ! -name coding_agents \
        -print
    )"
    [[ -z "$unexpected" ]]
  ' _ "$LUMBERHACK_DIR"
  [ "$status" -eq 0 ]
}

@test "ticket manager adapters do not use metadata sidecars" {
  run bash -lc '
    set -euo pipefail
    cd "$1"
    ! find adapters/ticket_managers -mindepth 2 -maxdepth 2 -type f -name metadata.env | grep .
  ' _ "$LUMBERHACK_DIR"
  [ "$status" -eq 0 ]
}

@test "ticket-manager adapters use adapter.sh with AGENTS guidance" {
  run bash -lc '
    set -euo pipefail
    cd "$1"
    adapters_found=0
    for adapter_dir in adapters/ticket_managers/*; do
      [[ -d "$adapter_dir" ]] || continue
      adapters_found=1
      [[ -f "$adapter_dir/adapter.sh" ]]
      [[ -f "$adapter_dir/AGENTS.md" ]]
    done
    [[ "$adapters_found" -eq 1 ]]
    [[ ! -f adapters/ticket_managers/atoshell/config.env ]]
  ' _ "$LUMBERHACK_DIR"
  [ "$status" -eq 0 ]
}

@test "coding-agent adapters use adapter.sh without instruction or config sidecars" {
  run bash -lc '
    set -euo pipefail
    cd "$1"
    ! find adapters/coding_agents -mindepth 2 -maxdepth 2 -type f \
      \( -name run.sh -o -name AGENTS.md -o -name config.env \) | grep .
    adapters_found=0
    for adapter_dir in adapters/coding_agents/*; do
      [[ -d "$adapter_dir" ]] || continue
      adapters_found=1
      [[ -x "$adapter_dir/adapter.sh" ]]
    done
    [[ "$adapters_found" -eq 1 ]]
  ' _ "$LUMBERHACK_DIR"
  [ "$status" -eq 0 ]
}


@test "production adapter trees do not contain fake adapter names" {
  run bash -lc '
    set -euo pipefail
    cd "$1"
    [[ ! -e adapters/coding_agents/fixture ]]
    [[ ! -e adapters/ticket_managers/fixture ]]
    [[ ! -e adapters/coding_agents/custom ]]
    [[ ! -e tests/unit/adapters/coding_agents/fixture ]]
    [[ ! -e tests/unit/adapters/ticket_managers/fixture ]]
  ' _ "$LUMBERHACK_DIR"
  [ "$status" -eq 0 ]
}
