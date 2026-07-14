#!/usr/bin/env bash
# scan.sh — Internal stage 1 contract: inspect the codebase and update project context
#
# Invoked only by pipeline/lifecycle orchestration. Not a public CLI command.
# Internal invocation: bash scan.sh [options]
#
# Options:
#   --from <path>      Use a file or folder as current-state context source material; repeat for multiple sources
#   --form <path>      Alias for --from
#
# Options (Output):
#   --json             Output JSON format
#   --quiet|-q         Suppress human-readable output
#   --help|-h          Show internal stage usage and exit

# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/helpers.sh"

# ── Parse flags ───────────────────────────────────────────────────────────────
json=0
quiet=0
internal_target_run=""
context_source_inputs=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)          _show_help "${BASH_SOURCE[0]}"; exit 0 ;;
    --quiet|-q)         quiet=1; shift ;;
    --json)             json=1; shift ;;
    --from|--form)
      [[ $# -ge 2 && "${2:-}" != --* ]] || _error "Missing value for $1"
      context_source_inputs+=("$2")
      shift 2 ;;
    --lumberhack-internal-target-run)
      [[ $# -ge 2 && "${2:-}" != --* ]] || _error "missing internal scan target run"
      internal_target_run="$2"
      shift 2 ;;
    -j)                 _error "unknown option for scan: $1" ;;
    --deep)             _error "unknown option for scan: $1" ;;
    -*)                 _error "unknown option for scan: $1" ;;
    *)                  _error "scan does not accept a concept. Start a fresh lifecycle with: lumberhack run \"Build X\"" ;;
  esac
done

_configure_output_mode "$quiet" "$json"

# ── Resolve target run ────────────────────────────────────────────────────────
_setup
if [[ -n "$internal_target_run" ]]; then
  internal_lock_file="$(_project_lock_file)"
  if [[ ! -f "$internal_lock_file" ]] || ! _project_lock_is_owned_by_related_process "$internal_lock_file"; then
    _error "internal scan target requires an active run, resume, or retry owner"
  fi
fi
_acquire_project_command_lock "scan"
if [[ -n "$internal_target_run" ]]; then
  _use_run "$internal_target_run"
elif [[ "${#context_source_inputs[@]}" -gt 0 && -n "$(_latest_existing_run_id)" ]]; then
  _use_run latest
else
  _setup_run
fi

context_source_abs=()
for source_path in "${context_source_inputs[@]}"; do
  _scan_require_readable_source "$source_path"
  context_source_abs+=("$(_scan_absolute_source_path "$source_path")")
done
scan_allowed_reference_sources_json="[]"
if [[ "${#context_source_abs[@]}" -gt 0 ]]; then
  scan_allowed_reference_sources_json="$(printf '%s\n' "${context_source_abs[@]}" | jq -Rcs 'split("\n") | map(select(length > 0))')"
fi

# ── Build repo scan and update project context ────────────────────────────────
print_section "Scanning codebase"

_coding_agent_require_available
project_context_target="$(_shared_project_context_file)"
project_context_bundle_dir="$(_shared_project_context_dir)"
project_context_analysis_target="$(_shared_project_context_analysis_file)"
project_context_metadata_target="$(_shared_project_context_metadata_file)"
project_context_references_dir="$(_shared_project_context_references_dir)"
project_context_references_index_file="$(_shared_project_context_references_index_file)"
mkdir -p "$project_context_bundle_dir" "$project_context_references_dir"
scan_response=""
scan_output_json=""
scan_summary=""
scan_timeout="$(_pipeline_stage_timeout_seconds scan)"
scan_report_dir="${RUN_DIR}/scan_reports/001"
request_file="${scan_report_dir}/request.json"
output_file="${scan_report_dir}/output.json"
mkdir -p "$scan_report_dir"

jq -n \
  --arg project_root "$PROJECT_ROOT" \
  --arg config_root "$LH_DIR" \
  --arg run_dir "$RUN_DIR" \
  --arg current_project_context_file "$project_context_target" \
  --arg current_analysis_file "$project_context_analysis_target" \
  --arg current_metadata_file "$project_context_metadata_target" \
  --arg reference_dir "$project_context_references_dir" \
  --arg reference_index_file "$project_context_references_index_file" \
  --argjson source_paths "$(printf '%s\n' "${context_source_abs[@]}" | jq -Rcs 'split("\n") | map(select(length > 0))')" \
  '{
    task: (if ($source_paths | length) > 0 then "scan_source" else "project_scan" end),
    project_root: $project_root,
    config_root: $config_root,
    run_dir: $run_dir,
    source_paths: $source_paths,
    existing_project_context_file: $current_project_context_file,
    existing_analysis_file: $current_analysis_file,
    existing_metadata_file: $current_metadata_file,
    reference_dir: $reference_dir,
    reference_index_file: $reference_index_file,
    output_contract: {
      ok: "boolean",
      project_context: "markdown string when ok is true",
      metadata: "object with classification and supporting arrays when ok is true",
      summary: "string when ok is true",
      references: "optional array of source material to preserve by path/url",
      error: "string when ok is false"
    }
  }' > "$request_file"

scan_prompt=$(_build_scan_agent_prompt "$request_file")

if _spinner_enabled; then
  had_errexit=0
  if [[ "$-" == *e* ]]; then had_errexit=1; set +e; fi
  scan_response=$(_spinner_run "Inspecting repository with ${CODING_AGENT}..." _coding_agent_run "inspect" "$PWD" "$scan_prompt" "$scan_timeout" "scan")
  scan_status=$?
  if [[ "$had_errexit" -eq 1 ]]; then set -e; fi
else
  [[ "$quiet" == "1" ]] || _outf "  Coding agent: %s\n" "${CODING_AGENT}"
  had_errexit=0
  if [[ "$-" == *e* ]]; then had_errexit=1; set +e; fi
  scan_response=$(_coding_agent_run "inspect" "$PWD" "$scan_prompt" "$scan_timeout" "scan")
  scan_status=$?
  if [[ "$had_errexit" -eq 1 ]]; then set -e; fi
fi
[[ "${scan_status:-0}" -eq 0 ]] || _error "Coding agent scan failed"

if [[ -z "${scan_response//[[:space:]]/}" ]]; then
  _error "Coding agent returned empty scan findings"
fi

scan_output_json="$(_scan_output_json "$scan_response")"
printf '%s\n' "$scan_output_json" > "$output_file"
if [[ "$(printf '%s\n' "$scan_output_json" | jq -r '.ok')" != "true" ]]; then
  _error "Project scan failed: $(printf '%s\n' "$scan_output_json" | jq -r '.error')"
fi

printf '%s\n' "$scan_output_json" | jq -r '.project_context' > "$project_context_target"
if _scan_output_metadata_is_valid "$scan_output_json"; then
  _scan_write_output_metadata "$scan_output_json" "${RUN_DIR}/scan_metadata.json"
else
  _write_scan_metadata "$(printf '%s\n' "$scan_output_json" | jq -r '.project_context')" "${RUN_DIR}/scan_metadata.json"
fi
cp "${RUN_DIR}/scan_metadata.json" "$project_context_metadata_target"
_merge_reference_index_from_output \
  "$scan_output_json" \
  "$project_context_references_index_file" \
  "$project_context_references_dir" \
  "$scan_allowed_reference_sources_json"
scan_summary="$(printf '%s\n' "$scan_output_json" | jq -r '.summary')"
_write_project_context_bundle "$RUN_DIR"
_write_execution_memory "$RUN_DIR"

# ── Update metadata ───────────────────────────────────────────────────────────
tmp=$(mktemp)
jq \
  --arg run_id "$RUN_ID" \
  '.run_id = $run_id | .status = "scan_complete"' \
  "${RUN_DIR}/meta.json" > "$tmp" && mv "$tmp" "${RUN_DIR}/meta.json"

# ── Output ────────────────────────────────────────────────────────────────────
print_section "Scan complete"

if [[ "$json" == "1" ]]; then
  context_sources_json="$(printf '%s\n' "${context_source_abs[@]}" | jq -Rcs 'split("\n") | map(select(length > 0))')"
  jq -n \
    --arg dir "$RUN_DIR" \
    --arg summary "$scan_summary" \
    --argjson context_sources "$context_sources_json" \
    '{
      run_dir: $dir,
      status: "scan_complete",
      project_context_file: ($dir + "/project_context.md"),
      project_context_dir: ($dir + "/project-context"),
      project_context_analysis_file: ($dir + "/project-context/analysis.md"),
      scan_metadata_file: ($dir + "/scan_metadata.json"),
      project_context_metadata_file: ($dir + "/project-context/metadata.json"),
      project_context_reference_dir: ($dir + "/project-context/references"),
      project_context_reference_index_file: ($dir + "/project-context/references.json"),
      project_context_sources: $context_sources,
      scan: {
        report_dir: ($dir + "/scan_reports/001"),
        summary: $summary
      },
      execution_memory_file: ($dir + "/execution_memory.md")
    }'
else
  _outf "  Run ID: %s\n" "$RUN_ID"
  _outf "  File: %s/project_context.md\n" "$RUN_DIR"
  _outf "  Context bundle: %s/project-context\n" "$RUN_DIR"
  [[ -n "$scan_summary" ]] && _outf "  Scan summary: %s\n" "$scan_summary"
  _outf "  The lifecycle continues automatically. After interruption, use lumberhack resume ${RUN_ID}.\n"
fi
