#!/usr/bin/env bash
# adapters/ticket_managers/atoshell/adapter.sh — deterministic atoshell import adapter

set -euo pipefail

_emit() {
  local payload="$1"
  local output_path="${2:-}"

  if [[ -n "$output_path" ]]; then
    mkdir -p "$(dirname "$output_path")"
    printf '%s\n' "$payload" > "$output_path"
  fi
  printf '%s\n' "$payload"
}


_capabilities() {
  local project_root="${1:-$PWD}"

  command -v atoshell >/dev/null 2>&1 || {
    jq -n '{ok:false,status:"missing_dependency",operations:[],error:"atoshell command not found in PATH"}'
    return 1
  }
  [[ -d "$project_root" ]] || {
    jq -n --arg error "project_root does not exist: $project_root" '{ok:false,status:"invalid_request",operations:[],error:$error}'
    return 1
  }
  [[ -d "$project_root/.atoshell" ]] || {
    jq -n '{ok:false,status:"not_initialized",operations:[],error:"project is not initialized for atoshell; run atoshell init from the project root"}'
    return 1
  }

  jq -n '{ok:true,status:"operational",operations:["import_tickets","add_ticket"],error:null}'
}
_fail() {
  local status="$1" error="$2" output_path="${3:-}"
  local payload=""
  local imported_count="${4:-0}"

  payload="$(jq -n \
    --arg status "$status" \
    --arg error "$error" \
    --argjson imported_count "$imported_count" \
    '{ok:false,status:$status,imported_count:$imported_count,created_count:0,items:[],error:$error}')"
  _emit "$payload" "$output_path"
  exit 1
}

_require_request() {
  local request_file="$1"

  [[ -f "$request_file" ]] || _fail "invalid_request" "request file not found: $request_file"
  jq -e '
    type == "object"
    and (.operation | type == "string")
    and (.project_root | type == "string")
    and (.run_id | type == "string")
    and (.run_dir | type == "string")
  ' "$request_file" >/dev/null || _fail "invalid_request" "request must include operation, project_root, run_id, and run_dir"
}

_atoshell_import_file() {
  local project_root="$1" import_file="$2"

  ( cd "$project_root" && atoshell add --import "$import_file" --json )
}

# `atoshell add --import FILE --json` prints the array of created tickets.
_confirmed_count() {
  jq -se --argjson expected "$1" '
    length == 1 and (.[0] | type == "array" and length == $expected)
  ' >/dev/null 2>&1
}

_board_is_empty() {
  # A batch can fail after creating tickets. Replay only on a known empty board;
  # existing auto-assigned IDs could also redirect the new dependencies.
  (cd "$project_root" && atoshell list --json) | jq -se 'length == 1 and .[0] == []' >/dev/null
}

_atoshell_import_sequential() {
  local index item_file="$work_dir/item.json" result
  for ((index = 0; index < expected; index++)); do
    jq -e ".[${index}] | [.]" "$tickets_file" > "$item_file" || return 1
    result=$(_atoshell_import_file "$project_root" "$item_file") || return 1
    _confirmed_count 1 <<< "$result" || return 1
    imported_count=$((imported_count + 1))
  done
}

if [[ "${1:-}" == "--capabilities" ]]; then
  _capabilities "${2:-$PWD}"
  exit $?
fi

request_file="${1:-}"
[[ -n "$request_file" ]] || _fail "invalid_request" "usage: adapter.sh <request.json>"
_require_request "$request_file"

operation="$(jq -r '.operation' "$request_file")"
project_root="$(jq -r '.project_root' "$request_file")"
run_id="$(jq -r '.run_id' "$request_file")"
output_path="$(jq -r '.output_path // ""' "$request_file")"

command -v atoshell >/dev/null 2>&1 || _fail "missing_dependency" "atoshell command not found in PATH" "$output_path"
[[ -d "$project_root" ]] || _fail "invalid_request" "project_root does not exist: $project_root" "$output_path"
[[ -d "$project_root/.atoshell" ]] || _fail "not_initialized" "project is not initialized for atoshell; run atoshell init from the project root" "$output_path"
# Apply fingerprints the run before invoking us; only its result may change.
work_dir=$(mktemp -d)
trap 'rm -rf -- "$work_dir"' EXIT

case "$operation" in
  import_tickets)
    jq -e '.tickets | type == "array"' "$request_file" >/dev/null || _fail "invalid_request" "import_tickets requires tickets array" "$output_path"
    tickets_file="${work_dir}/import.json"
    jq '.tickets' "$request_file" > "$tickets_file"
    expected=$(jq 'length' "$tickets_file")
    imported_count=0
    if import_output=$(_atoshell_import_file "$project_root" "$tickets_file" 2> "$work_dir/error"); then
      _confirmed_count "$expected" <<< "$import_output" ||
        _fail failed "Unconfirmed atoshell batch result; reconcile before retrying" "$output_path"
      imported_count=$(jq 'length' <<< "$import_output")
    elif grep -Eq 'DEP_NOT_FOUND|Argument list too long' "$work_dir/error" ||
         grep -q 'DEP_NOT_FOUND' <<< "$import_output"; then
      _board_is_empty || _fail failed "Cannot prove an empty board; reconcile before retrying" "$output_path"
      _atoshell_import_sequential ||
        _fail failed "Sequential import stopped; reconcile before retrying" "$output_path" "$imported_count"
    else
      _fail failed "atoshell import failed: $(cat "$work_dir/error") $import_output" "$output_path"
    fi
    payload="$(jq -n \
      --arg run_id "$run_id" \
      --arg import_file "$request_file" \
      --argjson imported_count "$imported_count" \
      '{ok:true,status:"imported",imported_count:$imported_count,created_count:0,items:[{run_id:$run_id,source:$import_file}],error:null}')"
    _emit "$payload" "$output_path"
    ;;
  add_ticket)
    jq -e '.ticket | type == "object"' "$request_file" >/dev/null || _fail "invalid_request" "add_ticket requires ticket object" "$output_path"
    tickets_file="${work_dir}/add.json"
    jq '[.ticket]' "$request_file" > "$tickets_file"
    if ! import_output="$(_atoshell_import_file "$project_root" "$tickets_file" 2>&1)"; then
      _fail "failed" "atoshell add_ticket failed: $import_output" "$output_path"
    fi
    _confirmed_count 1 <<< "$import_output" || _fail failed "Unconfirmed atoshell add result" "$output_path"
    payload="$(jq -n \
      --arg run_id "$run_id" \
      --arg import_file "$request_file" \
      '{ok:true,status:"created",imported_count:0,created_count:1,items:[{run_id:$run_id,source:$import_file}],error:null}')"
    _emit "$payload" "$output_path"
    ;;
  *)
    _fail "invalid_request" "unsupported operation: $operation" "$output_path"
    ;;
esac
