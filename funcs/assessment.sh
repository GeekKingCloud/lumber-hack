#!/usr/bin/env bash
# assessment.sh — assessment document helpers for lumber-hack
#
# Assessment stores the interview, answers, and validation state inside one
# development_plan.md file. The helpers below keep that file structured enough
# for later delegation while still accepting plain markdown coding-agent responses.

if [[ -n "${_ASSESSMENT_SH_LOADED:-}" ]]; then
  return 0
fi
_ASSESSMENT_SH_LOADED=1

_assessment_question_is_low_signal() {
  local question="${1:-}"
  local why="${2:-}"
  local recommended="${3:-}"
  local project_context_file="${4:-}"

  : "$question" "$why" "$recommended" "$project_context_file"

  # lumber-hack does not suppress domain-specific questions in generic core.
  # Prompt guidance should keep weak questions out; deterministic filters only
  # reject malformed blocks that lack a recommended default.
  return 1
}

_assessment_question_scope_guidance() {
  local scope="${1:-}"
  local scope_lc="${scope,,}"

  case "$scope_lc" in
    must)
      printf 'Required decision; answer directly if you can.'
      ;;
    should)
      printf 'Useful decision; press Enter if the displayed default matches your intent.'
      ;;
    could)
      printf 'Optional refinement; press Enter to keep planning moving.'
      ;;
    "won't"|wont)
      printf 'Out of scope by default; answer only if you want this included.'
      ;;
    *)
      printf '%s' "$scope"
      ;;
  esac
}

# Parse coding-agent-produced question blocks, drop malformed questions without a
# recommended default, then apply the local low-signal filter.
_assessment_filtered_question_blocks() {
  local response="$1"
  local project_context_file="${2:-}"
  local question=""
  local why=""
  local recommended=""
  local scope=""

  while IFS=$'\t' read -r question why recommended scope; do
    [[ -z "$question" ]] && continue
    [[ -n "$recommended" ]] || continue
    if _assessment_question_is_low_signal "$question" "$why" "$recommended" "$project_context_file"; then
      continue
    fi
    printf '%s\t%s\t%s\t%s\n' "$question" "$why" "$recommended" "$scope"
  done < <(_extract_clarifying_question_blocks "$response")
}

# Supports the strict prompt format while tolerating older numbered markdown
# where the question text was placed directly after "1.".
_extract_clarifying_question_blocks() {
  printf '%s\n' "$1" | awk '
    BEGIN {
      capture=0
      current=""
      first=1
      block_sep=sprintf("%c", 30)
    }
    function flush_block(    n, i, line, question, why, rec, scope, clean) {
      if (current == "") {
        return
      }

      n = split(current, lines, /\n/)
      question=""
      why=""
      rec=""
      scope=""

      for (i = 1; i <= n; i++) {
        line = lines[i]
        gsub(/^[[:space:]]+/, "", line)
        gsub(/[[:space:]]+$/, "", line)
        if (line == "") {
          continue
        }

        clean = line
        sub(/^-+[[:space:]]*/, "", clean)

        if (question == "" && clean ~ /^Question:[[:space:]]*/) {
          question = clean
          sub(/^Question:[[:space:]]*/, "", question)
          continue
        }
        if (why == "" && clean ~ /^Why this matters:[[:space:]]*/) {
          why = clean
          sub(/^Why this matters:[[:space:]]*/, "", why)
          continue
        }
        if (rec == "" && clean ~ /^Recommended default:[[:space:]]*/) {
          rec = clean
          sub(/^Recommended default:[[:space:]]*/, "", rec)
          continue
        }
        if (scope == "" && clean ~ /^Scope impact:[[:space:]]*/) {
          scope = clean
          sub(/^Scope impact:[[:space:]]*/, "", scope)
          continue
        }
        if (question == "" && line !~ /^-[[:space:]]/) {
          question = clean
        }
      }

      if (question != "" && rec != "") {
        print question "\t" why "\t" rec "\t" scope
      }
      current=""
    }
    /^##[[:space:]]+Clarifying Questions/ { capture=1; next }
    capture && /^##[[:space:]]+/ {
      flush_block()
      exit
    }
    capture && /^[[:space:]]*[0-9]+\.[[:space:]]+/ {
      flush_block()
      sub(/^[[:space:]]*[0-9]+\.[[:space:]]+/, "")
      current=$0
      next
    }
    capture && current != "" {
      if ($0 ~ /^[[:space:]]*-[[:space:]]+/ || $0 ~ /^[[:space:]]{2,}\S/ || $0 ~ /^[[:space:]]*$/) {
        current = current "\n" $0
      }
    }
    END {
      flush_block()
    }
  '
}

_strip_clarifying_questions_section() {
  printf '%s\n' "$1" | awk '
    BEGIN { skip=0 }
    /^##[[:space:]]+Clarifying Questions/ { skip=1; next }
    skip && /^##[[:space:]]+/ { skip=0 }
    !skip { print }
  '
}

_render_question_blocks_from_tsv() {
  local question_blocks_tsv="${1:-}"
  local offset="${2:-0}"
  local question
  local why
  local recommended
  local scope
  local index="$offset"

  while IFS=$'\t' read -r question why recommended scope; do
    [[ -z "$question" ]] && continue
    index=$((index + 1))
    printf '### Q%s\n' "$index"
    printf '**Question**: %s\n' "$question"
    if [[ -n "$why" ]]; then
      printf '**Why This Matters**: %s\n' "$why"
    fi
    if [[ -n "$recommended" ]]; then
      printf '**Recommended Default**: %s\n' "$recommended"
    fi
    if [[ -n "$scope" ]]; then
      printf '**Scope Impact**: %s\n' "$scope"
    fi
    printf '**Status**: unanswered\n\n'
  done <<< "$question_blocks_tsv"
}

_question_total() {
  local file="$1"
  grep -c '^### Q[0-9][0-9]*$' "$file" 2>/dev/null || true
}

_answered_total() {
  local file="$1"
  grep -Ec '^\*\*Status\*\*: (answered|skipped)$' "$file" 2>/dev/null || true
}

_assessment_status() {
  local file="$1"
  awk '/^- \*\*Status\*\*: / { sub(/^- \*\*Status\*\*: /, ""); print; exit }' "$file"
}

_assessment_unanswered_count() {
  local file="$1"
  grep -c '^\*\*Status\*\*: unanswered$' "$file" 2>/dev/null || true
}

_assessment_is_delegatable() {
  local file="$1"
  local status

  [[ -f "$file" ]] || return 1
  status=$(_assessment_status "$file")
  if [[ "$status" == "validated" ]]; then
    return 0
  fi
  return 1
}

_assessment_response_is_validated() {
  grep -Eq '^[[:space:]]*VALIDATED[[:space:]]*$' <<< "${1:-}"
}

_assessment_spec_dir() {
  printf '%s/spec' "$1"
}

_assessment_spec_file() {
  printf '%s/spec.md' "$(_assessment_spec_dir "$1")"
}

_assessment_spec_references_dir() {
  printf '%s/references' "$(_assessment_spec_dir "$1")"
}

_assessment_spec_references_index_file() {
  printf '%s/references.json' "$(_assessment_spec_dir "$1")"
}

_assessment_source_context_json() {
  local output_text="$1"

  if [[ -z "${output_text//[[:space:]]/}" ]]; then
    jq -nc '{ok:false,error:"Assessment source context task did not return output JSON."}'
    return 0
  fi
  if ! printf '%s\n' "$output_text" | jq -e '
    type == "object"
    and ((.ok // false) | type == "boolean")
    and (
      (.ok == false and ((.error // "") | type == "string"))
      or
      (.ok == true
       and ((.summary_markdown // "") | type == "string")
       and ((.summary_markdown // "") | length > 0)
       and (((.references // []) | type) == "array"))
    )
  ' > /dev/null 2>&1; then
    jq -nc '{ok:false,error:"Assessment source context task returned invalid output JSON."}'
    return 0
  fi
  printf '%s\n' "$output_text" | jq -c '.'
}

_assessment_research_context_json() {
  local output_text="$1"

  if [[ -z "${output_text//[[:space:]]/}" ]]; then
    jq -nc '{ok:false,error:"Assessment research context task did not return output JSON."}'
    return 0
  fi
  if ! printf '%s\n' "$output_text" | jq -e '
    type == "object"
    and ((.ok // false) | type == "boolean")
    and (
      (.ok == false and ((.error // "") | type == "string"))
      or
      (.ok == true
       and ((.summary_markdown // "") | type == "string")
       and ((.summary_markdown // "") | length > 0)
       and (((.references // []) | type) == "array"))
    )
  ' > /dev/null 2>&1; then
    jq -nc '{ok:false,error:"Assessment research context task returned invalid output JSON."}'
    return 0
  fi
  printf '%s\n' "$output_text" | jq -c '.'
}

_prepare_assessment_source_context() {
  local run_dir="$1"
  local source_paths_json="${2:-[]}"
  local spec_dir request_file output_file prompt response output_json assess_timeout project_root

  if [[ "$(printf '%s\n' "$source_paths_json" | jq 'if type == "array" then length else 0 end' 2>/dev/null || printf '0')" -eq 0 ]]; then
    return 0
  fi

  _coding_agent_require_available
  spec_dir="$(_assessment_spec_dir "$run_dir")"
  mkdir -p "$spec_dir" "$(_assessment_spec_references_dir "$run_dir")"
  request_file="${spec_dir}/source_context_request.json"
  output_file="${spec_dir}/source_context.json"
  project_root="$PROJECT_ROOT"

  jq -n \
    --arg project_root "$project_root" \
    --arg run_dir "$run_dir" \
    --arg development_plan_file "${run_dir}/development_plan.md" \
    --arg source_context_file "${spec_dir}/source_context.md" \
    --arg reference_dir "$(_assessment_spec_references_dir "$run_dir")" \
    --arg reference_index_file "$(_assessment_spec_references_index_file "$run_dir")" \
    --argjson source_paths "$source_paths_json" \
    '{
      task: "assess_source_context",
      project_root: $project_root,
      run_dir: $run_dir,
      source_paths: $source_paths,
      existing_development_plan_file: $development_plan_file,
      existing_source_context_file: $source_context_file,
      reference_dir: $reference_dir,
      reference_index_file: $reference_index_file
    }' > "$request_file"

  assess_timeout="$(_pipeline_stage_timeout_seconds assess)"
  prompt="$(_build_assess_source_context_prompt "$request_file")"
  response="$(_coding_agent_run "inspect" "$project_root" "$prompt" "$assess_timeout" "assess")"
  output_json="$(_assessment_source_context_json "$response")"
  printf '%s\n' "$output_json" > "$output_file"
  if [[ "$(printf '%s\n' "$output_json" | jq -r '.ok')" != "true" ]]; then
    _error "Assessment source ingestion failed: $(printf '%s\n' "$output_json" | jq -r '.error')"
  fi

  printf '%s\n' "$output_json" | jq -r '.summary_markdown' > "${spec_dir}/source_context.md"
  _merge_reference_index_from_output \
    "$output_json" \
    "$(_assessment_spec_references_index_file "$run_dir")" \
    "$(_assessment_spec_references_dir "$run_dir")" \
    "$source_paths_json"
}

_prepare_assessment_research_context() {
  local run_dir="$1"
  local concept="${2:-}"
  local iteration="${3:-1}"
  local round_budget="${4:-}"
  local spec_dir request_file output_file prompt response output_json assess_timeout project_root
  local development_plan_file source_context_file existing_research_context_file

  _coding_agent_require_available
  spec_dir="$(_assessment_spec_dir "$run_dir")"
  mkdir -p "$spec_dir" "$(_assessment_spec_references_dir "$run_dir")"
  request_file="${spec_dir}/research_context_request.json"
  output_file="${spec_dir}/research_context.json"
  project_root="$PROJECT_ROOT"
  development_plan_file=""
  source_context_file=""
  existing_research_context_file=""
  [[ -f "${run_dir}/development_plan.md" ]] && development_plan_file="${run_dir}/development_plan.md"
  [[ -f "${spec_dir}/source_context.md" ]] && source_context_file="${spec_dir}/source_context.md"
  [[ -f "${spec_dir}/research_context.md" ]] && existing_research_context_file="${spec_dir}/research_context.md"

  jq -n \
    --arg project_root "$project_root" \
    --arg run_dir "$run_dir" \
    --arg development_plan_file "$development_plan_file" \
    --arg project_context_file "${run_dir}/project_context.md" \
    --arg source_context_file "$source_context_file" \
    --arg existing_research_context_file "$existing_research_context_file" \
    --arg research_context_file "${spec_dir}/research_context.md" \
    --arg reference_dir "$(_assessment_spec_references_dir "$run_dir")" \
    --arg reference_index_file "$(_assessment_spec_references_index_file "$run_dir")" \
    --arg concept "$concept" \
    --arg iteration "$iteration" \
    --arg round_budget "$round_budget" \
    '{
      task: "assess_research_context",
      project_root: $project_root,
      run_dir: $run_dir,
      concept: $concept,
      iteration: ($iteration | tonumber? // 1),
      round_budget: ($round_budget | tonumber? // null),
      project_context_file: $project_context_file,
      existing_development_plan_file: (if $development_plan_file == "" then null else $development_plan_file end),
      source_context_file: (if $source_context_file == "" then null else $source_context_file end),
      existing_research_context_file: (if $existing_research_context_file == "" then null else $existing_research_context_file end),
      research_context_file: $research_context_file,
      reference_dir: $reference_dir,
      reference_index_file: $reference_index_file
    }' > "$request_file"

  assess_timeout="$(_pipeline_stage_timeout_seconds assess)"
  prompt="$(_build_assess_research_context_prompt "$request_file")"
  response="$(_coding_agent_run "inspect" "$project_root" "$prompt" "$assess_timeout" "assess")"
  output_json="$(_assessment_research_context_json "$response")"
  printf '%s\n' "$output_json" > "$output_file"
  if [[ "$(printf '%s\n' "$output_json" | jq -r '.ok')" != "true" ]]; then
    _error "Assessment research failed: $(printf '%s\n' "$output_json" | jq -r '.error')"
  fi

  printf '%s\n' "$output_json" | jq -r '.summary_markdown' > "${spec_dir}/research_context.md"
  _merge_reference_index_from_output \
    "$output_json" \
    "$(_assessment_spec_references_index_file "$run_dir")" \
    "$(_assessment_spec_references_dir "$run_dir")" \
    '[]'
}

_assessment_questions_json() {
  local file="$1"

  [[ -f "$file" ]] || { printf '[]\n'; return 0; }
  awk '
    function emit() {
      if (q != "") {
        gsub(/\t/, " ", question)
        gsub(/\t/, " ", recommended)
        gsub(/\t/, " ", scope)
        gsub(/\t/, " ", status)
        gsub(/\t/, " ", answer)
        gsub(/\t/, " ", skip_reason)
        printf "%s\t%s\t%s\t%s\t%s\t%s\t%s\n", q, question, recommended, scope, status, answer, skip_reason
      }
    }
    /^### Q[0-9]+$/ {
      emit()
      q=$0
      sub(/^### Q/, "", q)
      question=""
      recommended=""
      scope=""
      status=""
      answer=""
      skip_reason=""
      next
    }
    /^\*\*Question\*\*: / { question=$0; sub(/^\*\*Question\*\*: /, "", question); next }
    /^\*\*Recommended Default\*\*: / { recommended=$0; sub(/^\*\*Recommended Default\*\*: /, "", recommended); next }
    /^\*\*Scope Impact\*\*: / { scope=$0; sub(/^\*\*Scope Impact\*\*: /, "", scope); next }
    /^\*\*Status\*\*: / { status=$0; sub(/^\*\*Status\*\*: /, "", status); next }
    /^\*\*Answer\*\*: / { answer=$0; sub(/^\*\*Answer\*\*: /, "", answer); next }
    /^\*\*Skip Reason\*\*: / { skip_reason=$0; sub(/^\*\*Skip Reason\*\*: /, "", skip_reason); next }
    END { emit() }
  ' "$file" | jq -Rsc '
    split("\n")
    | map(select(length > 0))
    | map(split("\t"))
    | map({
        id: .[0],
        question: .[1],
        recommended_default: .[2],
        scope_impact: .[3],
        status: .[4],
        answer: .[5],
        skip_reason: .[6]
      })
  '
}

_write_assessment_spec_bundle() {
  local run_dir="$1"
  local development_plan_file="${run_dir}/development_plan.md"
  local spec_dir

  spec_dir="$(_assessment_spec_dir "$run_dir")"
  mkdir -p "$spec_dir" "$(_assessment_spec_references_dir "$run_dir")"
  [[ -f "$(_assessment_spec_references_index_file "$run_dir")" ]] || printf '[]\n' > "$(_assessment_spec_references_index_file "$run_dir")"
  if [[ -f "$development_plan_file" ]]; then
    cp "$development_plan_file" "$(_assessment_spec_file "$run_dir")"
    cp "$development_plan_file" "${spec_dir}/development_plan.md"
    _assessment_questions_json "$development_plan_file" > "${spec_dir}/questions.json"
  fi
}

_sync_assessment_metadata() {
  local file="$1"
  local iteration="$2"
  local round_budget="$3"
  local status="$4"
  local total_questions="$5"
  local answered_questions="$6"
  local validated="false"
  local tmp

  [[ "$status" == "validated" ]] && validated="true"

  tmp=$(mktemp)
  awk \
    -v iter="${iteration}/${round_budget}" \
    -v status="$status" \
    -v total="$total_questions" \
    -v answered="$answered_questions" \
    -v validated="$validated" '
    /^- \*\*Iteration\*\*:/ { print "- **Iteration**: " iter; next }
    /^- \*\*Status\*\*:/ { print "- **Status**: " status; next }
    /^- \*\*Questions\*\*:/ { print "- **Questions**: " total " total, " answered " answered"; next }
    /^- \*\*Validated\*\*:/ { print "- **Validated**: " validated; next }
    { print }
  ' "$file" > "$tmp" && mv "$tmp" "$file"
}

_question_text_for_number() {
  local file="$1"
  local question_num="$2"

  _assessment_questions_json "$file" | jq -r --arg id "$question_num" '
    map(select(.id == $id))[0].question // empty
  '
}

_lookup_answer_from_json() {
  local answers_file="$1"
  local question_num="$2"
  local question_text="$3"
  local allow_ordinal="${4:-0}"

  jq -r --arg key "$question_num" --arg question "$question_text" --arg allow_ordinal "$allow_ordinal" '
    def root_answers:
      if type == "object" and has("answers") then .answers else . end;
    def accepted_answer($entry):
      if ($entry | type) == "object" then
        if (($entry.question // $entry.question_text // "") == $question) then
          ($entry.answer // $entry.value // empty)
        else
          empty
        end
      elif $allow_ordinal == "1" and ($entry | type) == "string" then
        $entry
      else
        empty
      end;
    root_answers as $answers
    | if ($answers | type) == "object" then
        (accepted_answer($answers[$key])
         // accepted_answer($answers[("Q" + $key)])
         // accepted_answer($answers[($key | tonumber | tostring)])
         // accepted_answer($answers[("Q" + ($key | tonumber | tostring))])
         // empty)
      elif ($answers | type) == "array" then
        (accepted_answer($answers[($key | tonumber) - 1]) // empty)
      else
        empty
      end
  ' "$answers_file" 2>/dev/null
}

_apply_answer_to_question() {
  local file="$1"
  local question_num="$2"
  local answer_text="$3"
  local tmp

  tmp=$(mktemp)
  awk -v target="$question_num" -v answer="$answer_text" '
    /^### Q[0-9]+$/ {
      current=$0
      sub(/^### Q/, "", current)
      print
      next
    }
    current == target && /^\*\*Status\*\*: unanswered$/ {
      print "**Status**: answered"
      print "**Answer**: " answer
      next
    }
    { print }
  ' "$file" > "$tmp" && mv "$tmp" "$file"
}

_skip_question() {
  local file="$1"
  local question_num="$2"
  local reason="${3:-Skipped by user.}"
  local tmp

  tmp=$(mktemp)
  awk -v target="$question_num" -v reason="$reason" '
    /^### Q[0-9]+$/ {
      current=$0
      sub(/^### Q/, "", current)
      print
      next
    }
    current == target && /^\*\*Status\*\*: unanswered$/ {
      print "**Status**: skipped"
      print "**Skip Reason**: " reason
      next
    }
    { print }
  ' "$file" > "$tmp" && mv "$tmp" "$file"
}

_apply_answers_from_json() {
  local file="$1"
  local answers_file="$2"
  local allow_ordinal="${3:-0}"
  local total_questions
  local applied=0
  local question_num
  local question_text
  local answer
  local before_answered
  local after_answered

  jq -e '
    if type == "object" and has("answers") then
      (.answers | type == "object" or type == "array")
    else
      (type == "object" or type == "array")
    end
  ' "$answers_file" > /dev/null 2>&1 || _error "answers.json is not valid assessment answer JSON"

  total_questions=$(_question_total "$file")
  for question_num in $(seq 1 "$total_questions"); do
    question_text="$(_question_text_for_number "$file" "$question_num")"
    answer=$(_lookup_answer_from_json "$answers_file" "$question_num" "$question_text" "$allow_ordinal")
    [[ -z "$answer" ]] && continue
    before_answered=$(_answered_total "$file")
    _apply_answer_to_question "$file" "$question_num" "$answer"
    after_answered=$(_answered_total "$file")
    if [[ "$after_answered" -gt "$before_answered" ]]; then
      applied=$((applied + 1))
    fi
  done

  printf '%s' "$applied"
}

# ── Answer assumption ─────────────────────────────────────────────────────────
# Non-interactive runs can ask the configured coding agent to fill unanswered
# assessment questions. Assumed answers may use ordinal keys because they are
# generated from the current prompt; external manual files must bind answers to
# question text before this helper accepts them.
_assume_answers_with_coding_agent() {
  local run_dir="$1"
  local development_plan_file="$2"
  local answers_file="$3"
  local unanswered_count=0
  local project_root=""
  local prompt=""
  local response=""
  local answers_json=""
  local normalized_json=""
  local applied=0
  local assess_timeout=""

  unanswered_count=$(_assessment_unanswered_count "$development_plan_file")
  if [[ "$unanswered_count" -le 0 ]]; then
    printf '0'
    return 0
  fi

  project_root=$(dirname "$LH_DIR")
  assess_timeout="$(_pipeline_stage_timeout_seconds assess)"
  prompt=$(_build_assess_assume_prompt "$run_dir" "$development_plan_file")
  response=$(_coding_agent_run "inspect" "$project_root" "$prompt" "$assess_timeout" "assess")
  answers_json=$(_extract_json "$response")

  if ! printf '%s\n' "$answers_json" | jq -e '
    if type != "object" then
      false
    elif has("answers") then
      (.answers | type) == "object"
    else
      true
    end
  ' > /dev/null 2>&1; then
    _error "Coding agent returned invalid assumed answers JSON"
  fi

  normalized_json=$(printf '%s\n' "$answers_json" | jq -c '
    if has("answers") then . else {answers: .} end
  ')
  printf '%s\n' "$normalized_json" > "$answers_file"

  applied=$(_apply_answers_from_json "$development_plan_file" "$answers_file" "1")
  if [[ "$applied" -lt "$unanswered_count" ]]; then
    _error "Coding agent answered only ${applied} of ${unanswered_count} unanswered assessment questions"
  fi

  printf '%s' "$applied"
}

_list_unanswered_questions() {
  local file="$1"
  awk '
    /^### Q[0-9]+$/ {
      q=$0
      sub(/^### Q/, "", q)
      question=""
      why=""
      rec=""
      scope=""
      status=""
    }
    /^\*\*Question\*\*: / {
      question=$0
      sub(/^\*\*Question\*\*: /, "", question)
    }
    /^\*\*Why This Matters\*\*: / {
      why=$0
      sub(/^\*\*Why This Matters\*\*: /, "", why)
    }
    /^\*\*Recommended Default\*\*: / {
      rec=$0
      sub(/^\*\*Recommended Default\*\*: /, "", rec)
    }
    /^\*\*Scope Impact\*\*: / {
      scope=$0
      sub(/^\*\*Scope Impact\*\*: /, "", scope)
    }
    /^\*\*Status\*\*: / {
      status=$0
      sub(/^\*\*Status\*\*: /, "", status)
      if (status == "unanswered") {
        printf "%s\t%s\t%s\t%s\t%s\n", q, question, why, rec, scope
      }
    }
  ' "$file"
}

_append_followup_questions() {
  local file="$1"
  local iteration="$2"
  local response="$3"
  local existing_total="$4"
  local project_context_file="${5:-}"
  local heading="${6:-Open Questions (Iteration ${iteration})}"
  local blocks
  local question_blocks_tsv

  question_blocks_tsv=$(_assessment_filtered_question_blocks "$response" "$project_context_file")
  blocks=$(_render_question_blocks_from_tsv "$question_blocks_tsv" "$existing_total")
  [[ -z "$blocks" ]] && return 1

  {
    printf '\n## %s\n\n' "$heading"
    printf '%s' "$blocks"
  } >> "$file"
}

# ── Development-plan writers ──────────────────────────────────────────────────
# These functions rewrite only the structured metadata/questions sections; raw
# assessment analysis remains markdown so later prompts can preserve context.
_read_assessment_state() {
  local file="$1"
  local iteration status total answered

  if [[ -f "$file" ]]; then
    iteration=$(awk 'match($0, /^- \*\*Iteration\*\*: ([0-9][0-9]*)\//, m) { print m[1]; exit }' "$file")
    status=$(awk '/^- \*\*Status\*\*: / { sub(/^- \*\*Status\*\*: /, ""); print; exit }' "$file")
    total=$(awk 'match($0, /^- \*\*Questions\*\*: ([0-9][0-9]*) total, ([0-9][0-9]*) answered$/, m) { print m[1]; exit }' "$file")
    answered=$(awk 'match($0, /^- \*\*Questions\*\*: ([0-9][0-9]*) total, ([0-9][0-9]*) answered$/, m) { print m[2]; exit }' "$file")
  fi

  printf '%s\t%s\t%s\t%s\n' \
    "${iteration:-1}" \
    "${status:-questions_generated}" \
    "${total:-0}" \
    "${answered:-0}"
}

_write_initial_assessment() {
  local file="$1"
  local run_id="$2"
  local iteration="$3"
  local round_budget="$4"
  local response="$5"
  local project_context_file="${6:-}"
  local concept="${7:-}"
  local question_blocks
  local question_blocks_tsv
  local new_questions
  local determined_status
  local analysis_sections

  question_blocks_tsv=$(_assessment_filtered_question_blocks "$response" "$project_context_file")
  question_blocks=$(_render_question_blocks_from_tsv "$question_blocks_tsv")
  new_questions=$(printf '%s\n' "$question_blocks_tsv" | grep -c . || true)
  determined_status="questions_generated"
  if _assessment_response_is_validated "$response"; then
    determined_status="validated"
  elif [[ "$new_questions" -eq 0 ]]; then
    determined_status="assessment_needs_decision"
  fi
  analysis_sections=$(_strip_clarifying_questions_section "$response")

  {
    printf '# Development Plan\n\n'
    printf '## Metadata\n'
    printf -- '- **Run ID**: %s\n' "$run_id"
    if [[ -n "${concept//[[:space:]]/}" ]]; then
      printf -- '- **Requested Outcome**: %s\n' "$concept"
    fi
    printf -- '- **Iteration**: %s/%s\n' "$iteration" "$round_budget"
    printf -- '- **Status**: %s\n' "$determined_status"
    printf -- '- **Questions**: %s total, 0 answered\n' "$new_questions"
    if [[ "$determined_status" == "validated" ]]; then
      printf -- '- **Validated**: true\n\n'
    else
      printf -- '- **Validated**: false\n\n'
    fi
    printf '%s\n' "$analysis_sections"
    if [[ -n "$question_blocks" ]]; then
      printf '\n## Open Questions (Iteration %s)\n\n' "$iteration"
      printf '%s' "$question_blocks"
    fi
  } > "$file"

  printf '%s\t%s\n' "$determined_status" "$new_questions"
}

_append_iteration_review() {
  local file="$1"
  local iteration="$2"
  local round_budget="$3"
  local status="$4"
  local new_answers_count="$5"
  local followup_questions="${6:-0}"

  {
    printf '\n## Iteration Review (%s/%s)\n\n' "$iteration" "$round_budget"
    printf '### Outcome\n'
    case "$status" in
      validated)
        printf -- '- Assessment is clear enough for downstream delegation, slicing, and ticket writing.\n'
        ;;
      questions_generated)
        printf -- '- Assessment still needs additional answers before ticket generation.\n'
        if [[ "$followup_questions" -gt 0 ]]; then
          printf -- '- Added %s follow-up question(s) for the next iteration.\n' "$followup_questions"
        fi
        ;;
      assessment_budget_reached)
        printf -- '- Assessment reached the configured interview budget before validation. Do not continue to downstream planning until the saved questions are answered or the budget is raised.\n'
        if [[ "$followup_questions" -gt 0 ]]; then
          printf -- '- Added the final material follow-up question(s) under the budget-reached section.\n'
        fi
        ;;
      assessment_needs_decision)
        printf -- '- Assessment did not validate and did not return parseable follow-up questions. Treat this as a planning decision point, not a ready queue input.\n'
        ;;
      *)
        printf -- '- Assessment review completed.\n'
        if [[ "$followup_questions" -gt 0 ]]; then
          printf -- '- Added %s follow-up question(s) for the next iteration.\n' "$followup_questions"
        fi
        ;;
    esac
    if [[ "$new_answers_count" -gt 0 ]]; then
      printf '\n### Updates\n'
      printf 'Recorded %s new answer(s).\n' "$new_answers_count"
    fi
  } >> "$file"
}
