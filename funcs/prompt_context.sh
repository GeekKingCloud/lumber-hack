#!/usr/bin/env bash
# prompt_context.sh — prompt assembly helpers for lumberhack
#
# Prompt text lives in prompts/. These helpers add run-specific context,
# execution memory, and retry feedback without embedding long prompt bodies in
# shell code.

if [[ -n "${_PROMPT_CONTEXT_SH_LOADED:-}" ]]; then
  return 0
fi
_PROMPT_CONTEXT_SH_LOADED=1

_prompt_excerpt() {
  local file="$1"
  local max_lines="${2:-0}"
  local skip_lines="${3:-0}"

  [[ -f "$file" ]] || return 0

  awk -v max="$max_lines" -v skip="$skip_lines" '
    NR <= skip { next }
    {
      print
      count++
      if (max > 0 && count >= max) {
        exit
      }
    }
  ' "$file"
}

_prompt_execution_memory_section() {
  local run_dir="$1"
  local max_lines="${2:-140}"
  local heading="${3:-# Execution Memory}"
  local memory_file="${run_dir}/execution_memory.md"

  _ensure_execution_memory "$run_dir"
  [[ -f "$memory_file" ]] || return 0

  printf '%s\n\n%s\n\n' "$heading" "$(_prompt_excerpt "$memory_file" "$max_lines" 2)"
}

# Assessment prompts preserve the full interview state so the model can ask the
# remaining material questions or validate the plan without re-litigating settled
# answers.
_build_assess_generation_prompt() {
  local run_dir="$1"
  local development_plan_file="$2"
  local iteration="$3"
  local concept="${4:-}"

  {
    [[ -f "${run_dir}/project_context.md" ]] && printf '# Project Context\n\n%s\n\n' "$(_prompt_excerpt "${run_dir}/project_context.md")"
    [[ -f "$development_plan_file" ]] && printf '# Current Development Plan\n\n%s\n\n' "$(_prompt_excerpt "$development_plan_file")"
    if [[ -n "${concept//[[:space:]]/}" ]]; then
      printf '# Requested Future State\n\n%s\n\n' "$concept"
    fi
    printf '# Downstream Planning Goal\n\n'
    printf 'Collect only the decisions that will materially improve later discipline delegation, slicing, and ticket writing.\n'
    printf 'Prefer questions that change runtime choice, media/integration seams, the first runnable user path, output behavior, or explicit non-goals.\n'
    printf 'Ask all materially useful questions needed for a solid plan, but include a recommended default for every question so users can skip and proceed with assumptions.\n'
    printf 'Avoid generic timeline, staffing, scalability, CI/CD, or governance questions unless the user context makes them clearly important.\n\n'
    if [[ "$iteration" -gt 1 ]]; then
      printf '# Follow-up Questions\n'
      printf 'Based on previous answers, ask only the remaining material follow-up questions or validate.\n'
    fi
  }
}

_build_assess_agent_prompt() {
  local run_dir="$1"
  local development_plan_file="$2"
  local iteration="$3"
  local concept="${4:-}"

  {
    _coding_agent_prompt_header "assess"
    cat "$LUMBERHACK_DIR/prompts/agent/ASSESS.md"
    printf '\n## Assessment Context\n\n'
    _build_assess_generation_prompt "$run_dir" "$development_plan_file" "$iteration" "$concept"
    printf '\n## Output Contract\n\n'
    printf 'Return only the assessment markdown described above.\n'
    printf 'Do not include markdown fences or commentary outside the assessment.\n'
  }
}

_build_scan_agent_prompt() {
  local source_path="${1:-}"

  {
    _coding_agent_prompt_header "scan"
    cat "$LUMBERHACK_DIR/prompts/agent/SCAN.md"
    printf '\n## Scan Scope\n\n'
    if [[ -n "$source_path" ]]; then
      printf 'Read and understand this context source, then distill it into current-state scan findings: `%s`.\n' "$source_path"
      printf 'The source may be a file or folder from another tool. Summarize it thoughtfully; do not copy it blindly.\n'
      printf 'If the source is a `project-context/` bundle, treat `analysis.md` as the canonical source and `metadata.json` as supporting derived context that may be stale.\n'
    else
      printf 'Inspect the current repository state only.\n'
    fi
    printf 'Do not infer or plan the future product concept; that belongs to assessment.\n\n'
    printf '## Output Contract\n\n'
    printf 'Write the complete canonical `project_context.md` markdown file.\n'
    printf 'Do not use code fences or add text outside the markdown file.\n'
  }
}

_build_assess_validation_prompt() {
  local run_dir="$1"
  local development_plan_file="$2"
  local answers_file="$3"
  local iteration="$4"
  local max_iterations="$5"

  {
    [[ -f "${run_dir}/project_context.md" ]] && printf '# Project Context\n\n%s\n\n' "$(_prompt_excerpt "${run_dir}/project_context.md")"
    [[ -f "$development_plan_file" ]] && printf '# Current Development Plan\n\n%s\n\n' "$(_prompt_excerpt "$development_plan_file")"
    [[ -f "$answers_file" ]] && printf '# New Answers from Agent\n\n%s\n\n' "$(_prompt_excerpt "$answers_file")"
    printf '# Downstream Planning Goal\n\n'
    printf 'Validate whether the remaining unknowns would still materially change discipline selection, slice ordering, dependencies, implementation boundaries, or the first runnable user path.\n'
    printf 'If questions remain, ask all material ones in this iteration and include a recommended default for each.\n'
    printf 'Do not ask generic timeline, staffing, scalability, CI/CD, or process questions unless they are explicitly in scope.\n\n'
    printf '# Instructions\n'
    printf 'You are on iteration %s/%s. ' "$iteration" "$max_iterations"
    if [[ "$iteration" -eq "$max_iterations" ]]; then
      printf 'This is the FINAL iteration. Ask only final critical questions that would still materially change the queue. If clear enough for task breakdown, respond with VALIDATED.\n'
    else
      printf 'Based on new answers, either: (1) respond VALIDATED if clear enough for breakdown, OR (2) ask only the remaining high-leverage follow-up questions.\n'
    fi
  }
}

_build_assess_validation_agent_prompt() {
  local run_dir="$1"
  local development_plan_file="$2"
  local answers_file="$3"
  local iteration="$4"
  local max_iterations="$5"

  {
    _coding_agent_prompt_header "assess"
    cat "$LUMBERHACK_DIR/prompts/agent/ASSESS.md"
    printf '\n## Assessment Validation Context\n\n'
    _build_assess_validation_prompt "$run_dir" "$development_plan_file" "$answers_file" "$iteration" "$max_iterations"
    printf '\n## Output Contract\n\n'
    printf 'Return only VALIDATED or the remaining material follow-up questions in the required assessment markdown format.\n'
    printf 'Do not include markdown fences or commentary outside the assessment.\n'
  }
}

_build_assess_assume_prompt() {
  local run_dir="$1"
  local development_plan_file="$2"

  {
    _coding_agent_prompt_header "assess_assume"
    printf 'Answer the currently unanswered assessment questions for Lumberhack.\n\n'
    printf 'Requirements:\n'
    printf -- '- Read the project context and current development plan.\n'
    printf -- '- Answer EVERY currently unanswered question.\n'
    printf -- '- Prefer the recommended default when it fits the explicit project context.\n'
    printf -- '- Keep answers decisive, MVP-first, and narrow enough to help downstream delegation, slicing, and ticket writing.\n'
    printf -- '- Do not invent backend, CI/CD, scaling, or enterprise requirements unless the project context clearly requires them.\n'
    printf -- '- Do not ask new questions.\n'
    printf -- '- Do not include commentary, markdown fences, or explanations outside the JSON object.\n'
    printf -- '- Return ONLY a JSON object in this shape: {"answers":{"1":"...","2":"..."}}\n\n'
    [[ -f "${run_dir}/project_context.md" ]] && printf '## Project Context\n\n%s\n\n' "$(_prompt_excerpt "${run_dir}/project_context.md" 180)"
    [[ -f "$development_plan_file" ]] && printf '## Current Development Plan\n\n%s\n\n' "$(_prompt_excerpt "$development_plan_file" 220)"
    printf '## Unanswered Questions\n\n'
    while IFS=$'\t' read -r question_num question_text question_why question_recommended question_scope; do
      [[ -z "$question_num" || -z "$question_text" ]] && continue
      printf '### Q%s\n' "$question_num"
      printf '**Question**: %s\n' "$question_text"
      [[ -n "$question_why" ]] && printf '**Why This Matters**: %s\n' "$question_why"
      [[ -n "$question_recommended" ]] && printf '**Recommended Default**: %s\n' "$question_recommended"
      [[ -n "$question_scope" ]] && printf '**Scope Impact**: %s\n' "$question_scope"
      printf '\n'
    done < <(_list_unanswered_questions "$development_plan_file")
  }
}

_build_delegate_user_prompt() {
  local run_dir="$1"
  local retry_feedback="${2:-}"

  {
    [[ -f "${run_dir}/project_context.md" ]] && printf '# Project Context\n\n%s\n\n' "$(_prompt_excerpt "${run_dir}/project_context.md")"
    [[ -f "${run_dir}/development_plan.md" ]] && printf '# Development Plan\n\n%s\n\n' "$(_prompt_excerpt "${run_dir}/development_plan.md" 140)"
    _prompt_execution_memory_section "$run_dir" 120
    if [[ -n "$retry_feedback" ]]; then
      printf '# Contract Corrections\n\n%s\n\n' "$retry_feedback"
      printf '# Instructions\n\n'
      printf 'The previous attempt violated the discipline contract. Return a corrected JSON array only.\n'
    fi
  }
}

_build_delegate_agent_prompt() {
  local run_dir="$1"
  local retry_feedback="${2:-}"

  {
    _coding_agent_prompt_header "delegate"
    cat "$LUMBERHACK_DIR/prompts/agent/DELEGATE.md"
    printf '\n## Delegate Context\n\n'
    _build_delegate_user_prompt "$run_dir" "$retry_feedback"
    printf '\n## Output Contract\n\n'
    printf 'Return ONLY the raw JSON array of discipline brief objects.\n'
    printf 'Do not include markdown fences, explanations, comments, or text outside the JSON array.\n'
  }
}

_build_slice_user_prompt() {
  local run_dir="$1"
  local discipline="$2"
  local discipline_context="$3"
  local existing_slices_json="$4"
  local retry_feedback="${5:-}"

  {
    [[ -f "${run_dir}/project_context.md" ]] && printf '# Project Context\n\n%s\n\n' "$(_prompt_excerpt "${run_dir}/project_context.md" 140)"
    [[ -f "${run_dir}/development_plan.md" ]] && printf '# Development Plan\n\n%s\n\n' "$(_prompt_excerpt "${run_dir}/development_plan.md" 150)"
    _prompt_execution_memory_section "$run_dir" 120
    printf '# Discipline: %s\n\n' "$discipline"
    printf '# Discipline Brief\n\n%s\n\n' "$discipline_context"
    printf '# Existing Slices\n\n%s\n\n' "$existing_slices_json"
    if [[ -n "$retry_feedback" ]]; then
      printf '# Contract Corrections\n\n%s\n\n' "$retry_feedback"
      printf '# Instructions\n\n'
      printf 'The previous attempt violated the slice contract. Return a corrected JSON object only.\n'
    fi
  }
}

_build_slice_agent_prompt() {
  local run_dir="$1"
  local discipline="$2"
  local discipline_context="$3"
  local existing_slices_json="$4"
  local retry_feedback="${5:-}"

  {
    _coding_agent_prompt_header "slice"
    cat "$LUMBERHACK_DIR/prompts/agent/SLICE.md"
    printf '\n## Slice Context\n\n'
    _build_slice_user_prompt "$run_dir" "$discipline" "$discipline_context" "$existing_slices_json" "$retry_feedback"
    printf '\n## Output Contract\n\n'
    printf 'Return ONLY the raw JSON object with top-level `slices` and `flags` arrays.\n'
    printf 'Do not include markdown fences, explanations, comments, or text outside the JSON object.\n'
  }
}

_build_ticketer_user_prompt() {
  local run_dir="$1"
  local discipline_context="$2"
  local slice_json="$3"
  local slice_flags_json="$4"
  local starting_id="$5"
  local existing_tickets="$6"
  local retry_feedback="${7:-}"

  {
    [[ -f "${run_dir}/project_context.md" ]] && printf '# Project Context\n\n%s\n\n' "$(_prompt_excerpt "${run_dir}/project_context.md" 110)"
    [[ -f "${run_dir}/development_plan.md" ]] && printf '# Development Plan\n\n%s\n\n' "$(_prompt_excerpt "${run_dir}/development_plan.md" 120)"
    _prompt_execution_memory_section "$run_dir" 120
    printf '# Discipline Brief\n\n%s\n\n' "$discipline_context"
    printf '# Slice Flags\n\n%s\n\n' "$slice_flags_json"
    printf '# Slice\n\n%s\n\n' "$slice_json"
    printf '# Starting Ticket ID\n\n%s\n\n' "$starting_id"
    printf '# Existing Tickets\n\n%s\n\n' "$existing_tickets"
    printf '# Ticket Size Guidance\n\n'
    printf -- '- XS: up to %ss\n' "${TIMEOUT_XS}"
    printf -- '- S: up to %ss\n' "${TIMEOUT_S}"
    printf -- '- M: up to %ss\n' "${TIMEOUT_M}"
    printf -- '- L: up to %ss\n' "${TIMEOUT_L}"
    printf -- '- XL: up to %ss\n\n' "${TIMEOUT_XL}"
    if [[ -n "$retry_feedback" ]]; then
      printf '# Contract Corrections\n\n%s\n\n' "$retry_feedback"
    fi
    printf '# Instructions\n'
    printf 'Generate exactly one ticket for the selected slice using ticket ID %s.\n' "$starting_id"
    printf 'Use existing tickets above when setting dependencies.\n'
    printf 'Choose the smallest honest size for the downstream implementation work. These size bands describe ticket execution scope, not Lumberhack command runtimes.\n'
    printf 'Do not undersize work just to make the queue look tidy. Equal sizes or priorities are valid when they are genuinely warranted.\n'
    printf 'If slice flags call out overlap or scope risk for this area, keep the ticket tightly scoped to the selected slice instead of absorbing neighboring workflow endpoints.\n'
    printf 'If slice flags or execution memory call out timing risk for similar work, bias the ticket size upward or split the work rather than forcing it into a narrow size tier.\n'
    if [[ -n "$retry_feedback" ]]; then
      printf 'The previous attempt violated the ticket contract. Fix every issue listed above and return a corrected JSON object only with top-level `ticket` and `flags` fields.\n'
    fi
  }
}

_build_ticketer_agent_prompt() {
  local run_dir="$1"
  local discipline_context="$2"
  local slice_json="$3"
  local slice_flags_json="$4"
  local starting_id="$5"
  local existing_tickets="$6"
  local retry_feedback="${7:-}"

  {
    _coding_agent_prompt_header "ticketer"
    cat "$LUMBERHACK_DIR/prompts/agent/TICKETER.md"
    printf '\n## Ticketer Context\n\n'
    _build_ticketer_user_prompt "$run_dir" "$discipline_context" "$slice_json" "$slice_flags_json" "$starting_id" "$existing_tickets" "$retry_feedback"
    printf '\n## Output Contract\n\n'
    printf 'Return ONLY the raw JSON object with top-level `ticket` and `flags` fields.\n'
    printf 'Do not include markdown fences, explanations, comments, or text outside the JSON object.\n'
  }
}

# Repair prompts are coding-agent prompts: they transform
# malformed model output into a valid contract shape without adding new scope.
_build_slice_repair_prompt() {
  local discipline="$1"
  local raw_response="$2"
  local contract_issues="${3:-}"

  {
    _coding_agent_prompt_header "slice_repair"
    printf 'Repair a malformed slice response into a valid raw JSON object for Lumberhack.\n\n'
    printf 'Requirements:\n'
    printf -- '- Return ONLY a JSON object with top-level `slices` and `flags` arrays.\n'
    printf -- '- Preserve complete slice objects from the raw response where possible.\n'
    printf -- '- Keep every recovered slice in discipline `%s`.\n' "$discipline"
    printf -- '- Every recovered slice must keep required fields: `discipline`, `slice`, `context`.\n'
    printf -- '- Preserve valid planning flags when possible, but if flag recovery is unreliable, return `\"flags\": []`.\n'
    printf -- '- Every recovered flag must include `slice`, `kind`, `summary`, and `details`.\n'
    printf -- '- Do not add commentary, markdown fences, or prose outside the JSON object.\n'
    printf -- '- Do not invent new scope beyond what is clearly supported by the raw response.\n\n'
    if [[ -n "$contract_issues" ]]; then
      printf '## Contract Issues\n\n%s\n\n' "$contract_issues"
    fi
    printf '## Raw Response To Repair\n\n%s\n' "$raw_response"
  }
}

_build_realign_prompt() {
  local run_dir="$1"
  local approval_findings="${2:-}"
  local retry_feedback="${3:-}"
  local draft_tickets_file=""
  local flags_file=""
  local contract_failures_file=""

  draft_tickets_file="${run_dir}/unapproved_tickets.json"
  [[ -f "$draft_tickets_file" ]] || draft_tickets_file="${run_dir}/tickets.json"
  if [[ -f "${run_dir}/ticketer-flags.json" ]]; then
    flags_file="${run_dir}/ticketer-flags.json"
  elif [[ -f "${run_dir}/ticketer-flags.md" ]]; then
    flags_file="${run_dir}/ticketer-flags.md"
  fi
  if [[ -f "${run_dir}/ticketer-contract-failures.json" ]]; then
    contract_failures_file="${run_dir}/ticketer-contract-failures.json"
  fi

  {
    _coding_agent_prompt_header "realign"
    cat "$LUMBERHACK_DIR/prompts/agent/REPAIR.md"
    printf '\n## Run Directory\n\n`%s`\n\n' "$run_dir"
    printf '## Draft Queue File\n\n`%s`\n\n' "$draft_tickets_file"
    _prompt_execution_memory_section "$run_dir" 140 "## Execution Memory"
    printf '## Draft Queue\n\n%s\n\n' "$(_prompt_excerpt "$draft_tickets_file")"
    [[ -f "${run_dir}/slices.json" ]] && printf '## Slices\n\n%s\n\n' "$(_prompt_excerpt "${run_dir}/slices.json")"
    [[ -n "$flags_file" ]] && printf '## Ticketer Flags\n\n%s\n\n' "$(_prompt_excerpt "$flags_file")"
    [[ -n "$contract_failures_file" ]] && printf '## Ticketer Contract Failures\n\n%s\n\n' "$(_prompt_excerpt "$contract_failures_file")"
    if [[ -n "$approval_findings" ]]; then
      printf '## Deterministic Approval Findings\n\n%s\n\n' "$approval_findings"
    fi
    if [[ -n "$retry_feedback" ]]; then
      printf '## Contract Corrections\n\n%s\n\n' "$retry_feedback"
    fi
    printf '## Output Contract\n\n'
    printf 'Write the approved final queue to `tickets.json` in place. If the draft queue is already good enough, preserve it unchanged. Return only the final realign report. Do not wrap it in code fences.\n'
  }
}
