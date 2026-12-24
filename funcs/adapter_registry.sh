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

_adapter_identifier_is_slug() {
  [[ "${1:-}" =~ ^[a-z0-9]+([_-][a-z0-9]+)*$ ]]
}

_adapter_path_is_link() {
  [[ -L "$1" ]] || readlink "$1" >/dev/null 2>&1
}

_adapter_resolve_dir() {
  local root="$1" adapter="$2"
  local adapters_root="$LUMBERHACK_DIR/adapters" candidate="$root/$adapter"
  local lumber_real root_real candidate_real

  _adapter_identifier_is_slug "$adapter" || return 1
  [[ "$root" == "$adapters_root/ticket_managers" || "$root" == "$adapters_root/coding_agents" ]] || return 1
  [[ -d "$adapters_root" && -d "$root" && -d "$candidate" ]] || return 1
  ! _adapter_path_is_link "$adapters_root" || return 1
  ! _adapter_path_is_link "$root" || return 1
  ! _adapter_path_is_link "$candidate" || return 1
  lumber_real="$(cd -P -- "$LUMBERHACK_DIR" 2>/dev/null && pwd -P)" || return 1
  root_real="$(cd -P -- "$root" 2>/dev/null && pwd -P)" || return 1
  candidate_real="$(cd -P -- "$candidate" 2>/dev/null && pwd -P)" || return 1
  case "$root" in
    "$adapters_root/ticket_managers") [[ "$root_real" == "$lumber_real/adapters/ticket_managers" ]] || return 1 ;;
    "$adapters_root/coding_agents") [[ "$root_real" == "$lumber_real/adapters/coding_agents" ]] || return 1 ;;
  esac
  [[ "$candidate_real" == "$root_real/$adapter" ]] || return 1
  printf '%s\n' "$candidate_real"
}

_adapter_regular_file_in_dir() {
  local file="$1" adapter_dir="$2" parent_real

  [[ -f "$file" ]] || return 1
  ! _adapter_path_is_link "$file" || return 1
  parent_real="$(cd -P -- "$(dirname "$file")" 2>/dev/null && pwd -P)" || return 1
  [[ "$parent_real" == "$adapter_dir" ]]
}

_ticket_manager_adapter_dir() {
  local adapter="$1"
  _adapter_resolve_dir "$(_ticket_manager_adapter_root)" "$adapter"
}

_ticket_manager_adapter_guide_path() {
  local adapter="$1" adapter_dir guide_file
  adapter_dir="$(_ticket_manager_adapter_dir "$adapter")" || return 1
  guide_file="$adapter_dir/AGENTS.md"
  _adapter_regular_file_in_dir "$guide_file" "$adapter_dir" || return 1
  printf '%s\n' "$guide_file"
}

_ticket_manager_adapter_runner_path() {
  local adapter="$1" adapter_dir runner_file
  adapter_dir="$(_ticket_manager_adapter_dir "$adapter")" || return 1
  runner_file="$adapter_dir/adapter.sh"
  _adapter_regular_file_in_dir "$runner_file" "$adapter_dir" || return 1
  printf '%s\n' "$runner_file"
}

_ticket_manager_adapter_config_path() {
  local adapter="$1" adapter_dir config_file
  adapter_dir="$(_ticket_manager_adapter_dir "$adapter")" || return 1
  config_file="$adapter_dir/config.env"
  _adapter_regular_file_in_dir "$config_file" "$adapter_dir" || return 1
  printf '%s\n' "$config_file"
}

_coding_agent_adapter_dir() {
  local adapter="$1"
  _adapter_resolve_dir "$(_coding_agent_adapter_root)" "$adapter"
}

_coding_agent_adapter_runner_path() {
  local adapter="$1" adapter_dir runner_file
  adapter_dir="$(_coding_agent_adapter_dir "$adapter")" || return 1
  runner_file="$adapter_dir/adapter.sh"
  _adapter_regular_file_in_dir "$runner_file" "$adapter_dir" || return 1
  printf '%s\n' "$runner_file"
}

# Ticket-manager adapters require both a machine entrypoint and human/agent
# guidance. This keeps apply deterministic while preserving adapter-specific
# mapping rules near the implementation.
_adapter_discover_local() {
  local adapter="$1"
  local adapter_dir="" guide_file="" runner_file="" config_file=""

  adapter_dir="$(_adapter_resolve_dir "$(_ticket_manager_adapter_root)" "$adapter")" || return 1
  guide_file="$adapter_dir/AGENTS.md"
  runner_file="$adapter_dir/adapter.sh"
  config_file="$adapter_dir/config.env"
  _adapter_regular_file_in_dir "$guide_file" "$adapter_dir" || return 1
  _adapter_regular_file_in_dir "$runner_file" "$adapter_dir" || return 1
  if [[ -e "$config_file" || -L "$config_file" ]]; then
    _adapter_regular_file_in_dir "$config_file" "$adapter_dir" || return 1
  fi
  printf '%s\n' "$guide_file"
}

_adapter_list_local() {
  local root adapter_dir adapter
  root="$(_ticket_manager_adapter_root)"
  [[ -d "$root" ]] || return 0
  find "$root" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null | sort | while IFS= read -r adapter_dir; do
    [[ -n "$adapter_dir" ]] || continue
    adapter="$(basename "$adapter_dir")"
    _adapter_identifier_is_slug "$adapter" || continue
    _adapter_discover_local "$adapter" >/dev/null 2>&1 || continue
    printf '%s\n' "$adapter"
  done
}

_coding_agent_adapter_list_local() {
  local root adapter_dir adapter runner_file
  root="$(_coding_agent_adapter_root)"
  [[ -d "$root" ]] || return 0
  find "$root" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null | sort | while IFS= read -r adapter_dir; do
    [[ -n "$adapter_dir" ]] || continue
    adapter="$(basename "$adapter_dir")"
    _adapter_identifier_is_slug "$adapter" || continue
    adapter_dir="$(_adapter_resolve_dir "$root" "$adapter")" || continue
    runner_file="$adapter_dir/adapter.sh"
    _adapter_regular_file_in_dir "$runner_file" "$adapter_dir" || continue
    printf '%s\n' "$adapter"
  done
}


_adapter_capabilities_json() {
  local adapter="$1"
  local project_root="${2:-$PWD}"
  local runner_file=""
  local output=""

  runner_file="$(_ticket_manager_adapter_require_runner "$adapter")"
  output=$("$BASH" "$runner_file" --capabilities "$project_root" 2>&1) || true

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
    status="$(_terminal_safe_text "$status")"
    error="$(_terminal_safe_text "$error")"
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
  local guide_file="" expected_dir=""

  [[ -n "$adapter" ]] || _error "No adapter configured. Set ADAPTER in .lumber-hack/config.env."
  _adapter_identifier_is_slug "$adapter" || _error "Adapter identifier '$adapter' is invalid. Use a lowercase simple slug."
  guide_file="$(_adapter_discover_local "$adapter" || true)"
  expected_dir="$(_ticket_manager_adapter_root)/$adapter"
  [[ -n "$guide_file" ]] || _error "Adapter '$adapter' is not available or has an unsafe path. Expected ${expected_dir}/adapter.sh and ${expected_dir}/AGENTS.md as regular non-link files"
  printf '%s\n' "$guide_file"
}

_ticket_manager_adapter_require_runner() {
  local adapter="$1" adapter_dir runner_file

  _adapter_require_local "$adapter" >/dev/null
  adapter_dir="$(_adapter_resolve_dir "$(_ticket_manager_adapter_root)" "$adapter")" ||
    _error "Adapter '$adapter' path changed during validation."
  runner_file="$adapter_dir/adapter.sh"
  _adapter_regular_file_in_dir "$runner_file" "$adapter_dir" ||
    _error "Adapter '$adapter' runner is not a regular non-link file: $runner_file"
  printf '%s\n' "$runner_file"
}

_coding_agent_adapter_require_local() {
  local adapter="$1"
  local adapter_dir="" runner_file="" expected_dir=""

  [[ -n "$adapter" ]] || _error "No coding agent adapter configured. Set CODING_AGENT in .lumber-hack/config.env."
  _adapter_identifier_is_slug "$adapter" || _error "Coding agent adapter identifier '$adapter' is invalid. Use a lowercase simple slug."
  expected_dir="$(_coding_agent_adapter_root)/$adapter"
  adapter_dir="$(_adapter_resolve_dir "$(_coding_agent_adapter_root)" "$adapter" || true)"
  [[ -n "$adapter_dir" ]] || _error "Coding agent adapter '$adapter' is not available or has an unsafe path. Expected ${expected_dir}/adapter.sh as a regular non-link file"
  runner_file="$adapter_dir/adapter.sh"
  _adapter_regular_file_in_dir "$runner_file" "$adapter_dir" || _error "Coding agent adapter '$adapter' is not available or has an unsafe path. Expected ${expected_dir}/adapter.sh as a regular non-link file"
  printf '%s\n' "$runner_file"
}
