#!/usr/bin/env bash
# config.sh — config loading and mutation helpers for lumber-hack

if [[ -n "${_CONFIG_SH_LOADED:-}" ]]; then
  return 0
fi

_config_vars_file() {
  printf '%s/config_vars.sh' "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
}

_config_path_is_link() {
  [[ -L "$1" ]] || readlink "$1" >/dev/null 2>&1
}

_config_require_regular_file() {
  [[ -f "$1" ]] && ! _config_path_is_link "$1"
}

# shellcheck source=funcs/config_vars.sh
config_vars_file="$(_config_vars_file)"
if ! _config_require_regular_file "$config_vars_file"; then
  printf 'Error: config defaults must be a regular non-link file: %s\n' "$config_vars_file" >&2
  return 1
fi
source "$config_vars_file"
unset config_vars_file
_CONFIG_SH_LOADED=1

_load_config() {
  local project_root="$1" config_vars_file=""
  LH_DIR="$project_root/.lumber-hack"
  CONFIG_FILE="$LH_DIR/config.env"
  RUNS_DIR="$LH_DIR/runs"

  # Load canonical defaults first, then parse project config as inert key/value data.
  # shellcheck source=funcs/config_vars.sh
  config_vars_file="$(_config_vars_file)"
  _config_require_regular_file "$config_vars_file" || {
    printf 'Error: config defaults must be a regular non-link file: %s\n' "$config_vars_file" >&2
    return 1
  }
  source "$config_vars_file"
  if [[ -e "$CONFIG_FILE" || -L "$CONFIG_FILE" ]]; then
    _config_require_regular_file "$CONFIG_FILE" || {
      printf 'Error: project config must be a regular non-link file: %s\n' "$CONFIG_FILE" >&2
      return 1
    }
    _load_config_file "$CONFIG_FILE"
  fi

  return 0
}

_config_defaults() {
  local file
  file="$(_config_vars_file)"
  _config_require_regular_file "$file" || return 1
  cat "$file"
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
  if [[ ! -e "$file" && ! -L "$file" ]]; then
    return 0
  fi
  _config_require_regular_file "$file" || {
    printf 'Error: config must be a regular non-link file: %s\n' "$file" >&2
    return 1
  }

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
  local adapters_root="$LUMBERHACK_DIR/adapters" lumber_real="" root_real=""
  local runner_file="" adapter_dir="" adapter_real="" adapter_name="" names=()

  [[ -d "$root" ]] || return 0
  [[ "$root" == "$adapters_root/ticket_managers" || "$root" == "$adapters_root/coding_agents" ]] || return 1
  [[ -d "$adapters_root" ]] || return 1
  ! _config_path_is_link "$adapters_root" || return 1
  ! _config_path_is_link "$root" || return 1
  lumber_real="$(cd -P -- "$LUMBERHACK_DIR" 2>/dev/null && pwd -P)" || return 1
  root_real="$(cd -P -- "$root" 2>/dev/null && pwd -P)" || return 1
  case "$root" in
    "$adapters_root/ticket_managers") [[ "$root_real" == "$lumber_real/adapters/ticket_managers" ]] || return 1 ;;
    "$adapters_root/coding_agents") [[ "$root_real" == "$lumber_real/adapters/coding_agents" ]] || return 1 ;;
  esac
  while IFS= read -r adapter_dir; do
    [[ -n "$adapter_dir" ]] || continue
    adapter_name="$(basename "$adapter_dir")"
    [[ "$adapter_name" =~ ^[a-z0-9]+([_-][a-z0-9]+)*$ ]] || continue
    ! _config_path_is_link "$adapter_dir" || continue
    adapter_real="$(cd -P -- "$adapter_dir" 2>/dev/null && pwd -P)" || continue
    [[ "$adapter_real" == "$root_real/$adapter_name" ]] || continue
    runner_file="$adapter_real/adapter.sh"
    _config_require_regular_file "$runner_file" || continue
    names+=("$adapter_name")
  done < <(find "$root" -mindepth 1 -maxdepth 1 -type d -print 2>/dev/null | sort)

  if [[ "${#names[@]}" -gt 0 ]]; then
    printf '%s' "${names[0]}"
    local i
    for (( i = 1; i < ${#names[@]}; i++ )); do
      printf ', %s' "${names[$i]}"
    done
  fi
}

_config_template() {
  local config_vars_file=""
  # shellcheck source=funcs/config_vars.sh
  config_vars_file="$(_config_vars_file)"
  _config_require_regular_file "$config_vars_file" || return 1
  source "$config_vars_file"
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
# Ticket-manager adapter used at the apply boundary of \`lumberhack run\`,
# \`lumberhack resume\`, and \`lumberhack retry\`.
# Available: ${ticket_manager_adapters:-none found}
ADAPTER=${ADAPTER}

# Coding-agent adapter used by lifecycle planning and \`lumberhack check --fix\`.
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

  if [[ -e "$file" || -L "$file" ]]; then
    _config_require_regular_file "$file" || {
      printf 'Error: config must be a regular non-link file: %s\n' "$file" >&2
      return 1
    }
  fi
  if [[ ! -s "$file" ]]; then
    _config_template > "$file"
    return 0
  fi

  _sync_config_vars "$file"
}

_config_file_has_key() {
  local file="$1" key="$2" line=""
  _config_require_regular_file "$file" || return 1

  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^[#[:space:]]*${key}[[:space:]]*= ]] && return 0
  done < "$file"

  return 1
}

_sync_config_vars() {
  local file="$1"
  local tmp line trimmed key rhs value known_keys

  _config_require_regular_file "$file" || {
    printf 'Error: config must be a regular non-link file: %s\n' "$file" >&2
    return 1
  }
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

  _config_require_regular_file "$file" || {
    printf 'Error: config must be a regular non-link file: %s\n' "$file" >&2
    return 1
  }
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
