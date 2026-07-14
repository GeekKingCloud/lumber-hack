#!/usr/bin/env bash
# run.sh — Full pipeline: scan -> assess -> delegate -> slice -> ticket -> realign -> apply
#
# Usage:
#   lumberhack run [concept]
#   lumberhack run --scan docs --spec designs [concept]
#
# Aliases: hew, execute
#
# Options:
#   --scan <SOURCE>    Add local current-state source material for scan; repeat for multiple sources
#   --spec <SOURCE>    Add local future-state source material for assess; repeat for multiple sources
#   --assume           Let assess auto-answer its own questions with a coding agent
#
# Options (Output):
#   --json|-j          Output JSON with file paths and executed/skipped steps
#   --quiet|-q         Suppress human-readable output
#   --help|-h          Show run usage help and exit

# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/helpers.sh"

_json_array() {
  if [[ "$#" -eq 0 ]]; then
    printf '[]'
  else
    printf '%s\n' "$@" | jq -R . | jq -s .
  fi
}

_run_valid_stage() {
  case "$1" in
    scan|assess|delegate|slice|ticket|realign|apply) return 0 ;;
    *) return 1 ;;
  esac
}

_run_normalize_selector() {
  local selector="$1"

  case "$selector" in
    latest)
      printf '%s\n' "$selector" ;;
    ''|*[!0-9]*)
      return 1 ;;
    *)
      printf '%03d\n' "$((10#$selector))" ;;
  esac
}

_run_is_skipped() {
  [[ "${SKIP_MAP[$1]:-0}" == "1" ]]
}

_run_stage_title() {
  case "$1" in
    scan) printf 'Step 1: Scan' ;;
    assess) printf 'Step 2: Assess' ;;
    delegate) printf 'Step 3: Delegate' ;;
    slice) printf 'Step 4: Slice' ;;
    ticket) printf 'Step 5: Ticket' ;;
    realign) printf 'Step 6: Realign' ;;
    apply) printf 'Step 7: Apply' ;;
    *) printf '%s' "$1" ;;
  esac
}

_run_stage_detail() {
  case "$1" in
    scan) printf 'check for an existing project or create greenfield context' ;;
    assess) printf 'settle the concept, source material, and assessment questions' ;;
    delegate) printf 'choose planning disciplines from the validated assessment' ;;
    slice) printf 'break disciplines into ordered implementation slices' ;;
    ticket) printf 'write provisional tickets from the slices' ;;
    realign) printf 'review and approve the generated queue' ;;
    apply) printf 'import approved tickets through the selected adapter' ;;
    *) printf 'run pipeline stage' ;;
  esac
}

_run_print_step_map() {
  _outf '  Workflow:\n'
  _outf '    Step 1: Scan     - %s\n' "$(_run_stage_detail scan)"
  _outf '    Step 2: Assess   - %s\n' "$(_run_stage_detail assess)"
  _outf '      2A. Concept or idea\n'
  _outf '      2B. Existing design, architecture, source files, or assets\n'
  _outf '      2C. Question rounds, saved after each answer or skip\n'
  _outf '    Step 3: Delegate - %s\n' "$(_run_stage_detail delegate)"
  _outf '    Step 4: Slice    - %s\n' "$(_run_stage_detail slice)"
  _outf '    Step 5: Ticket   - %s\n' "$(_run_stage_detail ticket)"
  _outf '    Step 6: Realign  - %s\n' "$(_run_stage_detail realign)"
  _outf '    Step 7: Apply    - %s\n\n' "$(_run_stage_detail apply)"
}

_run_stage_start() {
  local stage="$1"
  _outf '  %s\n' "$(_run_stage_title "$stage")"
  _outf '    %s\n' "$(_run_stage_detail "$stage")"
  _verbose_logf 'START %s (run %s)' "$stage" "${RUN_ID:-new}"
}

_run_stage_finish() {
  local stage="$1"
  _verbose_logf 'FINISH %s (run %s)' "$stage" "${RUN_ID:-unknown}"
  _outf '\n'
}

_run_assess_source_material_status() {
  [[ -f "${RUN_DIR}/meta.json" ]] || { printf 'missing'; return 0; }
  _jq_text '.assessment.source_material.status // "missing"' "${RUN_DIR}/meta.json" 2>/dev/null || printf 'missing'
}

_run_mark_assess_source_material_complete() {
  local count="$1"
  local tmp=""

  [[ -n "${RUN_DIR:-}" && -f "${RUN_DIR}/meta.json" ]] || return 0
  tmp=$(mktemp)
  jq \
    --arg count "$count" \
    --arg updated_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '.assessment.source_material = {
      status: "complete",
      count: ($count | tonumber),
      updated_at: $updated_at
    }' "${RUN_DIR}/meta.json" > "$tmp" && mv "$tmp" "${RUN_DIR}/meta.json"
}

_run_collect_assess_sources_interactive() {
  local source_path=""
  local initial_count="${#assess_source_inputs[@]}"
  local resolved_source_path=""

  [[ "$run_is_interactive" == "1" ]] || return 0
  [[ "${SKIP_MAP[assess]:-0}" != "1" ]] || return 0
  [[ -f "${RUN_DIR}/development_plan.md" ]] && return 0

  _outf '  Step 2B: Existing design, architecture, source files, or assets\n'
  _outf '    Give a path or describe the source; leave blank when there are no more.\n'
  while true; do
    source_path="$(ask "Idea/source material")"
    [[ -z "${source_path//[[:space:]]/}" ]] && break
    while IFS= read -r resolved_source_path; do
      [[ -n "$resolved_source_path" ]] && assess_source_inputs+=("$resolved_source_path")
    done < <(_source_hint_resolve_paths "assess" "$source_path")
  done

  _run_mark_assess_source_material_complete "${#assess_source_inputs[@]}"
  if [[ "${#assess_source_inputs[@]}" -eq "$initial_count" ]]; then
    _outf '    No assessment source material added.\n\n'
  else
    _outf '    Assessment source material ready: %s item(s).\n\n' "$(( ${#assess_source_inputs[@]} - initial_count ))"
  fi
}

_run_require_skip_artifact() {
  local stage="$1"

  case "$stage" in
    scan)
      _require_run_artifact "project_context.md" "lumberhack resume ${RUN_ID}" > /dev/null
      ;;
    assess)
      _require_run_artifact "development_plan.md" "lumberhack resume ${RUN_ID}" > /dev/null
      ;;
    delegate)
      _pipeline_require_json_artifact "disciplines.json" "lumberhack resume ${RUN_ID}" "array" > /dev/null
      ;;
    slice)
      _pipeline_require_json_artifact "slices.json" "lumberhack resume ${RUN_ID}" "array" > /dev/null
      _pipeline_require_json_artifact "slice-flags.json" "lumberhack resume ${RUN_ID}" "array" > /dev/null
      ;;
    ticket)
      _pipeline_require_json_artifact "unapproved_tickets.json" "lumberhack resume ${RUN_ID}" "array" > /dev/null
      _pipeline_require_ticket_flags_artifact
      ;;
    realign)
      _pipeline_require_json_artifact "tickets.json" "lumberhack resume ${RUN_ID}" "array" > /dev/null
      ;;
    apply)
      :
      ;;
  esac
}

_run_stage_artifact_complete() {
  local stage="$1"

  case "$stage" in
    assess)
      [[ -f "${RUN_DIR}/development_plan.md" ]]
      ;;
    delegate)
      [[ -f "${RUN_DIR}/disciplines.json" ]] || return 1
      jq -e 'type == "array" and length > 0' "${RUN_DIR}/disciplines.json" > /dev/null 2>&1 || return 1
      _disciplines_validate_json "$(cat "${RUN_DIR}/disciplines.json")"
      ;;
    slice)
      [[ -f "${RUN_DIR}/disciplines.json" && -f "${RUN_DIR}/slices.json" && -f "${RUN_DIR}/slice-flags.json" ]] || return 1
      jq -e --slurpfile disciplines "${RUN_DIR}/disciplines.json" '
        . as $slices |
        type == "array" and length > 0 and
        all($disciplines[0][]; .discipline as $discipline | any($slices[]; .discipline == $discipline))
      ' "${RUN_DIR}/slices.json" > /dev/null 2>&1
      ;;
    ticket)
      [[ -f "${RUN_DIR}/slices.json" && -f "${RUN_DIR}/unapproved_tickets.json" && -f "${RUN_DIR}/ticket-sources.json" ]] || return 1
      _pipeline_require_ticket_flags_artifact > /dev/null 2>&1 || return 1
      jq -e --slurpfile slices "${RUN_DIR}/slices.json" '
        . as $sources |
        type == "array" and length > 0 and
        all($slices[0][]; .discipline as $discipline | .slice as $slice | any($sources[]; .discipline == $discipline and .slice == $slice))
      ' "${RUN_DIR}/ticket-sources.json" > /dev/null 2>&1
      ;;
    realign)
      [[ -f "${RUN_DIR}/tickets.json" ]] && jq -e 'type == "array" and length > 0' "${RUN_DIR}/tickets.json" > /dev/null 2>&1
      ;;
    apply)
      [[ -f "${RUN_DIR}/meta.json" ]] && jq -e '.apply.status == "completed"' "${RUN_DIR}/meta.json" > /dev/null 2>&1
      ;;
    *)
      return 1
      ;;
  esac
}

_run_stage_meta_complete() {
  local stage="$1"
  local status=""
  local retry_first=""
  local stage_index=""
  local retry_first_index=""

  [[ -f "${RUN_DIR}/meta.json" ]] || return 1
  status="$(_jq_text '.status // empty' "${RUN_DIR}/meta.json" 2>/dev/null || true)"
  retry_first="$(_jq_text '.retry.first_incomplete_stage // empty' "${RUN_DIR}/meta.json" 2>/dev/null || true)"
  if [[ -n "$retry_first" && "$retry_first" != "pipeline_complete" ]]; then
    stage_index="$(_run_retry_stage_index "$stage" 2>/dev/null || true)"
    retry_first_index="$(_run_retry_stage_index "$retry_first" 2>/dev/null || true)"
    if [[ -n "$stage_index" && -n "$retry_first_index" ]] && (( stage_index < retry_first_index )); then
      return 0
    fi
  fi

  case "$stage" in
    assess)
      return 0
      ;;
    delegate)
      case "$status" in
        '')
          # Legacy fixtures and older interrupted runs may have valid discipline
          # artifacts without stage metadata. Trust the artifact validator there,
          # but do not treat an explicit pre-delegate status as complete.
          return 0 ;;
        delegation_complete|slice_complete|ticket_complete|realign_complete|adapter_apply_complete|pipeline_complete)
          return 0 ;;
        *)
          return 1 ;;
      esac
      ;;
    slice)
      case "$status" in
        slice_complete|ticket_complete|realign_complete|adapter_apply_complete|pipeline_complete) return 0 ;;
        *) return 1 ;;
      esac
      ;;
    ticket)
      case "$status" in
        ticket_complete|realign_complete|adapter_apply_complete|pipeline_complete) return 0 ;;
        *) return 1 ;;
      esac
      ;;
    realign)
      case "$status" in
        realign_complete|adapter_apply_complete|pipeline_complete) return 0 ;;
        *) return 1 ;;
      esac
      ;;
    apply)
      [[ "$status" == "adapter_apply_complete" || "$status" == "pipeline_complete" ]] && jq -e '.apply.status == "completed"' "${RUN_DIR}/meta.json" > /dev/null 2>&1
      ;;
    *)
      return 1
      ;;
  esac
}

_run_should_use_existing_stage() {
  local stage="$1"

  if _run_is_skipped "$stage"; then
    return 0
  fi

  [[ -n "$run_selector" ]] || return 1
  if [[ "$stage" == "assess" ]] && ! _assessment_is_delegatable "${RUN_DIR}/development_plan.md"; then
    if [[ "$assume_mode" -eq 1 || -f "${RUN_DIR}/answers.json" ]]; then
      return 1
    fi
  fi

  _run_stage_artifact_complete "$stage" && _run_stage_meta_complete "$stage"
}

_run_discipline_has_slices() {
  local discipline="$1"

  [[ -f "${RUN_DIR}/slices.json" ]] || return 1
  jq -e --arg discipline "$discipline" 'any(.[]; .discipline == $discipline)' "${RUN_DIR}/slices.json" > /dev/null 2>&1
}

_run_slice_has_ticket() {
  local discipline="$1"
  local slice_name="$2"

  [[ -f "${RUN_DIR}/unapproved_tickets.json" && -f "${RUN_DIR}/ticket-sources.json" ]] || return 1
  jq -e --arg discipline "$discipline" --arg slice "$slice_name" '
    any(.[]; .discipline == $discipline and .slice == $slice)
  ' "${RUN_DIR}/ticket-sources.json" > /dev/null 2>&1
}

_run_stage() {
  local stage="$1"
  shift
  _run_stage_start "$stage"
  if ! _pipeline_stage_cmd "$stage" "$@"; then
    _error "${stage} failed. See ${_PIPELINE_LAST_STAGE_LOG:-.lumber-hack/runs/${RUN_ID:-latest}/logs/${stage}.log}"
  fi
  _run_stage_finish "$stage"
}

_run_assessment_has_answers_needed() {
  [[ -f "${RUN_DIR}/development_plan.md" ]] || return 1
  _assessment_is_delegatable "${RUN_DIR}/development_plan.md" && return 1
  [[ "$(_assessment_unanswered_count "${RUN_DIR}/development_plan.md")" -gt 0 ]]
}

_run_answers_file() {
  printf '%s/answers.json' "$RUN_DIR"
}

_run_apply_saved_assessment_answers() {
  local answers_file="$(_run_answers_file)"
  local development_plan_file="${RUN_DIR}/development_plan.md"

  [[ -f "$answers_file" ]] || return 0
  [[ -f "$development_plan_file" ]] || return 0
  _assessment_is_delegatable "$development_plan_file" && return 0
  _apply_answers_from_json "$development_plan_file" "$answers_file" > /dev/null
}

_run_out_wrapped() {
  local indent="$1"
  local text="$2"
  local width="${COLUMNS:-88}"

  if [[ "$width" -lt 50 ]]; then
    width=88
  fi

  printf '%s\n' "$text" | awk -v indent="$indent" -v width="$width" '
    {
      line = indent
      for (i = 1; i <= NF; i++) {
        word = $i
        if (length(line) > length(indent) && length(line) + 1 + length(word) > width) {
          print line
          line = indent word
        } else if (length(line) > length(indent)) {
          line = line " " word
        } else {
          line = line word
        }
      }
      if (length(line) > length(indent)) {
        print line
      }
    }
  '
}

_run_prompt_for_assessment_answers() {
  local development_plan_file="${RUN_DIR}/development_plan.md"
  local question_num=""
  local question_text=""
  local question_why=""
  local question_recommended=""
  local question_scope=""
  local question_guidance=""
  local answer=""
  local question_line=""
  local question_lines=()

  _outf '  Answer each question, press Enter to use the displayed default, or type /skip.\n'
  _outf '  Progress is saved after each answer.\n\n'

  mapfile -t question_lines < <(_list_unanswered_questions "$development_plan_file")
  for question_line in "${question_lines[@]}"; do
    IFS=$'\t' read -r question_num question_text question_why question_recommended question_scope <<< "$question_line"
    [[ -z "$question_num" || -z "$question_text" ]] && continue
    _outf '  Q%s\n' "$question_num"
    _run_out_wrapped '    ' "$question_text"
    if [[ -n "$question_why" ]]; then
      _outf '    Why:\n'
      _run_out_wrapped '      ' "$question_why"
    fi
    if [[ -n "$question_recommended" ]]; then
      _outf '    Default:\n'
      _run_out_wrapped '      ' "$question_recommended"
    fi
    if [[ -n "$question_scope" ]]; then
      question_guidance="$(_assessment_question_scope_guidance "$question_scope")"
      if [[ -n "$question_guidance" ]]; then
        _outf '    Answer guidance:\n'
        _run_out_wrapped '      ' "$question_guidance"
      fi
    fi
    answer=$(ask "Answer")
    case "${answer,,}" in
      skip|/skip)
        _skip_question "$development_plan_file" "$question_num" "Skipped by user during assessment interview."
        _outf '  Q%s skipped. You can revisit it later by editing %s.\n\n' "$question_num" "$development_plan_file"
        continue
        ;;
    esac
    if [[ -z "${answer//[[:space:]]/}" && -n "$question_recommended" ]]; then
      answer="Assumed default: ${question_recommended}"
    fi
    _apply_answer_to_question "$development_plan_file" "$question_num" "$answer"
    _outf '\n'
  done
}

_run_answer_assessment_interactive() {
  local assess_status=0
  local assessment_state=""
  local unanswered=0
  local before_answered=0
  local after_answered=0
  local before_unanswered=0
  local after_unanswered=0

  [[ "$run_is_interactive" == "1" ]] || return 0
  [[ "$assume_mode" -eq 0 ]] || return 0

  while _run_assessment_has_answers_needed; do
    assessment_state=$(_assessment_status "${RUN_DIR}/development_plan.md")
    if [[ "$assessment_state" == "assessment_budget_reached" || "$assessment_state" == "assessment_needs_decision" ]]; then
      return 0
    fi

    _run_apply_saved_assessment_answers
    unanswered=$(_assessment_unanswered_count "${RUN_DIR}/development_plan.md")
    before_answered=$(_answered_total "${RUN_DIR}/development_plan.md")
    before_unanswered=$unanswered
    if [[ "$unanswered" -gt 0 ]]; then
      _outf '  Step 2C: Assessment question round\n'
      _outf '    Assessment has %s unanswered question(s).\n\n' "$unanswered"
      _run_prompt_for_assessment_answers
    fi
    set +e
    "${BASH:-bash}" "$LUMBERHACK_DIR/assess.sh" --run "$RUN_ID" --answer
    assess_status=$?
    set -e
    after_answered=$(_answered_total "${RUN_DIR}/development_plan.md")
    after_unanswered=$(_assessment_unanswered_count "${RUN_DIR}/development_plan.md")

    if [[ "$assess_status" -ne 0 ]]; then
      assessment_state=$(_assessment_status "${RUN_DIR}/development_plan.md")
      if [[ "$after_unanswered" -gt 0 && "$assessment_state" == "questions_generated" && ( "$after_answered" -gt "$before_answered" || "$after_unanswered" -lt "$before_unanswered" ) ]]; then
        continue
      fi
      _outf '  Assessment answering paused. Next: lumberhack resume\n\n'
      return 0
    fi
  done
}

declare -A SKIP_MAP=()
run_selector=""
internal_target_run=""
internal_start_stage=""
run_selector_candidate=""
concept_parts=()
assume_mode=0
json=0
quiet=0
scan_source_inputs=()
assess_source_inputs=()
scan_sources_from_cli=0
spec_sources_from_cli=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      _show_help "${BASH_SOURCE[0]}"
      exit 0 ;;
    --run)
      _error "unknown option for run: --run. Use 'lumberhack resume latest' or 'lumberhack resume RUN_ID'." ;;
    --lumberhack-internal-target-run)
      [[ $# -ge 2 ]] || _error "missing internal target run"
      internal_target_run="$2"
      shift 2 ;;
    --lumberhack-internal-start-stage)
      [[ $# -ge 2 ]] || _error "missing internal start stage"
      internal_start_stage="$2"
      shift 2 ;;
    --scan)
      [[ $# -ge 2 && "${2:-}" != --* ]] || _error "Missing value for $1"
      scan_source_inputs+=("$2")
      scan_sources_from_cli=1
      shift 2 ;;
    --spec)
      [[ $# -ge 2 && "${2:-}" != --* ]] || _error "Missing value for $1"
      assess_source_inputs+=("$2")
      spec_sources_from_cli=1
      shift 2 ;;
    --assume)
      assume_mode=1
      shift ;;
    --quiet|-q)
      quiet=1
      shift ;;
    --json|-j)
      json=1
      shift ;;
    --force|--noassess|--nodelegate|--nogenerate|--noapply)
      _error "unknown option for run: $1" ;;
    -*)
      _error "unknown option for run: $1" ;;
    *)
      if [[ -z "$run_selector" && "${#concept_parts[@]}" -eq 0 ]] && run_selector_candidate="$(_run_normalize_selector "$1" 2>/dev/null)"; then
        _error "Run ids are resumed with lumberhack resume [latest|RUN_ID]. Use lumberhack run to start a fresh run."
      else
        concept_parts+=("$1")
      fi
      shift ;;
  esac
done

if [[ -n "$internal_target_run" || -n "$internal_start_stage" ]]; then
  [[ -n "$internal_target_run" && -n "$internal_start_stage" ]] || _error "incomplete internal lifecycle target"
  run_selector="$(_run_normalize_selector "$internal_target_run")" || _error "invalid internal target run"
  _run_valid_stage "$internal_start_stage" || [[ "$internal_start_stage" == "pipeline_complete" ]] || _error "invalid internal start stage"
  if [[ "$internal_start_stage" != "pipeline_complete" ]]; then
    internal_start_index="$(_run_retry_stage_index "$internal_start_stage")"
    for internal_stage_index in "${!_run_retry_stages[@]}"; do
      (( internal_stage_index < internal_start_index )) && SKIP_MAP["${_run_retry_stages[$internal_stage_index]}"]=1
    done
  else
    for internal_stage in "${_run_retry_stages[@]}"; do SKIP_MAP["$internal_stage"]=1; done
  fi
fi

_setup
if [[ "$json" == "1" ]]; then
  _configure_output_mode 1 1
else
  _configure_output_mode "$quiet" 0
fi
if [[ -n "$internal_target_run" ]]; then
  internal_lock_file="$(_project_lock_file)"
  if [[ ! -f "$internal_lock_file" ]] || ! _project_lock_is_owned_by_related_process "$internal_lock_file"; then
    _error "internal lifecycle target requires an active resume or retry owner"
  fi
fi

concept="${concept_parts[*]:-}"

if [[ -n "$internal_target_run" ]]; then
  invocation_run_id="$run_selector"
  [[ "$invocation_run_id" == "latest" ]] && invocation_run_id="$(_latest_existing_run_id)"
  invocation_run_dir="${RUNS_DIR}/${invocation_run_id}"
  invocation_json="$(_run_invocation_json "$invocation_run_dir")" \
    || _error "Run ${invocation_run_id} is missing valid invocation metadata and cannot be resumed or retried safely."
  concept="$(printf '%s\n' "$invocation_json" | jq -r '.concept')"
  mapfile -t scan_source_inputs < <(printf '%s\n' "$invocation_json" | jq -r '.scan_sources[]')
  mapfile -t assess_source_inputs < <(printf '%s\n' "$invocation_json" | jq -r '.spec_sources[]')
  [[ "$(printf '%s\n' "$invocation_json" | jq -r '.assume')" == "true" ]] && assume_mode=1 || assume_mode=0
fi

executed_steps=()
skipped_steps=()
pipeline_status="pipeline_complete"
assessment_artifact_exists=0
assessment_was_delegatable=0
greenfield_without_scan=0

print_banner "lumber-hack run — Full Pipeline"
_run_print_step_map

run_is_interactive=0
if _stdin_is_tty && [[ "$json" != "1" && "$quiet" != "1" ]]; then
  run_is_interactive=1
fi

if [[ -n "$run_selector" && "$run_selector" == "latest" && -n "$(_latest_existing_run_id)" ]]; then
  latest_id="$(_latest_existing_run_id)"
  [[ -f "${LH_DIR}/runs/${latest_id}/development_plan.md" ]] && assessment_artifact_exists=1
  [[ -z "${concept//[[:space:]]/}" ]] && \
    concept=$(_jq_text '.concept // empty' "${LH_DIR}/runs/${latest_id}/meta.json" 2>/dev/null || true)
elif [[ -n "$run_selector" ]]; then
  [[ -f "${LH_DIR}/runs/${run_selector}/development_plan.md" ]] && assessment_artifact_exists=1
  [[ -z "${concept//[[:space:]]/}" && -f "${LH_DIR}/runs/${run_selector}/meta.json" ]] && \
    concept=$(_jq_text '.concept // empty' "${LH_DIR}/runs/${run_selector}/meta.json" 2>/dev/null || true)
fi

if [[ "$scan_sources_from_cli" == "1" && ( -n "$run_selector" || "${SKIP_MAP[scan]:-0}" == "1" ) ]]; then
  _error "--scan can only be used when run will execute scan"
fi

if [[ "$spec_sources_from_cli" == "1" && "${SKIP_MAP[assess]:-0}" == "1" ]]; then
  _error "--spec can only be used when run will execute assess"
fi

if [[ "$run_is_interactive" == "1" && -z "$run_selector" && "${SKIP_MAP[scan]:-0}" != "1" ]]; then
  if [[ "${#scan_source_inputs[@]}" -eq 0 ]]; then
    printf 'First, tell lumber-hack whether there is an existing project to inspect.\n' >&2
    printf 'Enter "." for this folder, give another path, describe nearby source material, or leave blank for a greenfield project in this folder.\n' >&2
    source_path="$(ask "Current project/source")"
    if [[ -z "${source_path//[[:space:]]/}" ]]; then
      greenfield_without_scan=1
    else
      while IFS= read -r resolved_source_path; do
        [[ -n "$resolved_source_path" ]] && scan_source_inputs+=("$resolved_source_path")
      done < <(_source_hint_resolve_paths "scan" "$source_path")
      if [[ "${#scan_source_inputs[@]}" -eq 0 ]]; then
        printf 'No scan source was resolved; continuing as a greenfield project in this folder.\n' >&2
        greenfield_without_scan=1
      fi
    fi
  fi
  if [[ "$greenfield_without_scan" != "1" ]]; then
    printf 'Add optional local current-state sources for scan. Give a path or describe the source; leave blank when there are no more.\n' >&2
    while true; do
      source_path="$(ask "Additional scan source")"
      [[ -z "${source_path//[[:space:]]/}" ]] && break
      while IFS= read -r resolved_source_path; do
        [[ -n "$resolved_source_path" ]] && scan_source_inputs+=("$resolved_source_path")
      done < <(_source_hint_resolve_paths "scan" "$source_path")
    done
  fi
fi

if [[ "$run_is_interactive" == "1" && -z "${concept//[[:space:]]/}" && "${SKIP_MAP[assess]:-0}" != "1" ]]; then
  printf 'Now describe the concept, idea, or target outcome.\n' >&2
  while [[ -z "${concept//[[:space:]]/}" ]]; do
    concept="$(ask "Concept or idea")"
    if [[ -z "${concept//[[:space:]]/}" ]]; then
      printf 'A concept or idea is required before assessment can run.\n' >&2
    fi
  done
fi

if [[ -z "${concept//[[:space:]]/}" && "$run_is_interactive" != "1" && "${SKIP_MAP[assess]:-0}" != "1" && "$assessment_artifact_exists" != "1" ]]; then
  _error "run needs a concept for assessment in non-interactive mode. Pass one as an argument or run interactively."
fi

_acquire_project_command_lock "run"

scan_sources_json="$(if [[ "${#scan_source_inputs[@]}" -gt 0 ]]; then printf '%s\n' "${scan_source_inputs[@]}" | jq -Rcs 'split("\n") | map(select(length > 0))'; else printf '[]'; fi)"
spec_sources_json="$(if [[ "${#assess_source_inputs[@]}" -gt 0 ]]; then printf '%s\n' "${assess_source_inputs[@]}" | jq -Rcs 'split("\n") | map(select(length > 0))'; else printf '[]'; fi)"
LUMBERHACK_INVOCATION_JSON="$(jq -nc \
  --arg concept "$concept" \
  --argjson scan_sources "$scan_sources_json" \
  --argjson spec_sources "$spec_sources_json" \
  --argjson assume "$([[ "$assume_mode" == "1" ]] && printf true || printf false)" \
  '{schema_version:"1",concept:$concept,scan_sources:$scan_sources,spec_sources:$spec_sources,assume:$assume}')"
export LUMBERHACK_INVOCATION_JSON

if [[ -z "$run_selector" ]]; then
  _setup_run
  # The parent project lock owns lifecycle sequencing. Child stage commands
  # acquire the run lock themselves, so do not strand preallocated fresh runs.
  _release_run_lock
fi

if [[ -n "$run_selector" && "$internal_start_stage" == "scan" ]]; then
  scan_args=(--lumberhack-internal-target-run "$run_selector")
  for source_path in "${scan_source_inputs[@]}"; do
    scan_args+=(--from "$source_path")
  done
  _run_stage_start "scan"
  if ! _pipeline_stage_cmd "scan" "${scan_args[@]}"; then
    _error "Scan failed. See ${_PIPELINE_LAST_STAGE_LOG:-.lumber-hack/runs/${run_selector}/logs/scan.log}"
  fi
  _select_run "$run_selector"
  executed_steps+=("scan")
  _run_stage_finish "scan"
elif [[ -n "$run_selector" ]]; then
  _select_run "$run_selector"
else
  if [[ "$greenfield_without_scan" == "1" ]]; then
    _setup_greenfield_run "$concept"
    _outf '  Step 1: Scan\n'
    _outf '    Greenfield project context created (run %s)\n\n' "$RUN_ID"
    executed_steps+=("scan")
  elif _run_is_skipped scan; then
    _use_run latest
  else
    scan_args=(--lumberhack-internal-target-run "$RUN_ID")
    for source_path in "${scan_source_inputs[@]}"; do
      scan_args+=(--from "$source_path")
    done
    _run_stage_start "scan"
    if ! _pipeline_stage_cmd "scan" "${scan_args[@]}"; then
      _error "Scan failed. See ${_PIPELINE_LAST_STAGE_LOG:-.lumber-hack/runs/latest/logs/scan.log}"
    fi
    _use_latest_run
    executed_steps+=("scan")
    _run_stage_finish "scan"
  fi
fi

if _run_is_skipped scan || { [[ -n "$run_selector" ]] && [[ "$internal_start_stage" != "scan" ]]; }; then
  _run_require_skip_artifact scan
  skipped_steps+=("scan")
fi

if [[ -n "${concept//[[:space:]]/}" && -f "${RUN_DIR}/meta.json" ]]; then
  concept_meta_tmp="$(mktemp)"
  jq --arg concept "$concept" '.concept = $concept' "${RUN_DIR}/meta.json" > "$concept_meta_tmp" && mv "$concept_meta_tmp" "${RUN_DIR}/meta.json"
fi

reuse_recorded_spec_snapshot=0
if [[ -n "$internal_target_run" && -f "${RUN_DIR}/spec/source_context.md" && "$(_run_assess_source_material_status)" == "complete" ]]; then
  reuse_recorded_spec_snapshot=1
fi

if [[ "$reuse_recorded_spec_snapshot" != "1" && "${#assess_source_inputs[@]}" -gt 0 ]]; then
  _run_mark_assess_source_material_complete "${#assess_source_inputs[@]}"
elif [[ "$run_is_interactive" == "1" && "$(_run_assess_source_material_status)" != "complete" ]]; then
  _run_collect_assess_sources_interactive
fi

scan_sources_json="$(if [[ "${#scan_source_inputs[@]}" -gt 0 ]]; then printf '%s\n' "${scan_source_inputs[@]}" | jq -Rcs 'split("\n") | map(select(length > 0))'; else printf '[]'; fi)"
spec_sources_json="$(if [[ "${#assess_source_inputs[@]}" -gt 0 ]]; then printf '%s\n' "${assess_source_inputs[@]}" | jq -Rcs 'split("\n") | map(select(length > 0))'; else printf '[]'; fi)"
LUMBERHACK_INVOCATION_JSON="$(jq -nc \
  --arg concept "$concept" \
  --argjson scan_sources "$scan_sources_json" \
  --argjson spec_sources "$spec_sources_json" \
  --argjson assume "$([[ "$assume_mode" == "1" ]] && printf true || printf false)" \
  '{schema_version:"1",concept:$concept,scan_sources:$scan_sources,spec_sources:$spec_sources,assume:$assume}')"
_run_record_invocation_json "$RUN_DIR" "$LUMBERHACK_INVOCATION_JSON"

if _run_should_use_existing_stage assess; then
  _run_require_skip_artifact assess
  skipped_steps+=("assess")
  _outf '  Step 2: Assess\n'
  _outf '    SKIP assess: using existing development_plan.md\n\n'
else
  assess_args=(--run "$RUN_ID")
  [[ "$assume_mode" -eq 1 ]] && assess_args+=(--assume)
  if [[ "$assume_mode" -eq 0 && "$run_is_interactive" != "1" && -f "${RUN_DIR}/answers.json" ]] && ! _assessment_is_delegatable "${RUN_DIR}/development_plan.md"; then
    _run_apply_saved_assessment_answers
    assess_args+=(--answer)
  fi
  if [[ "$reuse_recorded_spec_snapshot" != "1" ]]; then
    for source_path in "${assess_source_inputs[@]}"; do
      assess_args+=(--from "$source_path")
    done
  fi
  [[ -n "$concept" ]] && assess_args+=("$concept")
  _run_stage_start "assess"
  if ! _pipeline_stage_cmd "assess" "${assess_args[@]}"; then
    if [[ ! -f "${RUN_DIR}/development_plan.md" ]]; then
      _error "assess failed. See ${_PIPELINE_LAST_STAGE_LOG:-.lumber-hack/runs/${RUN_ID}/logs/assess.log}"
    fi
    assess_stage_status=$(_assessment_status "${RUN_DIR}/development_plan.md")
    assess_stage_unanswered=$(_assessment_unanswered_count "${RUN_DIR}/development_plan.md")
    case "$assess_stage_status" in
      questions_generated|assessment_budget_reached|assessment_needs_decision)
        :
        ;;
      *)
        if [[ "$assess_stage_unanswered" -eq 0 ]]; then
          _error "assess failed. See ${_PIPELINE_LAST_STAGE_LOG:-.lumber-hack/runs/${RUN_ID}/logs/assess.log}"
        fi
        ;;
    esac
  fi
  _run_stage_finish "assess"
  executed_steps+=("assess")
fi

if _assessment_is_delegatable "${RUN_DIR}/development_plan.md"; then
  assessment_was_delegatable=1
fi

_run_answer_assessment_interactive

if [[ "$assessment_was_delegatable" -eq 0 ]] && _assessment_is_delegatable "${RUN_DIR}/development_plan.md"; then
  _outf '  Assessment complete: no blocking questions remain. Continuing to delegate.\n\n'
fi

if ! _assessment_is_delegatable "${RUN_DIR}/development_plan.md"; then
  unanswered=$(_assessment_unanswered_count "${RUN_DIR}/development_plan.md")
  assessment_status=$(_assessment_status "${RUN_DIR}/development_plan.md")
  if [[ "$assessment_status" == "assessment_budget_reached" ]]; then
    pipeline_status="assessment_budget_reached"
    _outf '  Assessment reached its interview budget. Review saved questions, then run: lumberhack resume %s\n\n' "$RUN_ID"
  elif [[ "$assessment_status" == "assessment_needs_decision" ]]; then
    pipeline_status="assessment_needs_decision"
    _outf '  Assessment needs review before downstream planning. Next: lumberhack resume %s\n\n' "$RUN_ID"
  elif [[ "$unanswered" -gt 0 ]]; then
    pipeline_status="assessment_needs_answers"
    _outf '  Assessment needs %s answer(s). Next: lumberhack resume\n\n' "$unanswered"
  else
    pipeline_status="assessment_not_ready"
    _outf '  Assessment is not validated yet. Next: lumberhack resume %s\n\n' "$RUN_ID"
  fi
fi

if [[ "$pipeline_status" == "assessment_needs_answers" || "$pipeline_status" == "assessment_budget_reached" || "$pipeline_status" == "assessment_not_ready" || "$pipeline_status" == "assessment_needs_decision" ]]; then
  skipped_steps+=("delegate" "slice" "ticket" "realign" "apply")
else
  if _run_should_use_existing_stage delegate; then
    _run_require_skip_artifact delegate
    skipped_steps+=("delegate")
    _outf '  SKIP delegate: using existing disciplines.json\n\n'
  else
    _pipeline_require_delegate_inputs
    _run_stage "delegate" --run "$RUN_ID"
    executed_steps+=("delegate")
  fi

  if _run_should_use_existing_stage slice; then
    _run_require_skip_artifact slice
    skipped_steps+=("slice")
    _outf '  SKIP slice: using existing slices.json and slice-flags.json\n\n'
  else
    _pipeline_require_slice_inputs
    discipline_index=0
    discipline_total=$(jq 'length' "${RUN_DIR}/disciplines.json")
    while IFS= read -r discipline; do
      [[ -z "$discipline" ]] && continue
      discipline_index=$((discipline_index + 1))
      if [[ -n "$run_selector" ]] && _run_discipline_has_slices "$discipline"; then
        _outf '  Slice loop skip: discipline %s/%s: %s already has slice coverage\n' "$discipline_index" "$discipline_total" "$discipline"
        continue
      fi
      _verbose_logf 'Slice loop start: discipline %s/%s: %s' "$discipline_index" "$discipline_total" "$discipline"
      _run_stage "slice" --run "$RUN_ID" --discipline "$discipline"
      _verbose_logf 'Slice loop finish: discipline %s/%s: %s' "$discipline_index" "$discipline_total" "$discipline"
    done < <(_jq_text '.[] | .discipline' "${RUN_DIR}/disciplines.json")
    executed_steps+=("slice")
  fi

  if _run_should_use_existing_stage ticket; then
    _run_require_skip_artifact ticket
    skipped_steps+=("ticket")
    _outf '  SKIP ticket: using existing unapproved_tickets.json and ticket flags\n\n'
  else
    _pipeline_require_ticket_inputs
    slice_index=0
    slice_total=$(jq 'length' "${RUN_DIR}/slices.json")
    _outf '  Ticket stage: %s slice(s) will be converted into draft tickets.\n' "$slice_total"
    while IFS= read -r slice_json; do
      [[ -z "$slice_json" ]] && continue
      slice_index=$((slice_index + 1))
      discipline=$(printf '%s' "$slice_json" | _jq_text '.discipline')
      slice_name=$(printf '%s' "$slice_json" | _jq_text '.slice')
      if [[ -n "$run_selector" ]] && _run_slice_has_ticket "$discipline" "$slice_name"; then
        _outf '  Ticket loop skip: slice %s/%s: %s / %s already has draft ticket coverage\n' "$slice_index" "$slice_total" "$discipline" "$slice_name"
        continue
      fi
      _verbose_logf 'Ticket loop start: slice %s/%s: %s / %s' "$slice_index" "$slice_total" "$discipline" "$slice_name"
      _run_stage "ticket" --run "$RUN_ID" --discipline "$discipline" --slice "$slice_name"
      _verbose_logf 'Ticket loop finish: slice %s/%s: %s / %s' "$slice_index" "$slice_total" "$discipline" "$slice_name"
    done < <(jq -c '.[]' "${RUN_DIR}/slices.json")
    executed_steps+=("ticket")
  fi

  if _run_should_use_existing_stage realign; then
    _run_require_skip_artifact realign
    skipped_steps+=("realign")
    _outf '  SKIP realign: using existing tickets.json\n\n'
  else
    _pipeline_require_realign_inputs
    _run_stage "realign" --run "$RUN_ID"
    executed_steps+=("realign")
    if [[ -f "${RUN_DIR}/realign-flags.json" && "$(jq 'length' "${RUN_DIR}/realign-flags.json")" -gt 0 ]]; then
      _outf '  WARNING: Realign produced warnings: %s/realign-flags.md\n\n' "$RUN_DIR"
    fi
  fi

  if _run_should_use_existing_stage apply; then
    skipped_steps+=("apply")
    _outf '  SKIP apply: adapter import already completed\n\n'
  else
    _pipeline_require_apply_inputs
    _run_stage "apply" --run "$RUN_ID"
    executed_steps+=("apply")
  fi
fi

if [[ "$pipeline_status" == "pipeline_complete" && -f "${RUN_DIR}/meta.json" ]]; then
  if [[ "$(_run_retry_classify_apply "$RUN_DIR")" == "completed" ]]; then
    _run_retry_reconcile_completed_apply_metadata "$RUN_DIR" || \
      _error "Validated apply completion could not be reconciled into ${RUN_DIR}/meta.json"
  fi
  pipeline_meta_tmp="$(mktemp)"
  jq --arg completed_at "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
    '.status = "pipeline_complete" | .completed_at = $completed_at' \
    "${RUN_DIR}/meta.json" > "$pipeline_meta_tmp" && mv "$pipeline_meta_tmp" "${RUN_DIR}/meta.json"
fi

development_plan_file=$(_pipeline_json_file_value "${RUN_DIR}/development_plan.md")
delivery_target_file=$(_pipeline_json_file_value "${RUN_DIR}/delivery-target.json")
disciplines_file=$(_pipeline_json_file_value "${RUN_DIR}/disciplines.json")
slices_file=$(_pipeline_json_file_value "${RUN_DIR}/slices.json")
slice_flags_json_file=$(_pipeline_json_file_value "${RUN_DIR}/slice-flags.json")
slice_flags_file=$(_pipeline_json_file_value "${RUN_DIR}/slice-flags.md")
draft_tickets_file=$(_pipeline_json_file_value "${RUN_DIR}/unapproved_tickets.json")
tickets_file=$(_pipeline_json_file_value "${RUN_DIR}/tickets.json")
ticket_flags_json_file=$(_pipeline_json_file_value "${RUN_DIR}/ticket-flags.json")
ticket_flags_file=$(_pipeline_json_file_value "${RUN_DIR}/ticket-flags.md")
realign_flags_json_file=$(_pipeline_json_file_value "${RUN_DIR}/realign-flags.json")
realign_flags_file=$(_pipeline_json_file_value "${RUN_DIR}/realign-flags.md")
execution_memory_file=$(_pipeline_json_file_value "${RUN_DIR}/execution_memory.md")
executed_steps_json=$(_json_array "${executed_steps[@]+"${executed_steps[@]}"}")
skipped_steps_json=$(_json_array "${skipped_steps[@]+"${skipped_steps[@]}"}")
next_steps=$(_pipeline_next_steps "$pipeline_status" "$RUN_DIR")

if [[ "$json" == "1" ]]; then
  jq -n \
    --arg run_id "$RUN_ID" \
    --arg concept "$concept" \
    --arg run_dir "$RUN_DIR" \
    --arg status "$pipeline_status" \
    --arg project_context "$(_get_run_file "project_context.md")" \
    --arg meta "$(_get_run_file "meta.json")" \
    --arg next_steps "$next_steps" \
    --argjson executed_steps "$executed_steps_json" \
    --argjson skipped_steps "$skipped_steps_json" \
    --argjson development_plan "$development_plan_file" \
    --argjson delivery_target "$delivery_target_file" \
    --argjson disciplines "$disciplines_file" \
    --argjson slices "$slices_file" \
    --argjson slice_flags_json "$slice_flags_json_file" \
    --argjson slice_flags "$slice_flags_file" \
    --argjson unapproved_tickets "$draft_tickets_file" \
    --argjson tickets "$tickets_file" \
    --argjson ticket_flags_json "$ticket_flags_json_file" \
    --argjson ticket_flags "$ticket_flags_file" \
    --argjson realign_flags_json "$realign_flags_json_file" \
    --argjson realign_flags "$realign_flags_file" \
    --argjson execution_memory "$execution_memory_file" \
    '{
      run_id: $run_id,
      concept: $concept,
      run_dir: $run_dir,
      status: $status,
      executed_steps: $executed_steps,
      skipped_steps: $skipped_steps,
      files: {
        project_context: $project_context,
        development_plan: $development_plan,
        delivery_target: $delivery_target,
        disciplines: $disciplines,
        slices: $slices,
        slice_flags_json: $slice_flags_json,
        slice_flags: $slice_flags,
        unapproved_tickets: $unapproved_tickets,
        tickets: $tickets,
        ticket_flags_json: $ticket_flags_json,
        ticket_flags: $ticket_flags,
        realign_flags_json: $realign_flags_json,
        realign_flags: $realign_flags,
        execution_memory: $execution_memory,
        meta: $meta
      },
      next_steps: $next_steps
    }'
else
  print_section "Pipeline complete"
  _outf '  Run ID: %s\n' "$RUN_ID"
  _outf '  Run directory: %s\n' "$RUN_DIR"
  _outf '  Status: %s\n\n' "$pipeline_status"
  _outf '  Executed: %s\n' "${executed_steps[*]:-none}"
  _outf '  Skipped: %s\n\n' "${skipped_steps[*]:-none}"
  _outf '  Next: %s\n\n' "$next_steps"
fi

exit 0
