#!/usr/bin/env bash
# apply.sh — Internal stage 7 contract: import approved tickets through the selected adapter
#
# Invoked only by pipeline/lifecycle orchestration. Not a public CLI command.
# Internal invocation: bash apply.sh [options]
#
# Options:
#   --run <id|latest>   Use a specific run instead of the latest run
#
# Options (Output):
#   --json|-j           Output in JSON format
#   --quiet|-q          Suppress human-readable output
#   --help|-h           Show internal stage usage and exit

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
    --json|-j)
      json=1
      shift ;;
    -*)
      _error "unknown option for apply: $1" ;;
    *)
      _error "unexpected argument for apply: $1" ;;
  esac
done

# ── Setup project state ───────────────────────────────────────────────────────
_setup
_configure_output_mode "$quiet" "$json"
_run_retry_validate_runs_root
_acquire_project_command_lock "apply"

# ── Validate run inputs ───────────────────────────────────────────────────────
_select_run "${run_selector:-latest}"
_run_retry_validate_selected_run_paths "$RUN_DIR"
_acquire_run_lock "$RUN_ID" "$RUN_DIR"
_run_retry_recover_no_side_effects_attempt "$RUN_DIR"
_pipeline_require_apply_inputs
existing_apply_state="$(_run_retry_classify_apply "$RUN_DIR")"
case "$existing_apply_state" in
  completed)
    _error "Apply already completed for run ${RUN_ID}" ;;
  ambiguous|partial)
    _error "Run ${RUN_ID} has an ambiguous or partial apply attempt. Record apply-reconciliation.json before apply can continue." ;;
esac

# ── Resolve adapter execution ─────────────────────────────────────────────────
adapter_name="${ADAPTER:-}"
_adapter_require_operational "$adapter_name" "$PWD" >/dev/null
adapter_runner="$(_ticket_manager_adapter_require_runner "$adapter_name")"
apply_timeout="$(_pipeline_stage_timeout_seconds apply)"
apply_wrapup="$(_pipeline_wrapup_timeout_seconds)"
_run_retry_archive_no_side_effects_attempt "$RUN_DIR"

# Adapter runners receive an attempt-specific request file and should write its
# attempt-specific result file. Canonical copies preserve the existing run
# artifact contract without allowing an earlier result to satisfy this attempt.
adapter_request_file="${RUN_DIR}/adapter-request.json"
adapter_result_file="${RUN_DIR}/adapter-output.json"
adapter_stdout_file="$(mktemp)"
adapter_stderr_file="$(mktemp)"
apply_status=0
apply_result=""
apply_error=""
apply_tree_snapshot=""
had_errexit=0
ticket_count=$(_tickets_count "$(cat "${RUN_DIR}/tickets.json")")
ticket_digest="$(_run_retry_ticket_digest "$RUN_DIR")"
apply_started_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
apply_attempt_id="${RUN_ID}-${apply_started_at//[:T-]/}-$$-${RANDOM}"
_run_retry_attempt_id_is_safe "$apply_attempt_id" || _error "Generated apply attempt id is unsafe: $apply_attempt_id"
apply_attempts_dir="${RUN_DIR}/apply-attempts"
apply_attempt_dir="${apply_attempts_dir}/${apply_attempt_id}"
attempt_tickets_file="${apply_attempt_dir}/tickets.json"
attempt_request_file="${apply_attempt_dir}/adapter-request.json"
attempt_result_file="${apply_attempt_dir}/adapter-output.json"
for apply_destination in \
  "$adapter_request_file" \
  "$adapter_result_file" \
  "${RUN_DIR}/apply-attempt.json" \
  "${RUN_DIR}/apply-receipt.json" \
  "${RUN_DIR}/meta.json"; do
  _run_retry_require_path_within_run "$RUN_DIR" "$apply_destination" ||
    _error "Apply destination resolves outside run ${RUN_ID}: $apply_destination"
done
[[ ! -L "$apply_attempts_dir" ]] || _error "Apply attempts path must not be a symlink: $apply_attempts_dir"
mkdir -p "$apply_attempts_dir"
_run_retry_require_path_within_run "$RUN_DIR" "$apply_attempts_dir/.apply-boundary" ||
  _error "Apply attempts path resolves outside run ${RUN_ID}: $apply_attempts_dir"
if ! mkdir "$apply_attempt_dir"; then
  _error "Could not allocate fresh adapter artifacts for apply attempt ${apply_attempt_id}"
fi
_run_retry_require_path_within_run "$RUN_DIR" "$apply_attempt_dir/.apply-boundary" ||
  _error "Apply attempt path resolves outside run ${RUN_ID}: $apply_attempt_dir"
for apply_destination in "$attempt_tickets_file" "$attempt_request_file" "$attempt_result_file"; do
  _run_retry_require_path_within_run "$RUN_DIR" "$apply_destination" ||
    _error "Apply attempt destination resolves outside run ${RUN_ID}: $apply_destination"
done
cp "${RUN_DIR}/tickets.json" "$attempt_tickets_file"
[[ "$(_run_retry_digest_file "$attempt_tickets_file")" == "$ticket_digest" ]] ||
  _error "Apply ticket snapshot does not match the original queue digest"

# ── Build adapter request ─────────────────────────────────────────────────────
jq -n \
  --arg operation "import_tickets" \
  --arg project_root "$PWD" \
  --arg run_id "$RUN_ID" \
  --arg run_dir "$RUN_DIR" \
  --arg attempt_id "$apply_attempt_id" \
  --arg adapter "$adapter_name" \
  --arg ticket_digest "$ticket_digest" \
  --arg output_path "$attempt_result_file" \
  --slurpfile tickets "$attempt_tickets_file" \
  '{operation:$operation,project_root:$project_root,run_id:$run_id,run_dir:$run_dir,
    attempt_id:$attempt_id,adapter:$adapter,ticket_digest:$ticket_digest,
    output_path:$output_path,tickets:$tickets[0]}' \
  > "$attempt_request_file"

# Persist the side-effect boundary before the adapter process starts. Any exit
# after this write is ambiguous until an operator records reconciliation.
attempt_boundary_tmp="${RUN_DIR}/.apply-attempt.${apply_attempt_id}.tmp"
_run_retry_require_path_within_run "$RUN_DIR" "$attempt_boundary_tmp" ||
  _error "Apply boundary path resolves outside run ${RUN_ID}: $attempt_boundary_tmp"
jq -n \
  --arg attempt_id "$apply_attempt_id" \
  --arg adapter "$adapter_name" \
  --arg ticket_digest "$ticket_digest" \
  --arg started_at "$apply_started_at" \
  --arg request_file "$attempt_request_file" \
  --arg result_file "$attempt_result_file" \
  '{status:"started",attempt_id:$attempt_id,adapter:$adapter,ticket_digest:$ticket_digest,started_at:$started_at,request_file:$request_file,result_file:$result_file}' \
  > "$attempt_boundary_tmp"
mv "$attempt_boundary_tmp" "${RUN_DIR}/apply-attempt.json"

cp "$attempt_request_file" "${adapter_request_file}.tmp"
mv "${adapter_request_file}.tmp" "$adapter_request_file"
tmp="$(mktemp)"
jq \
  --arg attempt_id "$apply_attempt_id" \
  --arg adapter "$adapter_name" \
  --arg ticket_digest "$ticket_digest" \
  --arg started_at "$apply_started_at" \
  '.status = "apply_started"
   | .apply = {status:"started",attempt_id:$attempt_id,adapter:$adapter,ticket_digest:$ticket_digest,started_at:$started_at}' \
  "${RUN_DIR}/meta.json" > "$tmp" && mv "$tmp" "${RUN_DIR}/meta.json"

apply_tree_snapshot="$(_run_retry_tree_hash "$RUN_DIR" "$attempt_result_file" true false "$RUN_DIR/logs/apply.log")" ||
  _error "Could not snapshot core-owned apply evidence before adapter execution"

# ── Execute adapter ───────────────────────────────────────────────────────────
adapter_runner="$(_ticket_manager_adapter_require_runner "$adapter_name")"
print_section "Applying tickets"
if _spinner_enabled; then
  _spinner_start "Applying tickets through ${adapter_name}..."
  if [[ "$-" == *e* ]]; then had_errexit=1; set +e; fi
  LUMBERHACK_WATCHDOG_STAGE="apply" _watchdog_run_to_files "$apply_timeout" "$apply_wrapup" "" "$adapter_stdout_file" "$adapter_stderr_file" \
    env LUMBERHACK_DIR="$LUMBERHACK_DIR" "$BASH" "$adapter_runner" "$attempt_request_file"
  apply_status=$?
  if [[ "$had_errexit" -eq 1 ]]; then set -e; fi
  _spinner_stop
else
  [[ "$quiet" == "1" ]] || _outf '  Adapter: %s\n' "$adapter_name"
  if [[ "$-" == *e* ]]; then had_errexit=1; set +e; fi
  LUMBERHACK_WATCHDOG_STAGE="apply" _watchdog_run_to_files "$apply_timeout" "$apply_wrapup" "" "$adapter_stdout_file" "$adapter_stderr_file" \
    env LUMBERHACK_DIR="$LUMBERHACK_DIR" "$BASH" "$adapter_runner" "$attempt_request_file"
  apply_status=$?
  if [[ "$had_errexit" -eq 1 ]]; then set -e; fi
fi

# ── Validate adapter result ───────────────────────────────────────────────────
_run_retry_validate_selected_run_paths "$RUN_DIR"
[[ "$(_run_retry_tree_hash "$RUN_DIR" "$attempt_result_file" true false "$RUN_DIR/logs/apply.log")" == "$apply_tree_snapshot" ]] ||
  _error "Adapter changed core-owned apply evidence; only the designated output path may be written"
[[ -d "$apply_attempts_dir" && ! -L "$apply_attempts_dir" ]] ||
  _error "Adapter replaced the apply attempts path for run ${RUN_ID}"
[[ -d "$apply_attempt_dir" && ! -L "$apply_attempt_dir" ]] ||
  _error "Adapter replaced the apply attempt path for attempt ${apply_attempt_id}"
for apply_destination in "$attempt_tickets_file" "$attempt_request_file" "$attempt_result_file" "$adapter_request_file" "$adapter_result_file"; do
  _run_retry_require_path_within_run "$RUN_DIR" "$apply_destination" ||
    _error "Adapter replaced an apply path outside run ${RUN_ID}: $apply_destination"
  [[ ! -L "$apply_destination" ]] || _error "Adapter replaced an apply artifact with a symbolic link: $apply_destination"
done
[[ -f "$attempt_tickets_file" && -f "$attempt_request_file" && -f "$adapter_request_file" ]] ||
  _error "Adapter removed required apply attempt evidence for attempt ${apply_attempt_id}"
_run_retry_apply_artifacts_match_identity "$RUN_DIR" "$apply_attempt_id" "$adapter_name" "$ticket_digest" ||
  _error "Adapter changed apply attempt evidence for attempt ${apply_attempt_id}"

if [[ "$apply_status" -eq 124 ]]; then
  rm -f "$adapter_stdout_file" "$adapter_stderr_file"
  _error "Adapter '${adapter_name}' timed out after ${apply_timeout}s"
fi

if [[ -s "$attempt_result_file" ]]; then
  apply_result="$(cat "$attempt_result_file")"
else
  apply_result="$(cat "$adapter_stdout_file")"
  printf '%s' "$apply_result" > "$attempt_result_file"
fi

_run_retry_apply_artifacts_match_identity "$RUN_DIR" "$apply_attempt_id" "$adapter_name" "$ticket_digest" ||
  _error "Adapter result path or attempt evidence changed for attempt ${apply_attempt_id}"

if ! jq -se 'length == 1 and (.[0] | type == "object") and (.[0].ok | type == "boolean") and (.[0].status | type == "string")' \
  "$attempt_result_file" >/dev/null 2>&1; then
  apply_error="$(tail -n 1 "$adapter_stderr_file" 2>/dev/null || true)"
  rm -f "$adapter_stdout_file" "$adapter_stderr_file"
  [[ -n "${apply_error//[[:space:]]/}" ]] || apply_error="adapter returned invalid JSON"
  apply_error="$(_terminal_safe_text "$apply_error")"
  _error "Adapter '${adapter_name}' failed: ${apply_error}"
fi

if [[ "$apply_status" -ne 0 || "$(printf '%s' "$apply_result" | jq -r '.ok')" != "true" ]]; then
  apply_error="$(printf '%s' "$apply_result" | jq -r '.error // empty')"
  [[ -n "${apply_error//[[:space:]]/}" ]] || apply_error="$(tail -n 1 "$adapter_stderr_file" 2>/dev/null || true)"
  rm -f "$adapter_stdout_file" "$adapter_stderr_file"
  [[ -n "${apply_error//[[:space:]]/}" ]] || apply_error="adapter exited with status ${apply_status}"
  apply_error="$(_terminal_safe_text "$apply_error")"
  _error "Adapter '${adapter_name}' failed: ${apply_error}"
fi

if ! _run_retry_adapter_import_result_matches "$attempt_result_file" "$ticket_count"; then
  rm -f "$adapter_stdout_file" "$adapter_stderr_file"
  _error "Adapter '${adapter_name}' failed: adapter success must report status imported with integer imported_count equal to ticket count ${ticket_count}"
fi

rm -f "$adapter_stdout_file" "$adapter_stderr_file"
cp "$attempt_result_file" "$adapter_result_file"

# ── Persist apply metadata ────────────────────────────────────────────────────
apply_completed_at="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
jq -n \
  --arg attempt_id "$apply_attempt_id" \
  --arg adapter "$adapter_name" \
  --arg ticket_digest "$ticket_digest" \
  --arg started_at "$apply_started_at" \
  --arg completed_at "$apply_completed_at" \
  --argjson ticket_count "$ticket_count" \
  --slurpfile adapter_result "$attempt_result_file" \
  '{status:"completed",attempt_id:$attempt_id,adapter:$adapter,ticket_digest:$ticket_digest,started_at:$started_at,completed_at:$completed_at,ticket_count:$ticket_count,adapter_result:$adapter_result[0]}' \
  > "${RUN_DIR}/apply-receipt.json"
if [[ -f "${RUN_DIR}/meta.json" ]]; then
  tmp=$(mktemp)
  jq     --arg adapter "$adapter_name"     --arg timestamp "$apply_completed_at"     --arg attempt_id "$apply_attempt_id"     --arg ticket_digest "$ticket_digest"     --arg started_at "$apply_started_at"     --slurpfile adapter_result "$attempt_result_file"     --argjson ticket_count "$ticket_count"     '.adapter = $adapter
     | .status = "adapter_apply_complete"
     | .apply = {
         status: "completed",
         attempt_id: $attempt_id,
         adapter: $adapter,
         ticket_digest: $ticket_digest,
         started_at: $started_at,
         completed_at: $timestamp,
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
    --slurpfile adapter_result "$attempt_result_file" \
    --argjson startup_checkpoints "$(_startup_checkpoint_dump_json)" \
    '{run_id:$run_id,adapter:$adapter,status:$status,adapter_result:$adapter_result[0],startup_checkpoints:$startup_checkpoints}'
else
  print_section "Adapter apply complete"
  _outf '  Run ID:    %s\n' "$RUN_ID"
  _outf '  Adapter:   %s\n' "$adapter_name"
  _outf '  Imported:  %s\n' "$(printf '%s' "$apply_result" | jq -r '.imported_count // 0')"
  _outf '  Apply history recorded in meta.json\n\n'
fi
