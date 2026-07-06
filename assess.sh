#!/usr/bin/env bash
# assess.sh — Step 2: Readiness-based assessment interview
#
# Usage:
#   lumberhack assess [concept]
#   lumberhack assess --from <path> [--from <path>] [concept]
#   lumberhack assess --answer
#   lumberhack assess --assume
#
# Aliases: size, eval
#
# Options:
#   --from <path>      Use a file or folder as future-state/spec source material; repeat for multiple sources
#   --form <path>      Alias for --from
#   --answer           Provide answers (applies answers.json, then prompts for anything still unanswered)
#   --assume           Have a coding agent answer unanswered questions automatically
#   --run <id|latest>  Use a specific run instead of the latest run
#
# Options (Output):
#   --json             Output in JSON format
#   --quiet|-q         Suppress human-readable output
#   --help|-h          Show assess usage help and exit
#
# ── Setup ─────────────────────────────────────────────────────────────────────
set -euo pipefail

source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/funcs/helpers.sh"

# ── Parse flags ───────────────────────────────────────────────────────────────
answer_mode=""
assume_mode=""
run_selector=""
json=0
quiet=0
concept=""
future_source_inputs=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h) _show_help "${BASH_SOURCE[0]}"; exit 0 ;;
    --answer)
      answer_mode=1
      shift ;;
    --assume)
      assume_mode=1
      shift ;;
    --from|--form)
      [[ $# -ge 2 && "${2:-}" != --* ]] || _error "Missing value for $1"
      future_source_inputs+=("$2")
      shift 2 ;;
    --force)
      _error "unknown option for assess: $1" ;;
    --quiet|-q)
      quiet=1
      shift ;;
    --json)
      json=1
      shift ;;
    -j)
      _error "unknown option for assess: $1" ;;
    --run)
      [[ $# -lt 2 ]] && _error "--run requires a value (latest or 3-digit run ID)"
      run_selector="$2"
      shift 2 ;;
    -*)
      _error "unknown option for assess: $1" ;;
    *)
      if [[ -n "$concept" ]]; then
        concept+=" $1"
      else
        concept="$1"
      fi
      shift ;;
  esac
done

_setup
_configure_output_mode "$quiet" "$json"
_acquire_project_command_lock "assess"

# ── Resolve target run ────────────────────────────────────────────────────────
_use_run "${run_selector:-latest}"
_pipeline_require_assess_inputs
if [[ -z "$concept" && -f "${RUN_DIR}/meta.json" ]]; then
  concept=$(_jq_text '.concept // empty' "${RUN_DIR}/meta.json" 2>/dev/null || true)
fi

development_plan_file="${RUN_DIR}/development_plan.md"
answers_file="${RUN_DIR}/answers.json"
assessment_round_budget="${LUMBERHACK_ASSESS_MAX_ROUNDS:-8}"
future_source_abs=()
future_sources_json="[]"
future_sources_prepared=0

if [[ ! "$assessment_round_budget" =~ ^[0-9]+$ || "$assessment_round_budget" -le 0 ]]; then
  _error "LUMBERHACK_ASSESS_MAX_ROUNDS must be a positive integer"
fi

for source_path in "${future_source_inputs[@]}"; do
  _scan_require_readable_source "$source_path"
  future_source_abs+=("$(_scan_absolute_source_path "$source_path")")
done
if [[ "${#future_source_abs[@]}" -gt 0 ]]; then
  future_sources_json="$(printf '%s\n' "${future_source_abs[@]}" | jq -Rcs 'split("\n") | map(select(length > 0))')"
fi

IFS=$'\t' read -r iteration status questions_total questions_answered \
  <<< "$(_read_assessment_state "$development_plan_file")"

if [[ -n "$answer_mode" && -n "$assume_mode" ]]; then
  _error "--answer and --assume cannot be used together"
fi

prepare_future_sources_once() {
  if [[ "$future_sources_prepared" == "0" ]]; then
    _prepare_assessment_source_context "$RUN_DIR" "$future_sources_json"
    future_sources_prepared=1
  fi
}

prepare_round_research_context() {
  _prepare_assessment_research_context "$RUN_DIR" "$concept" "$iteration" "$assessment_round_budget"
}

run_assess_generation() {
  print_section "Generating assessment (interview round $iteration)"

  prepare_future_sources_once
  prepare_round_research_context

  user_prompt=$(_build_assess_generation_prompt "$RUN_DIR" "$development_plan_file" "$iteration" "$concept")
  task_dir="$(_agent_task_next_dir "$RUN_DIR" "assess-generation")"
  request_file="${task_dir}/request.json"
  output_file="${task_dir}/output.md"
  prompt_file="${task_dir}/prompt.md"
  response_file="${task_dir}/response.txt"
  mkdir -p "$task_dir"
  jq -n \
    --arg task "assess_generation" \
    --arg run_id "$RUN_ID" \
    --arg run_dir "$RUN_DIR" \
    --arg project_context_file "${RUN_DIR}/project_context.md" \
    --arg development_plan_file "$development_plan_file" \
    --arg source_context_file "${RUN_DIR}/spec/source_context.md" \
    --arg research_context_file "${RUN_DIR}/spec/research_context.md" \
    --arg concept "$concept" \
    --arg iteration "$iteration" \
    --arg round_budget "$assessment_round_budget" \
    --arg prompt_context "$user_prompt" \
    --arg output_file "$output_file" '{
      task: $task,
      run_id: $run_id,
      run_dir: $run_dir,
      project_context_file: $project_context_file,
      development_plan_file: $development_plan_file,
      source_context_file: $source_context_file,
      research_context_file: $research_context_file,
      concept: $concept,
      iteration: ($iteration | tonumber),
      round_budget: ($round_budget | tonumber),
      prompt_context: $prompt_context,
      output_file: $output_file
    }' > "$request_file"

  if _spinner_enabled; then
    _spinner_run "Analyzing project..." _agent_task_run_text "assess_generation" "prompts/commands/ASSESS.md" "$request_file" "$output_file" "$PROJECT_ROOT" "$(_pipeline_stage_timeout_seconds assess)" "assess" "$prompt_file" "$response_file" ||
      _error "Assessment coding-agent task failed"
  else
    _agent_task_run_text "assess_generation" "prompts/commands/ASSESS.md" "$request_file" "$output_file" "$PROJECT_ROOT" "$(_pipeline_stage_timeout_seconds assess)" "assess" "$prompt_file" "$response_file"
  fi
  agent_response="$(cat "$output_file")"

  IFS=$'\t' read -r status new_questions <<< "$(_write_initial_assessment "$development_plan_file" "$RUN_ID" "$iteration" "$assessment_round_budget" "$agent_response" "${RUN_DIR}/project_context.md" "$concept")"

  tmp=$(mktemp)
  jq --arg iteration "$iteration" --arg status "$status" \
    --arg concept "$concept" \
    '.iteration = ($iteration | tonumber) | .status = $status | .concept = $concept' \
    "${RUN_DIR}/meta.json" > "$tmp" && mv "$tmp" "${RUN_DIR}/meta.json"
  _write_assessment_spec_bundle "$RUN_DIR"
  _delivery_target_sync_for_assessment "$RUN_DIR"
  _write_execution_memory "$RUN_DIR"
}

run_assess_answer_cycle() {
  local answer_strategy="${1:-manual}"
  local answer=""
  local new_answers_count=0
  local next_iteration=0
  local followup_questions=0
  local determined_status="validated"
  local current_iteration="$iteration"
  local prompt=""
  local question_line=""
  local question_lines=()
  local question_num=""
  local question_text=""
  local question_why=""
  local question_recommended=""
  local question_scope=""

  _require_run_file "development_plan.md" "lumberhack assess --run ${RUN_ID}" > /dev/null
  print_section "Processing answers (interview round $iteration)"
  prepare_future_sources_once

  if [[ "$answer_strategy" == "assume" ]]; then
    prepare_round_research_context
    if _spinner_enabled; then
      new_answers_count=$(_spinner_run "Assuming answers..." _assume_answers_with_coding_agent "$RUN_DIR" "$development_plan_file" "$answers_file") ||
        _error "Assessment answer assumption failed"
    else
      _outf '  Generating assumed answers with coding agent\n' >&2
      new_answers_count=$(_assume_answers_with_coding_agent "$RUN_DIR" "$development_plan_file" "$answers_file")
    fi
  else
    if [[ -f "$answers_file" ]]; then
      _outf '  Reading answers from answers.json\n' >&2
      new_answers_count=$(_apply_answers_from_json "$development_plan_file" "$answers_file")
    fi

    if [[ "$(_assessment_unanswered_count "$development_plan_file")" -gt 0 ]]; then
      if [[ -t 0 ]]; then
        mapfile -t question_lines < <(_list_unanswered_questions "$development_plan_file")
        _outf '  Answer each question, press Enter to use the displayed default, or type /skip.\n' >&2
        _outf '  Progress is saved after each answer.\n\n' >&2
        for question_line in "${question_lines[@]}"; do
          IFS=$'\t' read -r question_num question_text question_why question_recommended question_scope <<< "$question_line"
          [[ -z "$question_num" || -z "$question_text" ]] && continue
          _outf '  Q%s\n' "$question_num" >&2
          _outf '    %s\n' "$question_text" >&2
          if [[ -n "$question_scope" ]]; then
            _outf '    Answer guidance: %s\n' "$(_assessment_question_scope_guidance "$question_scope")" >&2
          fi
          if [[ -n "$question_why" ]]; then
            _outf '    Why: %s\n' "$question_why" >&2
          fi
          prompt="Q${question_num}: ${question_text}"
          if [[ -n "$question_recommended" ]]; then
            prompt+=" [Recommended default: ${question_recommended}]"
          fi
          answer=$(ask "$prompt")
          case "${answer,,}" in
            skip|/skip)
              _skip_question "$development_plan_file" "$question_num" "Skipped by user during assessment interview."
              new_answers_count=$((new_answers_count + 1))
              _outf '  Q%s skipped. You can revisit it later by editing %s.\n\n' "$question_num" "$development_plan_file" >&2
              continue
              ;;
          esac
          if [[ -z "${answer//[[:space:]]/}" && -n "$question_recommended" ]]; then
            answer="Assumed default: ${question_recommended}"
          fi
          _apply_answer_to_question "$development_plan_file" "$question_num" "$answer"
          new_answers_count=$((new_answers_count + 1))
          _outf '\n' >&2
        done
      else
        questions_total=$(_question_total "$development_plan_file")
        questions_answered=$(_answered_total "$development_plan_file")
        _sync_assessment_metadata "$development_plan_file" "$iteration" "$assessment_round_budget" "$status" "$questions_total" "$questions_answered"
        _write_assessment_spec_bundle "$RUN_DIR"
        _delivery_target_sync_for_assessment "$RUN_DIR"
        _write_execution_memory "$RUN_DIR"
        printf 'Hint: run lumberhack resume in an interactive terminal, add the remaining answers to answers.json, or use --assume to let the coding agent apply recommended defaults\n' >&2
        _error "Cannot continue assessment: unanswered questions remain"
      fi
    fi
  fi

  questions_total=$(_question_total "$development_plan_file")
  questions_answered=$(_answered_total "$development_plan_file")
  _sync_assessment_metadata "$development_plan_file" "$iteration" "$assessment_round_budget" "$status" "$questions_total" "$questions_answered"

  next_iteration=$((iteration + 1))
  prepare_round_research_context
  user_prompt=$(_build_assess_validation_prompt "$RUN_DIR" "$development_plan_file" "$answers_file" "$iteration" "$assessment_round_budget")
  task_dir="$(_agent_task_next_dir "$RUN_DIR" "assess-validation")"
  request_file="${task_dir}/request.json"
  output_file="${task_dir}/output.md"
  prompt_file="${task_dir}/prompt.md"
  response_file="${task_dir}/response.txt"
  mkdir -p "$task_dir"
  jq -n \
    --arg task "assess_validation" \
    --arg run_id "$RUN_ID" \
    --arg run_dir "$RUN_DIR" \
    --arg project_context_file "${RUN_DIR}/project_context.md" \
    --arg development_plan_file "$development_plan_file" \
    --arg answers_file "$answers_file" \
    --arg source_context_file "${RUN_DIR}/spec/source_context.md" \
    --arg research_context_file "${RUN_DIR}/spec/research_context.md" \
    --arg concept "$concept" \
    --arg iteration "$iteration" \
    --arg round_budget "$assessment_round_budget" \
    --arg prompt_context "$user_prompt" \
    --arg output_file "$output_file" '{
      task: $task,
      run_id: $run_id,
      run_dir: $run_dir,
      project_context_file: $project_context_file,
      development_plan_file: $development_plan_file,
      answers_file: $answers_file,
      source_context_file: $source_context_file,
      research_context_file: $research_context_file,
      concept: $concept,
      iteration: ($iteration | tonumber),
      round_budget: ($round_budget | tonumber),
      prompt_context: $prompt_context,
      output_file: $output_file
    }' > "$request_file"

  if _spinner_enabled; then
    _spinner_run "Validating understanding..." _agent_task_run_text "assess_validation" "prompts/commands/ASSESS.md" "$request_file" "$output_file" "$PROJECT_ROOT" "$(_pipeline_stage_timeout_seconds assess)" "assess" "$prompt_file" "$response_file" ||
      _error "Assessment validation task failed"
  else
    _agent_task_run_text "assess_validation" "prompts/commands/ASSESS.md" "$request_file" "$output_file" "$PROJECT_ROOT" "$(_pipeline_stage_timeout_seconds assess)" "assess" "$prompt_file" "$response_file"
  fi
  agent_response="$(cat "$output_file")"

  filtered_followup_questions=$(_assessment_filtered_question_blocks "$agent_response" "${RUN_DIR}/project_context.md")
  followup_questions=$(printf '%s\n' "$filtered_followup_questions" | grep -c . || true)
  determined_status="validated"
  current_iteration="$iteration"

  if ! _assessment_response_is_validated "$agent_response"; then
    if [[ "$followup_questions" -gt 0 ]]; then
      if [[ "$next_iteration" -le "$assessment_round_budget" ]]; then
        _append_followup_questions "$development_plan_file" "$next_iteration" "$agent_response" "$questions_total" "${RUN_DIR}/project_context.md"
        determined_status="questions_generated"
        current_iteration="$next_iteration"
      else
        _append_followup_questions "$development_plan_file" "$iteration" "$agent_response" "$questions_total" "${RUN_DIR}/project_context.md" "Open Questions (Assessment Budget Reached)"
        determined_status="assessment_budget_reached"
        current_iteration="$iteration"
      fi
    else
      determined_status="assessment_needs_decision"
    fi
  fi

  _append_iteration_review "$development_plan_file" "$iteration" "$assessment_round_budget" "$determined_status" "$new_answers_count" "$followup_questions"

  questions_total=$(_question_total "$development_plan_file")
  questions_answered=$(_answered_total "$development_plan_file")
  _sync_assessment_metadata "$development_plan_file" "$current_iteration" "$assessment_round_budget" "$determined_status" "$questions_total" "$questions_answered"

  tmp=$(mktemp)
  jq --arg iteration "$current_iteration" --arg status "$determined_status" \
    '.iteration = ($iteration | tonumber) | .status = $status' \
    "${RUN_DIR}/meta.json" > "$tmp" && mv "$tmp" "${RUN_DIR}/meta.json"
  _write_assessment_spec_bundle "$RUN_DIR"
  _delivery_target_sync_for_assessment "$RUN_DIR"
  _write_execution_memory "$RUN_DIR"

  iteration="$current_iteration"
  status="$determined_status"
}

if [[ -n "$assume_mode" ]]; then
  while true; do
    IFS=$'\t' read -r iteration status questions_total questions_answered \
      <<< "$(_read_assessment_state "$development_plan_file")"

    if [[ ! -f "$development_plan_file" ]]; then
      run_assess_generation
    fi

    if _assessment_is_delegatable "$development_plan_file"; then
      break
    fi

    unanswered=$(_assessment_unanswered_count "$development_plan_file")
    if [[ "$unanswered" -le 0 ]]; then
      break
    fi

    run_assess_answer_cycle "assume"

    if _assessment_is_delegatable "$development_plan_file"; then
      break
    fi

    if [[ "$status" == "assessment_budget_reached" ]]; then
      break
    fi
  done
elif [[ -n "$answer_mode" ]]; then
  run_assess_answer_cycle "manual"
else
  run_assess_generation
fi

# ── Report status ─────────────────────────────────────────────────────────────
unanswered=0
if [[ -f "$development_plan_file" ]]; then
  unanswered=$(_assessment_unanswered_count "$development_plan_file")
fi

if [[ "$json" == "1" ]]; then
  if _assessment_is_delegatable "$development_plan_file"; then
    next_action="proceed to delegate"
  elif [[ "$status" == "assessment_budget_reached" ]]; then
    next_action="answer saved questions or raise LUMBERHACK_ASSESS_MAX_ROUNDS"
  elif [[ "$status" == "assessment_needs_decision" ]]; then
    next_action="review development_plan.md and rerun assessment"
  else
    next_action="continue interactively or use --assume"
  fi

  cat <<EOF
{
  "run_id": "$RUN_ID",
  "iteration": $iteration,
  "round_budget": $assessment_round_budget,
  "status": "$status",
  "questions_unanswered": $unanswered,
  "development_plan_file": "$development_plan_file",
  "spec_file": "${RUN_DIR}/spec/spec.md",
  "spec_dir": "${RUN_DIR}/spec",
  "delivery_target_file": "${RUN_DIR}/delivery-target.json",
  "execution_memory_file": "${RUN_DIR}/execution_memory.md",
  "next_action": "$next_action"
}
EOF
else
  print_section "Assessment: $status"
  _outf '  Run ID: %s\n' "$RUN_ID"
  _outf '  Interview round: %s\n' "$iteration"
  _outf '  Status: %s\n' "$status"

  if [[ "$status" == "validated" ]]; then
    _outf '\n  Assessment is ready for delegation.\n'
    _outf '  Next: lumberhack delegate --run %s\n\n' "$RUN_ID"
  elif [[ "$status" == "assessment_budget_reached" ]]; then
    _outf '\n  Assessment reached its interview budget before validation.\n'
    _outf '  Configured budget: %s round(s)\n' "$assessment_round_budget"
    _outf '  Questions remaining: %s\n' "$unanswered"
    _outf '\n  Next steps:\n'
    _outf '    lumberhack resume                      # Resume guided answering if interactive\n'
    _outf '    lumberhack assess --answer --run %s    # Direct stage command\n' "$RUN_ID"
    _outf '    Increase LUMBERHACK_ASSESS_MAX_ROUNDS in .lumber-hack/config.env if more automatic interview rounds are needed.\n'
  elif [[ "$status" == "assessment_needs_decision" ]]; then
    _outf '\n  Assessment did not validate and did not return parseable follow-up questions.\n'
    _outf '  Review %s and rerun assessment after correcting the context or answers.\n' "$development_plan_file"
  else
    _outf '\n  Questions remaining: %s\n' "$unanswered"
    _outf '\n  Next steps:\n'
    _outf '    lumberhack resume                      # Resume guided answering if interactive\n'
    _outf '    lumberhack resume --assume             # Let a coding agent answer\n'
    _outf '    lumberhack assess --answer --run %s    # Direct stage command\n' "$RUN_ID"
  fi

  _outf '  Development plan: %s\n' "$development_plan_file"
  if [[ -f "${RUN_DIR}/delivery-target.json" ]]; then
    _outf '  Delivery target: %s\n' "${RUN_DIR}/delivery-target.json"
  fi
  _outf '  Spec bundle: %s/spec\n' "$RUN_DIR"
fi

if _assessment_is_delegatable "$development_plan_file"; then
  exit 0
fi

exit 1
