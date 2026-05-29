#!/usr/bin/env bash
# dependency_registry.sh — lightweight runtime dependency seams

if [[ -n "${_DEPENDENCY_REGISTRY_SH_LOADED:-}" ]]; then
  return 0
fi
_DEPENDENCY_REGISTRY_SH_LOADED=1

declare -gA LH_DEP_FN_MAP=()

_lh_dependency_registry_reset() {
  LH_DEP_FN_MAP=()
}

_lh_dependency_registry_set() {
  local key="$1"
  local fn="$2"
  LH_DEP_FN_MAP["$key"]="$fn"
}

_lh_dependency_registry_init() {
  _lh_dependency_registry_reset

  _lh_dependency_registry_set "llm.call" _deps_default_llm_call
  _lh_dependency_registry_set "llm.stream" _deps_default_llm_stream
  _lh_dependency_registry_set "coding_agent.adapter" _deps_default_coding_agent_adapter
  _lh_dependency_registry_set "coding_agent.is_available" _deps_default_coding_agent_is_available
  _lh_dependency_registry_set "coding_agent.run" _deps_default_coding_agent_run
  _lh_dependency_registry_set "adapter.guide" _deps_default_adapter_guide
  _lh_dependency_registry_set "adapter.list" _deps_default_adapter_list
  _lh_dependency_registry_set "coding_agent.list" _deps_default_coding_agent_list
}

productionDeps() {
  _lh_dependency_registry_init
}

buildDeps() {
  productionDeps
}

depsCall() {
  local key="$1"
  shift || true
  local fn="${LH_DEP_FN_MAP[$key]:-}"

  [[ -n "$fn" ]] || return 1
  declare -f "$fn" >/dev/null 2>&1 || return 1
  "$fn" "$@"
}

_deps_default_llm_call() { _llm_call_network "$@"; }
_deps_default_llm_stream() { _llm_stream_network "$@"; }
_deps_default_coding_agent_adapter() { _coding_agent_adapter_local "$@"; }
_deps_default_coding_agent_is_available() { _coding_agent_is_available_local "$@"; }
_deps_default_coding_agent_run() { _coding_agent_run_local "$@"; }
_deps_default_adapter_guide() { _adapter_require_local "$@"; }
_deps_default_adapter_list() { _adapter_list_local "$@"; }
_deps_default_coding_agent_list() { _coding_agent_adapter_list_local "$@"; }
