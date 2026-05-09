#!/usr/bin/env bash
# scan.sh — Step 0: Inspect the codebase and update project context
#
# Usage:
#   lumberhack scan [--from PATH]
#
# Options:
#   --from PATH  Use a file or folder as context source material
#   --form PATH  Alias for --from
#   --json       Output JSON format

set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/helpers.sh"
# -- Parse flags ---------------------------------------------------------------
json=0
quiet=0
context_source=""
context_source_abs=""
scan_cwd=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)          _show_help "${BASH_SOURCE[0]}"; exit 0 ;;
    --quiet|-q)         quiet=1; shift ;;
    --json)             json=1; shift ;;
    --from|--form)
      [[ $# -ge 2 && "${2:-}" != --* ]] || _error "missing value for $1"
      [[ -z "$context_source" ]] || _error "scan accepts only one --from source"
      context_source="$2"
      shift 2 ;;
    -j)                 _error "unknown option for scan: $1" ;;
    --deep)             _error "unknown option for scan: $1" ;;
    -*)                 _error "unknown option for scan: $1" ;;
    *)                  _error "scan does not accept a concept. Run: lumberhack assess \"Build X\"" ;;
  esac
done

_configure_output_mode "$quiet" "$json"

# -- Setup ---------------------------------------------------------------------
_setup
_acquire_project_command_lock "scan"
_setup_run

# -- Build repo scan and update project context --------------------------------
if [[ -n "$context_source" ]]; then
  [[ -f "$context_source" || -d "$context_source" ]] || _error "missing scan source: $context_source"
  print_section "Scanning context source"
  if [[ -d "$context_source" ]]; then
    context_source_abs="$(cd "$context_source" && pwd -P)"
    scan_cwd="$context_source_abs"
  else
    scan_cwd="$(cd "$(dirname "$context_source")" && pwd -P)"
    context_source_abs="$scan_cwd/$(basename "$context_source")"
  fi
else
  print_section "Scanning codebase"
  scan_cwd="$PWD"
fi

_coding_agent_require_available
scan_prompt=$(_build_scan_agent_prompt "$context_source_abs")
scan_response=""
scan_timeout="$(_pipeline_stage_timeout_seconds scan)"
scan_findings=""
project_context_dir="${RUN_DIR}/project-context"
analysis_file="${project_context_dir}/analysis.md"
metadata_file="${project_context_dir}/metadata.json"

if [[ "$quiet" == "1" ]]; then
  _spinner_start "Inspecting with ${CODING_AGENT}..."
  scan_response=$(_coding_agent_run "inspect" "$scan_cwd" "$scan_prompt" "$scan_timeout" "scan")
  _spinner_stop
else
  _outf "  Coding agent: %s\n" "${CODING_AGENT}"
  if [[ -n "$context_source" ]]; then
    _outf "  Source: %s\n" "$context_source"
  fi
  scan_response=$(_coding_agent_run "inspect" "$scan_cwd" "$scan_prompt" "$scan_timeout" "scan")
fi

if [[ -z "${scan_response//[[:space:]]/}" ]]; then
  _error "Coding agent returned empty scan findings"
fi

mkdir -p "$project_context_dir"
printf '%s\n' "$scan_response" > "$analysis_file"
if ! grep -q '^# Project Context' "$analysis_file"; then
  _error "Coding agent scan did not return a complete project_context.md"
fi
for required_section in "## Current State Notes" "## Constraints" "## Planning Notes" "## Scan Findings"; do
  required_body="$(_project_context_section_body "$analysis_file" "$required_section")"
  if [[ -z "${required_body//[[:space:]]/}" ]]; then
    _error "Coding agent scan did not include ${required_section}"
  fi
done
scan_findings="$(_project_context_section_body "$analysis_file" "## Scan Findings")"
_write_scan_metadata "$scan_findings" "$metadata_file"
cp "$analysis_file" "${RUN_DIR}/project_context.md"
cp "$metadata_file" "${RUN_DIR}/scan_metadata.json"
_write_execution_memory "$RUN_DIR"

# -- Update metadata -----------------------------------------------------------
tmp=$(mktemp)
jq \
  --arg run_id "$RUN_ID" \
  '.run_id = $run_id | .status = "scan_complete"' \
  "${RUN_DIR}/meta.json" > "$tmp" && mv "$tmp" "${RUN_DIR}/meta.json"

# -- Output --------------------------------------------------------------------
print_section "Scan complete"

if [[ "$json" == "1" ]]; then
  jq -n --arg dir "$RUN_DIR" --arg source "$context_source" '{run_dir: $dir, status: "scan_complete", project_context_dir: ($dir + "/project-context"), project_context_file: ($dir + "/project-context/analysis.md"), analysis_file: ($dir + "/project-context/analysis.md"), scan_metadata_file: ($dir + "/project-context/metadata.json"), metadata_file: ($dir + "/project-context/metadata.json"), legacy_project_context_file: ($dir + "/project_context.md"), legacy_scan_metadata_file: ($dir + "/scan_metadata.json"), execution_memory_file: ($dir + "/execution_memory.md"), context_source: (if $source == "" then null else $source end)}'
else
  _outf "  Run ID: %s\n" "$RUN_ID"
  _outf "  Project context: %s\n" "$analysis_file"
  _outf "  Metadata: %s\n" "$metadata_file"
  if [[ -n "$context_source" ]]; then
    _outf "  Source: %s\n" "$context_source"
  fi
  _outf "  Next: edit project-context/analysis.md if you need to add intent or constraints before assess\n"
fi
