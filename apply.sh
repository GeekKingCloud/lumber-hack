#!/usr/bin/env bash
# apply.sh — Step 7: Apply generated tickets through the selected adapter
#
# Usage:
#   lumberhack apply [options]
#
# Aliases: haul, load
#
# Options:
#   --run <id|latest>   Use a specific run instead of the latest run
#
# Options (Output):
#   --json              Output in JSON format
#   --quiet|-q          Suppress human-readable output
#   --help|-h           Show apply usage help and exit

# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/helpers.sh"

# ── Parsed state ──────────────────────────────────────────────────────────────
run_selector=""
json=0
quiet=0

# ── Parse flags ───────────────────────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      _show_help "${BASH_SOURCE[0]}"
      exit 0 ;;
    --adapter)
      _error "unknown option for apply: $1" ;;
    --run)
      [[ $# -lt 2 ]] && _error "--run requires a value (latest or 3-digit run ID)"
      run_selector="$2"
      shift 2 ;;
    --quiet|-q)
      quiet=1
      shift ;;
    --json)
      json=1
      shift ;;
    -j)
      _error "unknown option for apply: $1" ;;
    -*)
      _error "unknown option for apply: $1" ;;
    *)
      _error "unexpected argument for apply: $1" ;;
  esac
done

# ── Setup project state ───────────────────────────────────────────────────────
_setup
_configure_output_mode "$quiet" "$json"
_acquire_project_command_lock "apply"

# ── Validate run inputs ───────────────────────────────────────────────────────
_use_run "${run_selector:-latest}"
_pipeline_require_apply_inputs

# ── Resolve adapter execution ─────────────────────────────────────────────────
adapter_name="${ADAPTER:-}"
_adapter_require_operational "$adapter_name" "$PWD" >/dev/null
adapter_runner="$(_ticket_manager_adapter_runner_path "$adapter_name")"
apply_timeout="$(_pipeline_stage_timeout_seconds apply)"
apply_wrapup="$(_pipeline_wrapup_timeout_seconds)"

# Adapter runners receive a request file and should write a result file. Stdout
# and stderr are still captured because failing adapters often report useful
# diagnostics there before structured output exists.
adapter_request_file="${RUN_DIR}/adapter-request.json"
adapter_result_file="${RUN_DIR}/adapter-output.json"
adapter_stdout_file="$(mktemp)"
adapter_stderr_file="$(mktemp)"
apply_status=0
apply_result=""
apply_error=""
had_errexit=0
ticket_count=$(_tickets_count "$(cat "${RUN_DIR}/tickets.json")")

# ── Build adapter request ─────────────────────────────────────────────────────
jq -n \
  --arg operation "import_tickets" \
  --arg project_root "$PWD" \
  --arg run_id "$RUN_ID" \
  --arg run_dir "$RUN_DIR" \
  --arg output_path "$adapter_result_file" \
  --slurpfile tickets "${RUN_DIR}/tickets.json" \
  '{operation:$operation,project_root:$project_root,run_id:$run_id,run_dir:$run_dir,output_path:$output_path,tickets:$tickets[0]}' \
  > "$adapter_request_file"

# ── Execute adapter ───────────────────────────────────────────────────────────
print_section "Applying tickets"
if _spinner_enabled; then
  _spinner_start "Applying tickets through ${adapter_name}..."
  if [[ "$-" == *e* ]]; then had_errexit=1; set +e; fi
  LUMBERHACK_WATCHDOG_STAGE="apply" _watchdog_run_to_files "$apply_timeout" "$apply_wrapup" "" "$adapter_stdout_file" "$adapter_stderr_file" \
    env LUMBERHACK_DIR="$LUMBERHACK_DIR" bash "$adapter_runner" "$adapter_request_file"
  apply_status=$?
  if [[ "$had_errexit" -eq 1 ]]; then set -e; fi
  _spinner_stop
else
  [[ "$quiet" == "1" ]] || _outf '  Adapter: %s\n' "$adapter_name"
  if [[ "$-" == *e* ]]; then had_errexit=1; set +e; fi
  LUMBERHACK_WATCHDOG_STAGE="apply" _watchdog_run_to_files "$apply_timeout" "$apply_wrapup" "" "$adapter_stdout_file" "$adapter_stderr_file" \
    env LUMBERHACK_DIR="$LUMBERHACK_DIR" bash "$adapter_runner" "$adapter_request_file"
  apply_status=$?
  if [[ "$had_errexit" -eq 1 ]]; then set -e; fi
fi

# ── Validate adapter result ───────────────────────────────────────────────────
if [[ "$apply_status" -eq 124 ]]; then
  rm -f "$adapter_stdout_file" "$adapter_stderr_file"
  _error "Adapter '${adapter_name}' timed out after ${apply_timeout}s"
fi

if [[ -s "$adapter_result_file" ]]; then
  apply_result="$(cat "$adapter_result_file")"
else
  apply_result="$(cat "$adapter_stdout_file")"
  printf '%s' "$apply_result" > "$adapter_result_file"
fi

if ! printf '%s' "$apply_result" | jq -e 'type == "object" and (.ok | type == "boolean") and (.status | type == "string")' >/dev/null 2>&1; then
  apply_error="$(tail -n 1 "$adapter_stderr_file" 2>/dev/null || true)"
  rm -f "$adapter_stdout_file" "$adapter_stderr_file"
  [[ -n "${apply_error//[[:space:]]/}" ]] || apply_error="adapter returned invalid JSON"
  _error "Adapter '${adapter_name}' failed: ${apply_error}"
fi

if [[ "$apply_status" -ne 0 || "$(printf '%s' "$apply_result" | jq -r '.ok')" != "true" ]]; then
  apply_error="$(printf '%s' "$apply_result" | jq -r '.error // empty')"
  [[ -n "${apply_error//[[:space:]]/}" ]] || apply_error="$(tail -n 1 "$adapter_stderr_file" 2>/dev/null || true)"
  rm -f "$adapter_stdout_file" "$adapter_stderr_file"
  [[ -n "${apply_error//[[:space:]]/}" ]] || apply_error="adapter exited with status ${apply_status}"
  _error "Adapter '${adapter_name}' failed: ${apply_error}"
fi

rm -f "$adapter_stdout_file" "$adapter_stderr_file"

# ── Persist apply metadata ────────────────────────────────────────────────────
if [[ -f "${RUN_DIR}/meta.json" ]]; then
  tmp=$(mktemp)
  jq     --arg adapter "$adapter_name"     --arg timestamp "$(date -u +%Y-%m-%dT%H:%M:%SZ)"     --slurpfile adapter_result "$adapter_result_file"     --argjson ticket_count "$ticket_count"     '.adapter = $adapter
     | .status = "adapter_apply_complete"
     | .apply = {
         status: "completed",
         adapter: $adapter,
         ticket_count: $ticket_count,
         adapter_result: $adapter_result[0],
         timestamp: $timestamp
       }' "${RUN_DIR}/meta.json" > "$tmp" && mv "$tmp" "${RUN_DIR}/meta.json"
fi

# ── Output ────────────────────────────────────────────────────────────────────
if [[ "$json" == "1" ]]; then
  jq -n \
    --arg run_id "$RUN_ID" \
    --arg adapter "$adapter_name" \
    --arg status "adapter_apply_complete" \
    --slurpfile adapter_result "$adapter_result_file" \
    --argjson startup_checkpoints "$(_startup_checkpoint_dump_json)" \
    '{run_id:$run_id,adapter:$adapter,status:$status,adapter_result:$adapter_result[0],startup_checkpoints:$startup_checkpoints}'
else
  print_section "Adapter apply complete"
  _outf '  Run ID: %s\n' "$RUN_ID"
  _outf '  Adapter: %s\n' "$adapter_name"
  _outf '  Imported: %s\n' "$(printf '%s' "$apply_result" | jq -r '.imported_count // 0')"
  _outf '  Apply history recorded in meta.json\n\n'
fi
