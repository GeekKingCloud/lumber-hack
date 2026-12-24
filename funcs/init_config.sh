#!/usr/bin/env bash
# init_config.sh — interactive init configuration helpers

if [[ -n "${_INIT_CONFIG_SH_LOADED:-}" ]]; then
  return 0
fi
_INIT_CONFIG_SH_LOADED=1

_init_available_coding_agent_default_index() {
  local options=("$@")
  local i runner

  for i in "${!options[@]}"; do
    runner="$(_coding_agent_adapter_runner_path "${options[$i]}")"
    if [[ -f "$runner" ]] && "$BASH" "$runner" --check >/dev/null 2>&1; then
      printf '%s' "$i"
      return 0
    fi
  done

  return 1
}

_init_configure_adapters() {
  local config_file="$1"
  local adapters=()
  local coding_agents=()
  local adapter_default=""
  local coding_agent_default=""
  local adapter=""
  local coding_agent=""

  mapfile -t adapters < <(_adapter_list_local)
  if [[ "${#adapters[@]}" -gt 0 ]]; then
    adapter_default=0
    adapter=$(ask_pick "  Ticket-manager adapter" "$adapter_default" "${adapters[@]}")
    _set_config_var "$config_file" "ADAPTER" "$adapter"
    _outf '  [OK]  Adapter: %s\n' "$adapter"
  else
    _outf '  [OK]  No ticket-manager adapter selected. Leave ADAPTER blank until you add one.\n'
  fi

  mapfile -t coding_agents < <(_coding_agent_adapter_list_local)
  if [[ "${#coding_agents[@]}" -gt 0 ]] && coding_agent_default=$(_init_available_coding_agent_default_index "${coding_agents[@]}"); then
    coding_agent=$(ask_pick "  Coding-agent adapter" "$coding_agent_default" "${coding_agents[@]}")
    _set_config_var "$config_file" "CODING_AGENT" "$coding_agent"
    _outf '  [OK]  Coding agent: %s\n' "$coding_agent"
  else
    _outf '  [OK]  No available coding-agent adapter selected. Leave CODING_AGENT blank until one is on PATH.\n'
  fi
}
