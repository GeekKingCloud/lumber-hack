#!/usr/bin/env bash
# config.sh — config loading and mutation helpers for lumber-hack

if [[ -n "${_CONFIG_SH_LOADED:-}" ]]; then
  return 0
fi
_CONFIG_SH_LOADED=1

_config_vars_file() {
  printf '%s/config_vars.sh' "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
}

# shellcheck source=funcs/config_vars.sh
source "$(_config_vars_file)"

_load_config() {
  local project_root="$1"
  LH_DIR="$project_root/.lumber-hack"
  CONFIG_FILE="$LH_DIR/config.env"
  RUNS_DIR="$LH_DIR/runs"

  # Load canonical defaults first, then parse project config as inert key/value data.
  # shellcheck source=funcs/config_vars.sh
  source "$(_config_vars_file)"
  [[ -f "$CONFIG_FILE" ]] && _load_config_file "$CONFIG_FILE"

  return 0
}

_config_defaults() {
  cat "$(_config_vars_file)"
}

_config_trim_into() {
  local __var_name="$1"
  local value="$2"
  while [[ "$value" == [[:space:]]* ]]; do
    value="${value#?}"
  done
  while [[ "$value" == *[[:space:]] ]]; do
    value="${value%?}"
  done
  printf -v "$__var_name" '%s' "$value"
}

_config_parse_quoted_value() {
  local __var_name="$1" rhs="$2" quote="$3" parsed="" rest="" ch
  local escaped=0 i

  for (( i = 1; i < ${#rhs}; i++ )); do
    ch="${rhs:i:1}"
    if [[ "$quote" == "'" ]]; then
      if [[ "$ch" == "'" ]]; then
        _config_trim_into rest "${rhs:i+1}"
        [[ -z "$rest" || "${rest:0:1}" == "#" ]] || return 1
        printf -v "$__var_name" '%s' "$parsed"
        return 0
      fi
      parsed+="$ch"
      continue
    fi

    if [[ "$escaped" -eq 1 ]]; then
      case "$ch" in
        '"'|"\\"|"\$"|'`') parsed+="$ch" ;;
        *) parsed+="\\$ch" ;;
      esac
      escaped=0
      continue
    fi

    case "$ch" in
      "\\")
        escaped=1
        ;;
      '"')
        _config_trim_into rest "${rhs:i+1}"
        [[ -z "$rest" || "${rest:0:1}" == "#" ]] || return 1
        printf -v "$__var_name" '%s' "$parsed"
        return 0
        ;;
      *)
        parsed+="$ch"
        ;;
    esac
  done

  return 1
}

_config_parse_value_into() {
  local __var_name="$1" rhs
  _config_trim_into rhs "$2"

  case "${rhs:0:1}" in
    '"')
      _config_parse_quoted_value "$__var_name" "$rhs" '"'
      return
      ;;
    "'")
      _config_parse_quoted_value "$__var_name" "$rhs" "'"
      return
      ;;
  esac

  rhs="${rhs%%#*}"
  _config_trim_into rhs "$rhs"
  [[ "$rhs" =~ [[:space:]\;\&\|\<\>\`\$\(\)\{\}] ]] && return 1
  printf -v "$__var_name" '%s' "$rhs"
}

_config_known_keys_from_defaults() {
  local line key known_keys=""

  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^([A-Z0-9_]+)= ]] || continue
    key="${BASH_REMATCH[1]}"
    known_keys+=" $key "
  done < <(_config_defaults)

  printf '%s\n' "$known_keys"
}

_load_config_file() {
  local file="$1" line trimmed key rhs value known_keys="" default_line default_key
  [[ -f "$file" ]] || return 0

  while IFS= read -r default_line || [[ -n "$default_line" ]]; do
    [[ "$default_line" =~ ^([A-Z0-9_]+)= ]] || continue
    default_key="${BASH_REMATCH[1]}"
    known_keys+=" $default_key "
  done < <(_config_defaults)

  while IFS= read -r line || [[ -n "$line" ]]; do
    _config_trim_into trimmed "$line"
    [[ -z "$trimmed" || "${trimmed:0:1}" == "#" ]] && continue
    [[ "$trimmed" =~ ^([A-Z0-9_]+)[[:space:]]*=[[:space:]]*(.*)$ ]] || continue
    key="${BASH_REMATCH[1]}"
    rhs="${BASH_REMATCH[2]}"
    [[ "$known_keys" == *" $key "* ]] || continue
    _config_parse_value_into value "$rhs" || continue
    printf -v "$key" '%s' "$value"
    export "$key"
  done < "$file"
}

_config_adapter_names() {
  local root="$1"
  local runner_file="" adapter_dir="" names=()

  [[ -d "$root" ]] || return 0
  while IFS= read -r runner_file; do
    [[ -n "$runner_file" ]] || continue
    adapter_dir="$(dirname "$runner_file")"
    names+=("$(basename "$adapter_dir")")
  done < <(find "$root" -mindepth 2 -maxdepth 2 -type f -name adapter.sh 2>/dev/null | sort)

  if [[ "${#names[@]}" -gt 0 ]]; then
    printf '%s' "${names[0]}"
    local i
    for (( i = 1; i < ${#names[@]}; i++ )); do
      printf ', %s' "${names[$i]}"
    done
  fi
}

_config_template() {
  # shellcheck source=funcs/config_vars.sh
  source "$(_config_vars_file)"
  local ticket_manager_adapters=""
  local coding_agent_adapters=""

  ticket_manager_adapters="$(_config_adapter_names "$LUMBERHACK_DIR/adapters/ticket_managers")"
  coding_agent_adapters="$(_config_adapter_names "$LUMBERHACK_DIR/adapters/coding_agents")"

  cat <<EOF
# .lumber-hack/config.env - lumber-hack project configuration
#
# This file is local project config. Keep it out of git when it contains
# machine-specific adapter selections. Shared run artifacts live under
# .lumber-hack/runs/ and can be reviewed separately.

# ── Adapters ──────────────────────────────────────────────────────────────────
# Ticket-manager adapter used by \`lumberhack apply\`.
# Available: ${ticket_manager_adapters:-none found}
ADAPTER=${ADAPTER}

# Coding-agent adapter used by scan, assess, delegate, slice, ticket, realign,
# check --fix, and any other stage that needs project interpretation.
# Available: ${coding_agent_adapters:-none found}
CODING_AGENT=${CODING_AGENT}

# ── Output ───────────────────────────────────────────────────────────────────
# false keeps normal runs focused on stage changes, prompts, warnings, errors,
# and final summaries. Set true when debugging detailed pipeline behavior.
VERBOSE_OUTPUT=${VERBOSE_OUTPUT}

# Maximum assessment interview rounds before lumber-hack stops for a human
# decision instead of continuing automatically.
LUMBERHACK_ASSESS_MAX_ROUNDS=${LUMBERHACK_ASSESS_MAX_ROUNDS}

# ── Ticket size guidance ──────────────────────────────────────────────────────
# These are execution-time budgets used when lumber-hack asks agents to size work.
TIMEOUT_XS=${TIMEOUT_XS}
TIMEOUT_S=${TIMEOUT_S}
TIMEOUT_M=${TIMEOUT_M}
TIMEOUT_L=${TIMEOUT_L}
TIMEOUT_XL=${TIMEOUT_XL}

# ── Pipeline command budgets ──────────────────────────────────────────────────
# Stage-level soft timeouts for full pipeline execution.
PIPELINE_TIMEOUT_SCAN=${PIPELINE_TIMEOUT_SCAN}
PIPELINE_TIMEOUT_ASSESS=${PIPELINE_TIMEOUT_ASSESS}
PIPELINE_TIMEOUT_DELEGATE=${PIPELINE_TIMEOUT_DELEGATE}
PIPELINE_TIMEOUT_SLICE=${PIPELINE_TIMEOUT_SLICE}
PIPELINE_TIMEOUT_TICKET=${PIPELINE_TIMEOUT_TICKET}
PIPELINE_TIMEOUT_REALIGN=${PIPELINE_TIMEOUT_REALIGN}
PIPELINE_TIMEOUT_APPLY=${PIPELINE_TIMEOUT_APPLY}
PIPELINE_TIMEOUT_GENERAL=${PIPELINE_TIMEOUT_GENERAL}

# Shared wrap-up window after a coding-agent stage hits its soft timeout.
PIPELINE_WRAPUP_TIMEOUT_SECONDS=${PIPELINE_WRAPUP_TIMEOUT_SECONDS}
EOF
}

_ensure_config() {
  local file="$1"

  if [[ ! -s "$file" ]]; then
    local tmpl="$LUMBERHACK_DIR/.lumber-hack.example/config.env"
    local used_template=false

    if [[ -f "$tmpl" ]]; then
      cp "$tmpl" "$file"
      used_template=true
    fi

    if ! $used_template; then
      _config_template > "$file"
      return 0
    fi
  fi

  _sync_config_vars "$file"
}

_config_file_has_key() {
  local file="$1" key="$2" line=""
  [[ -f "$file" ]] || return 1

  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^[#[:space:]]*${key}[[:space:]]*= ]] && return 0
  done < "$file"

  return 1
}

_config_remove_stale_provider_keys() {
  local file="$1"
  local tmp

  [[ -f "$file" ]] || return 0
  tmp=$(mktemp)
  awk '
    /^# ── LLM settings/ { skip = 1; next }
    skip && /^# Maximum assessment interview rounds/ { skip = 0 }
    skip { next }
    /^[#[:space:]]*(LLM_URL|LLM_MODEL|LLM_API_KEY|LUMBERHACK_LLM_TIMEOUT|LUMBERHACK_LLM_DELAY)[[:space:]]*=/ { next }
    { print }
  ' "$file" > "$tmp" && mv "$tmp" "$file"
}

_sync_config_vars() {
  local file="$1"
  local tmp line trimmed key rhs value known_keys

  _config_remove_stale_provider_keys "$file"

  tmp="${file}.tmp.$$"
  known_keys="$(_config_known_keys_from_defaults)"
  _config_template > "$tmp"

  while IFS= read -r line || [[ -n "$line" ]]; do
    _config_trim_into trimmed "$line"
    [[ -z "$trimmed" || "${trimmed:0:1}" == "#" ]] && continue
    [[ "$trimmed" =~ ^([A-Z0-9_]+)[[:space:]]*=[[:space:]]*(.*)$ ]] || continue
    key="${BASH_REMATCH[1]}"
    rhs="${BASH_REMATCH[2]}"

    [[ "$known_keys" == *" $key "* ]] || continue
    _config_parse_value_into value "$rhs" || continue
    _set_config_var "$tmp" "$key" "$value"
  done < "$file"

  mv "$tmp" "$file"
}

_escape_env_value() {
  printf '%s' "$1" | sed 's/[\\"]/\\&/g'
}

_format_env_assignment() {
  local key="$1"
  local value="$2"

  if [[ -z "$value" ]]; then
    printf '%s=' "$key"
    return
  fi

  if [[ "$value" =~ ^[0-9]+$ ]]; then
    printf '%s=%s' "$key" "$value"
    return
  fi

  printf '%s="%s"' "$key" "$(_escape_env_value "$value")"
}

_set_config_var() {
  local file="$1"
  local key="$2"
  local value="$3"
  local replacement
  local tmp

  replacement="$(_format_env_assignment "$key" "$value")"
  tmp=$(mktemp)
  awk -v key="$key" -v replacement="$replacement" '
    BEGIN {
      found = 0
    }
    $0 ~ "^[[:space:]]*" key "[[:space:]]*=" {
      print replacement
      found = 1
      next
    }
    { print }
    END {
      if (!found) {
        print replacement
      }
    }
  ' "$file" > "$tmp" && mv "$tmp" "$file"
}
