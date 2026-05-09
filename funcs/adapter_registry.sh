#!/usr/bin/env bash
# adapter_registry.sh — adapter discovery helpers
#
# Adapter directories are the public extension boundary. Core code may resolve
# deterministic entrypoints and read adapter guidance, but adapter-specific
# command construction stays inside the adapter tree.

if [[ -n "${_ADAPTER_REGISTRY_SH_LOADED:-}" ]]; then
  return 0
fi
_ADAPTER_REGISTRY_SH_LOADED=1

_adapter_root() {
  printf '%s\n' "$LUMBERHACK_DIR/adapters"
}

_ticket_manager_adapter_root() {
  printf '%s\n' "$(_adapter_root)/ticket_managers"
}

_coding_agent_adapter_root() {
  printf '%s\n' "$(_adapter_root)/coding_agents"
}

_adapter_name_is_valid() {
  [[ "${1:-}" =~ ^[A-Za-z0-9._-]+$ ]]
}

_adapter_require_valid_name() {
  local adapter="$1" label="${2:-adapter}"
  _adapter_name_is_valid "$adapter" || _error "Invalid ${label} name: $adapter"
}

_ticket_manager_adapter_dir() {
  local adapter="$1"
  _adapter_require_valid_name "$adapter" "adapter"
  printf '%s\n' "$(_ticket_manager_adapter_root)/$adapter"
}

_ticket_manager_adapter_guide_path() {
  local adapter="$1"
  printf '%s\n' "$(_ticket_manager_adapter_dir "$adapter")/AGENTS.md"
}

_ticket_manager_adapter_runner_path() {
  local adapter="$1"
  printf '%s\n' "$(_ticket_manager_adapter_dir "$adapter")/adapter.sh"
}

_coding_agent_adapter_dir() {
  local adapter="$1"
  _adapter_require_valid_name "$adapter" "coding agent adapter"
  printf '%s\n' "$(_coding_agent_adapter_root)/$adapter"
}

_coding_agent_adapter_runner_path() {
  local adapter="$1"
  printf '%s\n' "$(_coding_agent_adapter_dir "$adapter")/adapter.sh"
}

# Ticket-manager adapters require both a machine entrypoint and human/agent
# guidance. This keeps apply deterministic while preserving adapter-specific
# mapping rules near the implementation.
_adapter_discover_local() {
  local adapter="$1"
  local guide_file="" runner_file=""

  [[ -n "$adapter" ]] || return 1
  guide_file="$(_ticket_manager_adapter_guide_path "$adapter")"
  runner_file="$(_ticket_manager_adapter_runner_path "$adapter")"
  [[ -f "$guide_file" ]] || return 1
  [[ -f "$runner_file" ]] || return 1
  printf '%s\n' "$guide_file"
}

_adapter_list_local() {
  local runner_file="" adapter_dir=""
  find "$(_ticket_manager_adapter_root)" -mindepth 2 -maxdepth 2 -type f -name adapter.sh 2>/dev/null     | sort     | while IFS= read -r runner_file; do
        [[ -n "$runner_file" ]] || continue
        adapter_dir="$(dirname "$runner_file")"
        [[ -f "$adapter_dir/AGENTS.md" ]] || continue
        basename "$adapter_dir"
      done
}

_coding_agent_adapter_list_local() {
  local runner_file=""
  find "$(_coding_agent_adapter_root)" -mindepth 2 -maxdepth 2 -type f -name adapter.sh 2>/dev/null     | sort     | while IFS= read -r runner_file; do
        [[ -n "$runner_file" ]] || continue
        basename "$(dirname "$runner_file")"
      done
}


_adapter_capabilities_json() {
  local adapter="$1"
  local project_root="${2:-$PWD}"
  local runner_file=""
  local output=""

  _adapter_require_local "$adapter" >/dev/null
  runner_file="$(_ticket_manager_adapter_runner_path "$adapter")"
  output=$(bash "$runner_file" --capabilities "$project_root" 2>&1) || true

  if printf '%s\n' "$output" | jq -e 'type == "object" and (.ok | type == "boolean") and (.status | type == "string") and (.operations | type == "array")' >/dev/null 2>&1; then
    printf '%s\n' "$output"
  else
    jq -n \
      --arg status "invalid_capabilities" \
      --arg error "adapter returned invalid capabilities JSON" \
      '{ok:false,status:$status,operations:[],error:$error}'
  fi
}

_adapter_require_operational() {
  local adapter="$1"
  local project_root="${2:-$PWD}"
  local capabilities=""
  local status=""
  local error=""

  capabilities="$(_adapter_capabilities_json "$adapter" "$project_root")"
  if [[ "$(printf '%s\n' "$capabilities" | jq -r '.ok')" != "true" ]]; then
    status="$(printf '%s\n' "$capabilities" | jq -r '.status // "unavailable"')"
    error="$(printf '%s\n' "$capabilities" | jq -r '.error // "adapter is not operational"')"
    _error "Adapter '$adapter' is not operational (${status}): ${error}"
  fi

  if [[ "$(printf '%s\n' "$capabilities" | jq -r '.operations | index("import_tickets") != null')" != "true" ]]; then
    _error "Adapter '$adapter' is not operational (missing import_tickets capability)."
  fi

  printf '%s\n' "$capabilities"
}
# Public command paths use these require helpers to fail before doing work when
# config selects a missing adapter. They intentionally do not fall back to names
# or process scans.
_adapter_require_local() {
  local adapter="$1"
  local guide_file=""

  [[ -n "$adapter" ]] || _error "No adapter configured. Set ADAPTER in .lumberhack/config.env."
  guide_file="$(_adapter_discover_local "$adapter" || true)"
  [[ -n "$guide_file" ]] || _error "Adapter '$adapter' is not available. Expected $(_ticket_manager_adapter_runner_path "$adapter") and $(_ticket_manager_adapter_guide_path "$adapter")"
  printf '%s\n' "$guide_file"
}

_coding_agent_adapter_require_local() {
  local adapter="$1"
  local runner_file=""

  [[ -n "$adapter" ]] || _error "No coding agent adapter configured. Set CODING_AGENT in .lumberhack/config.env."
  runner_file="$(_coding_agent_adapter_runner_path "$adapter")"
  [[ -f "$runner_file" ]] || _error "Coding agent adapter '$adapter' is not available. Expected ${runner_file}"
  printf '%s\n' "$runner_file"
}
