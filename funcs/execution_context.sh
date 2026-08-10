#!/usr/bin/env bash
# execution_context.sh — synthesized execution context artifact helpers

if [[ -n "${_EXECUTION_CONTEXT_SH_LOADED:-}" ]]; then
  return 0
fi
_EXECUTION_CONTEXT_SH_LOADED=1

_md_section_body() {
  local file="$1"
  local heading="$2"

  [[ -f "$file" ]] || return 0

  awk -v heading="$heading" '
    $0 == heading { capture=1; next }
    capture && /^## / { exit }
    capture { print }
  ' "$file"
}

_md_first_n_lines() {
  local text="$1"
  local max_lines="${2:-0}"

  if [[ "$max_lines" -le 0 ]]; then
    printf '%s\n' "$text"
    return 0
  fi

  printf '%s\n' "$text" | awk -v max="$max_lines" '
    NF == 0 && count == 0 { next }
    {
      print
      count++
      if (count >= max) {
        exit
      }
    }
  '
}

_md_line_value() {
  local file="$1"
  local label="$2"

  [[ -f "$file" ]] || return 0

  awk -v label="$label" '
    index($0, "- **" label "**: ") == 1 {
      sub("^- \\*\\*" label "\\*\\*: ", "")
      print
      exit
    }
  ' "$file"
}

_first_nonempty_text() {
  local candidate

  for candidate in "$@"; do
    if [[ -n "${candidate//[[:space:]]/}" ]]; then
      printf '%s\n' "$candidate"
      return 0
    fi
  done

  return 0
}

_run_requested_text() {
  local run_dir="$1"
  local concept=""
  local requested_outcome=""

  if [[ -f "${run_dir}/meta.json" ]]; then
    concept=$(jq -r '.concept // empty' "${run_dir}/meta.json" 2>/dev/null || true)
  fi
  requested_outcome=$(_md_line_value "${run_dir}/project_context.md" "Requested outcome")

  _first_nonempty_text "$requested_outcome" "$concept"
}

_context_text_matches() {
  local text="$1"
  local regex="$2"

  [[ -n "${text//[[:space:]]/}" ]] || return 1
  printf '%s\n' "$text" | grep -Eqi "$regex"
}

_execution_memory_answered_questions() {
  local file="$1"

  [[ -f "$file" ]] || return 0

  awk '
    function flush_block() {
      if (question != "" && answer != "") {
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", question)
        gsub(/^[[:space:]]+|[[:space:]]+$/, "", answer)
        print "- " question " -> " answer
      }
      question=""
      answer=""
    }

    /^### Q[0-9]+$/ { flush_block(); next }
    /^\*\*Question\*\*: / {
      sub(/^\*\*Question\*\*: /, "")
      question=$0
      next
    }
    /^\*\*Answer\*\*: / {
      sub(/^\*\*Answer\*\*: /, "")
      answer=$0
      next
    }

    END { flush_block() }
  ' "$file"
}

_execution_memory_delivery_target() {
  local run_dir="$1"
  local target_context

  target_context=$(_delivery_target_prompt_markdown "$run_dir")
  [[ -n "${target_context//[[:space:]]/}" ]] || return 0
  printf '%s\n' "$target_context"
}

_execution_memory_queue_rationale() {
  local run_dir="$1"
  local technical_requirements=""
  local discipline_order=""
  local slice_preview=""
  local queue_counts=""
  local flag_summaries=""

  if [[ -f "${run_dir}/development_plan.md" ]]; then
    technical_requirements=$(_md_first_n_lines "$(_md_section_body "${run_dir}/development_plan.md" "## Technical Requirements")" 4)
  fi

  if [[ -f "${run_dir}/disciplines.json" ]]; then
    discipline_order=$(jq -r '
      if length > 0 then
        "- Sequence work in this discipline order: " + (map(.discipline) | join(" -> "))
      else
        empty
      end
    ' "${run_dir}/disciplines.json" 2>/dev/null || true)
  fi

  if [[ -f "${run_dir}/slices.json" ]]; then
    slice_preview=$(jq -r '
      .[0:4]
      | map("- Keep slice scope narrow: [" + .discipline + "] " + .slice)
      | .[]
    ' "${run_dir}/slices.json" 2>/dev/null || true)
  fi

  if [[ -f "${run_dir}/disciplines.json" || -f "${run_dir}/slices.json" || -f "${run_dir}/unapproved_tickets.json" || -f "${run_dir}/tickets.json" ]]; then
    queue_counts=$(jq -nr \
      --argjson disciplines "$(if [[ -f "${run_dir}/disciplines.json" ]]; then jq 'length' "${run_dir}/disciplines.json"; else printf '0'; fi)" \
      --argjson slices "$(if [[ -f "${run_dir}/slices.json" ]]; then jq 'length' "${run_dir}/slices.json"; else printf '0'; fi)" \
      --argjson draft "$(if [[ -f "${run_dir}/unapproved_tickets.json" ]]; then jq 'length' "${run_dir}/unapproved_tickets.json"; else printf '0'; fi)" \
      --argjson final "$(if [[ -f "${run_dir}/tickets.json" ]]; then jq 'length' "${run_dir}/tickets.json"; else printf '0'; fi)" \
      '"- Current queue snapshot: disciplines=\($disciplines), slices=\($slices), draft_tickets=\($draft), approved_tickets=\($final)"' 2>/dev/null || true)
  fi

  if [[ -f "${run_dir}/slice-flags.json" || -f "${run_dir}/ticket-flags.json" ]]; then
    flag_summaries=$(
      {
        [[ -f "${run_dir}/slice-flags.json" ]] && jq -r '.[].flags[]?.summary // empty' "${run_dir}/slice-flags.json" 2>/dev/null
        [[ -f "${run_dir}/ticket-flags.json" ]] && jq -r '.[].flags[]?.summary // empty' "${run_dir}/ticket-flags.json" 2>/dev/null
      } | awk 'NF { seen[$0]=1 } END { for (line in seen) print "- Preserve flagged queue concern: " line }' | head -n 4
    )
  fi

  {
    [[ -n "${technical_requirements//[[:space:]]/}" ]] && printf '%s\n' "$technical_requirements"
    [[ -n "${discipline_order//[[:space:]]/}" ]] && printf '%s\n' "$discipline_order"
    [[ -n "${slice_preview//[[:space:]]/}" ]] && printf '%s\n' "$slice_preview"
    [[ -n "${queue_counts//[[:space:]]/}" ]] && printf '%s\n' "$queue_counts"
    [[ -n "${flag_summaries//[[:space:]]/}" ]] && printf '%s\n' "$flag_summaries"
  }

  return 0
}

_execution_memory_proof_obligations() {
  local run_dir="$1"
  local combined_text=""

  combined_text=$(
    {
      [[ -f "${run_dir}/project_context.md" ]] && cat "${run_dir}/project_context.md"
      [[ -f "${run_dir}/development_plan.md" ]] && cat "${run_dir}/development_plan.md"
    } 2>/dev/null
  )

  [[ -n "${combined_text//[[:space:]]/}" ]] || {
    printf -- '- No additional proof obligations recorded yet.\n'
    return 0
  }

  if printf '%s\n' "$combined_text" | grep -Eqi '(lock|locked|pin|pinned)' \
    && printf '%s\n' "$combined_text" | grep -Eqi '(monitor|display)' \
    && printf '%s\n' "$combined_text" | grep -Eqi '(virtual desktop|desktop switch)' \
    && printf '%s\n' "$combined_text" | grep -Eqi '(windows|win32|com)'; then
    cat <<'EOF'
- Proof obligation: locked monitor remains visually pinned during real Windows virtual desktop switches.
- Do not treat scripted replay, prototype seams, or follow-up notes as sufficient proof for the core desktop-switching behavior.
EOF
    return 0
  fi

  if printf '%s\n' "$combined_text" | grep -Eqi '(virtual desktop|desktop switch|win32|com|registry|run key|autostart|system tray|tray icon|notification area|browser extension|device driver|hardware integration|usb|serial|bluetooth)'; then
    cat <<'EOF'
- Proof obligation: platform-dependent behavior must be proven on the real target runtime, not only through replay seams or stubs.
- Queue shell, packaging, tray, autostart, or UI work behind the first live proof path for the product's differentiator.
EOF
    return 0
  fi

  printf -- '- No additional proof obligations recorded yet.\n'
}

_execution_memory_non_goals() {
  local run_dir="$1"
  local constraints_text=""
  local filtered=""

  constraints_text=$(_md_section_body "${run_dir}/project_context.md" "## Constraints")
  filtered=$(printf '%s\n' "$constraints_text" | awk '
    BEGIN { IGNORECASE=1 }
    /non-goal|out of scope|no backend|no cloud|single local builder workflow|proof-of-concept first/ { print }
  ')

  if [[ -n "${filtered//[[:space:]]/}" ]]; then
    printf '%s\n' "$filtered"
    return 0
  fi

  printf -- '- No explicit non-goals recorded yet.\n'
}

_execution_memory_verification_expectations() {
  local run_dir="$1"
  local expectations=""

  expectations=$(
    {
      printf -- '- Keep every queue item locally verifiable with a concrete runnable or inspectable check.\n'
      printf -- '- Prefer verification that proves the first happy path still works end to end instead of abstract future-proofing.\n'

      if [[ -f "${run_dir}/development_plan.md" ]]; then
        if _context_text_matches "$(_md_section_body "${run_dir}/development_plan.md" "## Technical Requirements")" '(open|import|track|timeline|preview|export)'; then
          printf -- '- Preserve the user-visible path from open/import through edit, preview, and export as the main verification spine.\n'
        fi
      fi

      if [[ -f "${run_dir}/ticket-flags.json" ]]; then
        jq -r '
          [.[].flags[]? | select((.summary // "") | test("verification|scope|overlap|timing"; "i")) | .summary]
          | unique
          | .[0:2][]
          | "- Queue verification watch item: " + .
        ' "${run_dir}/ticket-flags.json" 2>/dev/null || true
      fi
    } | awk 'NF'
  )

  if [[ -n "${expectations//[[:space:]]/}" ]]; then
    printf '%s\n' "$expectations"
  else
    printf -- '- Add concrete local verification expectations as the queue becomes more detailed.\n'
  fi
}

_execution_memory_timeout_results_json() {
  printf '[]'
}

_execution_memory_timing_risk_signals() {
  local run_dir="$1"
  local timeout_results_json='[]'
  local timeout_count=0
  local queue_timing_flags=""

  timeout_results_json=$(_execution_memory_timeout_results_json "$run_dir")
  timeout_count=$(printf '%s' "$timeout_results_json" | jq 'length')

  queue_timing_flags=$(
    {
      if [[ -f "${run_dir}/slice-flags.json" ]]; then
        jq -r '
          [.[].flags[]? | select(.kind == "timing_risk") | "- Current planning timing risk: " + .summary + " — " + .details]
          | unique
          | .[0:3][]
        ' "${run_dir}/slice-flags.json" 2>/dev/null || true
      fi
      if [[ -f "${run_dir}/ticket-flags.json" ]]; then
        jq -r '
          [.[].flags[]? | select(.kind == "timing_risk") | "- Current queue timing risk: " + .summary + " — " + .details]
          | unique
          | .[0:3][]
        ' "${run_dir}/ticket-flags.json" 2>/dev/null || true
      fi
    } | awk 'NF'
  )

  if [[ "$timeout_count" -eq 0 && -z "${queue_timing_flags//[[:space:]]/}" ]]; then
    printf -- '- No prior timeout patterns recorded yet.\n'
    return 0
  fi

  if [[ "$timeout_count" -gt 0 ]]; then
    printf '%s' "$timeout_results_json" | jq -r '
      .[0:4][]
      | "- Prior timeout outcome: run " + .run_id + " ticket #" + .id + " (attempt " + (.attempt | tostring) + "): " + .title
    '

    if printf '%s' "$timeout_results_json" | jq -e 'any(.[]; (.title // "") | test("(preview|playback|scrub|transport)"; "i"))' > /dev/null 2>&1; then
      printf -- '- Timing-risk example: preview or playback synchronization work has timed out before; bias similar tickets upward or split transport/runtime from UI controls.\n'
    fi

    if printf '%s' "$timeout_results_json" | jq -e 'any(.[]; (.title // "") | test("(export|render|status|progress|controls?)"; "i"))' > /dev/null 2>&1; then
      printf -- '- Timing-risk example: export controls or status work with process feedback has timed out before; bias similar tickets upward or split UI from process orchestration.\n'
    fi

    printf -- '- Timing-risk default: tickets that combine controller/runtime wiring with UI or verification should bias larger than the minimum honest size.\n'
  fi

  if [[ -n "${queue_timing_flags//[[:space:]]/}" ]]; then
    printf '%s\n' "$queue_timing_flags"
  fi
}

_write_execution_memory() {
  local run_dir="$1"
  local output_file="${2:-${run_dir}/execution_memory.md}"
  local requested_outcome=""
  local scanned_state=""
  local current_state=""
  local answered_questions=""
  local delivery_target=""
  local queue_rationale=""
  local proof_obligations=""
  local non_goals=""
  local timing_risk_signals=""
  local verification_expectations=""

  requested_outcome=$(_run_requested_text "$run_dir")
  scanned_state=$(_md_line_value "${run_dir}/project_context.md" "Scanned repo state")
  current_state=$(_md_first_n_lines "$(_md_section_body "${run_dir}/project_context.md" "## Current State Notes")" 4)
  answered_questions=$(_md_first_n_lines "$(_execution_memory_answered_questions "${run_dir}/development_plan.md")" 4)
  delivery_target=$(_execution_memory_delivery_target "$run_dir")
  queue_rationale=$(_execution_memory_queue_rationale "$run_dir")
  proof_obligations=$(_execution_memory_proof_obligations "$run_dir")
  non_goals=$(_execution_memory_non_goals "$run_dir")
  timing_risk_signals=$(_execution_memory_timing_risk_signals "$run_dir")
  verification_expectations=$(_execution_memory_verification_expectations "$run_dir")

  {
    printf '# Execution Memory\n\n'

    printf '## Settled Decisions\n\n'
    if [[ -n "${requested_outcome//[[:space:]]/}" ]]; then
      printf -- '- Requested outcome: %s\n' "$requested_outcome"
    fi
    if [[ -n "${scanned_state//[[:space:]]/}" ]]; then
      printf -- '- Current repo state: %s\n' "$scanned_state"
    fi
    if [[ -n "${current_state//[[:space:]]/}" ]]; then
      printf '%s\n' "$current_state"
    fi
    if [[ -n "${answered_questions//[[:space:]]/}" ]]; then
      printf '%s\n' "$answered_questions"
    fi
    if [[ -n "${delivery_target//[[:space:]]/}" ]]; then
      printf '%s\n' "$delivery_target"
    fi
    if [[ -z "${requested_outcome//[[:space:]]/}${scanned_state//[[:space:]]/}${current_state//[[:space:]]/}${answered_questions//[[:space:]]/}${delivery_target//[[:space:]]/}" ]]; then
      printf -- '- No settled decisions recorded yet.\n'
    fi
    printf '\n'

    printf '## Queue Rationale\n\n'
    if [[ -n "${queue_rationale//[[:space:]]/}" ]]; then
      printf '%s\n' "$queue_rationale"
    else
      printf -- '- Queue rationale will accumulate as delegation, slicing, and ticketing artifacts appear.\n'
    fi
    printf '\n'

    printf '## Proof Obligations\n\n'
    printf '%s\n' "$proof_obligations"
    printf '\n'

    printf '## Explicit Non-Goals\n\n'
    printf '%s\n' "$non_goals"
    printf '\n'

    printf '## Timing Risk Signals\n\n'
    printf '%s\n' "$timing_risk_signals"
    printf '\n'

    printf '## Verification Expectations\n\n'
    printf '%s\n' "$verification_expectations"
  } > "$output_file"
}

_ensure_execution_memory() {
  local run_dir="$1"

  _write_execution_memory "$run_dir" "${run_dir}/execution_memory.md"
}
