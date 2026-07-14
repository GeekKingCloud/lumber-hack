#!/usr/bin/env bash
# realign_heuristics.sh — heuristic checks for final queue realign

if [[ -n "${_REALIGN_HEURISTICS_SH_LOADED:-}" ]]; then
  return 0
fi
_REALIGN_HEURISTICS_SH_LOADED=1

_realign_project_classification() {
  local run_dir="$1"
  local classification=""

  if [[ -f "${run_dir}/scan_metadata.json" ]]; then
    classification=$(jq -r '.classification // ""' "${run_dir}/scan_metadata.json" 2>/dev/null | tr -d '\r')
  fi
  if [[ -z "${classification//[[:space:]]/}" ]]; then
    classification=$(_md_line_value "${run_dir}/project_context.md" "Classification")
  fi
  if [[ -z "${classification//[[:space:]]/}" && -f "${run_dir}/project_context.md" ]]; then
    classification=$(grep -Eo '`(greenfield|existing prototype|mature existing system)`' "${run_dir}/project_context.md" | head -n 1 | tr -d '`')
  fi

  printf '%s' "$classification"
}

_realign_scan_missing_foundations_text() {
  local run_dir="$1"

  [[ -f "${run_dir}/scan_metadata.json" ]] || return 0
  jq -r '(.missing_foundations // []) | map(tostring) | join("\n")' "${run_dir}/scan_metadata.json" 2>/dev/null | tr -d '\r'
}

_realign_bootstrap_foundation_missing() {
  local run_dir="$1"
  local context_text="$2"
  local missing_text=""

  missing_text="$(_realign_scan_missing_foundations_text "$run_dir")"
  if [[ -n "${missing_text//[[:space:]]/}" ]]; then
    printf '%s\n' "$missing_text" | grep -Eqi '(no .*?(application runtime|application source tree|desktop runtime|renderer bootstrap|entrypoint|frontend foundation|runnable app|app shell)|missing .*?(runtime|bootstrap|entrypoint|foundation|runnable|app shell)|absent .*?(runtime|bootstrap|entrypoint|foundation|runnable|app shell)|runtime .*?(missing|absent|not chosen|not wired)|bootstrap .*?(missing|absent)|foundation .*?(missing|absent)|executable foundation)'
    return $?
  fi

  printf '%s\n' "$context_text" | grep -Eqi '(no committed application runtime|no application source tree|no desktop runtime|no renderer bootstrap|no .*entrypoint|no frontend foundation|no runnable app|no app shell)'
}

_realign_queue_text_matches() {
  local tickets_json="$1"
  local pattern="$2"
  local discipline="${3:-}"

  printf '%s' "$tickets_json" | jq -e --arg pattern "$pattern" --arg discipline "$discipline" '
    any(.[];
      (($discipline == "") or ((.disciplines // []) | index($discipline) != null))
      and (((.title // "") + "\n" + (.description // "")) | test($pattern; "i"))
    )
  ' > /dev/null 2>&1
}

_realign_ticket_ids_matching() {
  local tickets_json="$1"
  local pattern="$2"
  local discipline="${3:-}"

  printf '%s' "$tickets_json" | jq -c --arg pattern "$pattern" --arg discipline "$discipline" '
    [
      .[] |
      select(
        (($discipline == "") or ((.disciplines // []) | index($discipline) != null))
        and (((.title // "") + "\n" + (.description // "")) | test($pattern; "i"))
      ) |
      .id
    ]
  '
}

_realign_merge_id_arrays() {
  local first_json="$1"
  local second_json="$2"

  jq -nc --argjson first "$first_json" --argjson second "$second_json" '($first + $second) | unique'
}

_realign_append_missing_ticket() {
  local current_json="$1"
  local title="$2"
  local discipline="$3"
  local reason="$4"

  jq -nc \
    --argjson current "$current_json" \
    --arg title "$title" \
    --arg discipline "$discipline" \
    --arg reason "$reason" \
    '$current + [{title: $title, discipline: $discipline, reason: $reason}]'
}

_realign_append_ticket_tweaks() {
  local current_json="$1"
  local ids_json="$2"
  local reason="$3"

  printf '%s' "$current_json" | jq -c \
    --argjson ids "$ids_json" \
    --arg reason "$reason" \
    '. + ($ids | map({id: ., reason: $reason}))'
}

_realign_append_why() {
  local current_json="$1"
  local note="$2"

  jq -nc --argjson current "$current_json" --arg note "$note" '$current + [$note]'
}

_realign_dependency_amendments_json() {
  local draft_file="$1"
  local final_file="$2"
  local justification_file="${3:-}"
  local empty_justification=""

  if [[ -z "$justification_file" || ! -f "$justification_file" ]]; then
    empty_justification=$(mktemp) || return 1
    : > "$empty_justification"
    justification_file="$empty_justification"
  fi

  jq -n --slurpfile draft "$draft_file" --slurpfile final "$final_file" --rawfile justification "$justification_file" '
    def section($ticket; $heading):
      ((try (($ticket.description // "") | capture("(?s)## " + $heading + "\\r?\\n(?<body>.*?)(\\r?\\n## |$)").body) catch "") // "")
      | gsub("\\r\\n"; "\\n") | sub("^[[:space:]]+"; "") | sub("[[:space:]]+$"; "");
    def identity($ticket):
      (($ticket.disciplines // []) | map(ascii_downcase) | sort | join(",")) + "|" + (($ticket.title // "") | ascii_downcase | gsub("\\s+"; " "));
    def gates($ticket):
      ((try (($ticket.description // "") | capture("(?s)## Dependency Gates\\r?\\n(?<body>.*)$").body) catch "") // "");
    def proof($ticket):
      {
        acceptance_criteria: section($ticket; "Acceptance Criteria"),
        local_verification: section($ticket; "Local Verification"),
        verification_contract: section($ticket; "Verification Contract")
      };
    def graph($queue):
      ($queue | map({key:(.id|tostring),value:identity(.)}) | from_entries) as $id_map
      | if (($queue | map(identity(.)) | unique | length) != ($queue | length)) then
          error("duplicate realign ticket identity")
        else [
          $queue[]
          | {
              identity: identity(.),
              title: .title,
              dependencies: ([.dependencies[]? | $id_map[(tostring)]] | sort),
              dependency_gates: gates(.),
              proof_ownership: proof(.)
            }
        ] end;
    ($justification | gsub("\\r\\n"; "\\n") | sub("^[[:space:]]+"; "") | sub("[[:space:]]+$"; "")) as $justification_text
    | (graph($draft[0] // [])) as $before
    | (graph($final[0] // [])) as $after
    | (($before | map(.identity)) + ($after | map(.identity)) | unique | sort) as $identities
    | [
        $identities[] as $identity
        | ([$before[] | select(.identity == $identity)][0] // null) as $old
        | ([$after[] | select(.identity == $identity)][0] // null) as $new
        | if $old == null then
            {kind:"ticket_added",ticket_identity:$identity,before:null,after:$new,reason:"Realign added a new semantic queue scope."}
          elif $new == null then
            {kind:"ticket_removed",ticket_identity:$identity,before:$old,after:null,reason:"Realign removed a draft semantic queue scope."}
          else
            (if ($old.dependencies != $new.dependencies or $old.dependency_gates != $new.dependency_gates) then
              {kind:"dependency_amended",ticket_identity:$identity,before:{dependencies:$old.dependencies,dependency_gates:$old.dependency_gates},after:{dependencies:$new.dependencies,dependency_gates:$new.dependency_gates},reason:"Realign amended prerequisite or completion-gate semantics."}
            else empty end),
            (if $old.proof_ownership != $new.proof_ownership then
              {kind:"proof_ownership_amended",ticket_identity:$identity,before:$old.proof_ownership,after:$new.proof_ownership,reason:"Realign amended acceptance or verification ownership."}
            else empty end)
          end
      ]
    | to_entries
    | map(.value + {
        amendment_id:("realign:" + ((.key + 1) | tostring)),
        justification:(if ($justification_text | length) > 0 then $justification_text else null end),
        justification_source:(if ($justification_text | length) > 0 then "realign-report.md" else null end)
      })
    | if length > 0 and ($justification_text | length) == 0 then
        error("realign amendments require a substantive report")
      else . end
  '
  local status=$?
  [[ -n "$empty_justification" ]] && rm -f "$empty_justification"
  return "$status"
}

_realign_ids_for_ticket_filter() {
  local tickets_json="$1"
  local filter_name="$2"
  local ids='[]'
  local ticket_json=""
  local ticket_id=""

  while IFS= read -r ticket_json; do
    [[ -n "$ticket_json" ]] || continue
    ticket_id=$(printf '%s' "$ticket_json" | jq -r '.id')
    case "$filter_name" in
      requires_verification_contract)
        if _ticket_requires_verification_contract "$ticket_json"; then
          ids=$(jq -nc --argjson current "$ids" --argjson id "$ticket_id" '$current + [$id]')
        fi
        ;;
      requires_phased_proof_coordination)
        if _ticket_promises_live_platform_behavior "$ticket_json"; then
          ids=$(jq -nc --argjson current "$ids" --argjson id "$ticket_id" '$current + [$id]')
        fi
        ;;
      missing_verification_contract)
        if [[ "$(printf '%s' "$(_ticket_verification_contract_json "$ticket_json")" | jq -r '.required')" == 'true' ]] \
          && [[ "$(printf '%s' "$(_ticket_verification_contract_json "$ticket_json")" | jq -r '.section_present')" != 'true' ]]; then
          ids=$(jq -nc --argjson current "$ids" --argjson id "$ticket_id" '$current + [$id]')
        fi
        ;;
      missing_execution_policy)
        if [[ "$(printf '%s' "$(_ticket_execution_policy_json "$ticket_json")" | jq -r '.required')" == 'true' ]] \
          && [[ "$(printf '%s' "$(_ticket_execution_policy_json "$ticket_json")" | jq -r '.section_present')" != 'true' ]]; then
          ids=$(jq -nc --argjson current "$ids" --argjson id "$ticket_id" '$current + [$id]')
        fi
        ;;
      replay_contract_drift)
        if _ticket_promises_live_platform_behavior "$ticket_json" \
          && [[ "$(printf '%s' "$(_ticket_verification_contract_json "$ticket_json")" | jq -r '.completion_mode // ""')" == 'replay_allowed' ]]; then
          ids=$(jq -nc --argjson current "$ids" --argjson id "$ticket_id" '$current + [$id]')
        fi
        ;;
      final_proof_or_packaging)
        if [[ "$(printf '%s' "$ticket_json" | jq -r '
          def owned_scope_text($text):
            [
              ($text | ascii_downcase)
              | splits("[\\n.;,]+|\\b(and|but|however|while|although|whereas)\\b")
              | gsub("^\\s+|\\s+$"; "")
              | select(length > 0)
              | select(
                  test("\\b(do not|does not|must not|should not|cannot|can.?t|never|not responsible for|without|avoid(s|ed|ing)?|exclude(s|d|ing)?|out of scope|outside (this|the) ticket|free of)\\b|^no\\b|\\b(has|have|with|requires?|[a-z]+s?) no\\b")
                  | not
                )
            ]
            | join("\\n");
          def ticket_context_text:
            (
              (
                try ((.description // "") | capture("(?s)## Ticket Context\\n(?<body>.*?)(\\n## |$)").body)
                catch ""
              ) // ""
            );
          (if ((.title // null) | type) == "string" then .title else "" end)
          + "\n"
          + ticket_context_text
          | owned_scope_text(.)
          | test("(\\b(package|packaging|installer|installable|msi|rollout)\\b|zip bundle|\\b(release|publish|ship)\\b[^\\n.]{0,40}\\b(artifact|bundle|build|candidate|package|deployment)\\b|acceptance proof|final acceptance|confirm the repaired behavior|validate the repaired branch|prove the repaired behavior)"; "i")
        ')" == 'true' ]]; then
          ids=$(jq -nc --argjson current "$ids" --argjson id "$ticket_id" '$current + [$id]')
        fi
        ;;
      implementation_adjacent)
        if printf '%s' "$ticket_json" | jq -r '(.title // "") + "\n" + (.description // "")' \
          | grep -Eqi '(autostart|run key|system tray|tray icon|notification area|background app|shell menu|shell ui|tray menu|wire|controller|runtime path|background)'; then
          ids=$(jq -nc --argjson current "$ids" --argjson id "$ticket_id" '$current + [$id]')
        fi
        ;;
    esac
  done < <(printf '%s' "$tickets_json" | jq -c '.[]')

  printf '%s' "$ids" | jq -c 'unique'
}

_realign_ids_missing_dependency_on_any() {
  local tickets_json="$1"
  local ids_json="$2"
  local dependency_ids_json="$3"

  printf '%s' "$tickets_json" | jq -c \
    --argjson ids "$ids_json" \
    --argjson deps "$dependency_ids_json" '
    [
      .[] as $ticket
      | select(($ids | index($ticket.id)) != null)
      | select(($deps | length) > 0)
      | select(([$ticket.dependencies[]? | select($deps | index(.) != null)] | length) == 0)
      | $ticket.id
    ]
  '
}

_realign_ids_with_dependency_on_any() {
  local tickets_json="$1"
  local dependency_ids_json="$2"

  printf '%s' "$tickets_json" | jq -c \
    --argjson deps "$dependency_ids_json" '
    [
      .[]
      | select(([.dependencies[]? | select($deps | index(.) != null)] | length) > 0)
      | .id
    ]
  '
}

_realign_ids_missing_dependency_gate_on_any() {
  local tickets_json="$1"
  local ids_json="$2"
  local dependency_ids_json="$3"
  local required_gate="$4"
  local ids='[]'
  local ticket_json=""
  local ticket_id=""
  local matching_deps_json='[]'
  local dependency_gates_json='{}'
  local gate_value=''
  local gate_match='false'

  while IFS= read -r ticket_json; do
    [[ -n "$ticket_json" ]] || continue
    ticket_id=$(printf '%s' "$ticket_json" | jq -r '.id')
    if [[ "$(printf '%s\n' "$ids_json" | jq --argjson id "$ticket_id" 'index($id) != null')" != 'true' ]]; then
      continue
    fi

    matching_deps_json=$(printf '%s' "$ticket_json" | jq -c --argjson deps "$dependency_ids_json" '[.dependencies[]? as $candidate | select($deps | index($candidate) != null) | ($candidate | tostring)] | unique')
    if [[ "$(printf '%s\n' "$matching_deps_json" | jq 'length')" -eq 0 ]]; then
      continue
    fi

    dependency_gates_json="$(printf '%s\n' "$(_ticket_dependency_gates_json "$ticket_json")" | jq -c '.gates // {}')"
    gate_match='false'
    while IFS= read -r dep_id; do
      dep_id="${dep_id%$'\r'}"
      [[ -n "$dep_id" ]] || continue
      gate_value=$(printf '%s\n' "$dependency_gates_json" | jq -r --arg id "$dep_id" '.[$id] // empty')
      gate_value="${gate_value%$'\r'}"
      if [[ "$gate_value" == "$required_gate" ]] \
        || [[ "$required_gate" == 'implementation_complete' && "$gate_value" == 'fully_complete' ]]; then
        gate_match='true'
        break
      fi
    done < <(printf '%s\n' "$matching_deps_json" | jq -r '.[]')

    if [[ "$gate_match" != 'true' ]]; then
      ids=$(jq -nc --argjson current "$ids" --argjson id "$ticket_id" '$current + [$id]')
    fi
  done < <(printf '%s' "$tickets_json" | jq -c '.[]')

  printf '%s' "$ids" | jq -c 'unique'
}

_realign_frontend_ids_missing_backing_dependency() {
  local tickets_json="$1"
  local ui_pattern="$2"
  local backing_pattern="$3"

  printf '%s' "$tickets_json" | jq -c --arg ui "$ui_pattern" --arg backing "$backing_pattern" '
    [
      ([ .[] |
        select(
          ((.disciplines // []) | map(ascii_downcase) | (index("core") != null or index("architecture") != null))
          and (((.title // "") + "\n" + (.description // "")) | test($backing; "i"))
        ) |
        .id
      ]) as $backing_ids
      | .[] |
      select(
        ((.disciplines // []) | index("Frontend") != null)
        and (((.title // "") + "\n" + (.description // "")) | test($ui; "i"))
        and ($backing_ids | length) > 0
        and ([.dependencies[]? | select($backing_ids | index(.) != null)] | length) == 0
      ) |
      .id
    ]
  '
}

_realign_timing_risk_recommendations() {
  local tickets_json="$1"

  printf '%s' "$tickets_json" | jq -c '
    def owned_scope_text($text):
      [
        ($text | ascii_downcase)
        | splits("[\\n.;,]+|\\b(and|but|however|while|although|whereas)\\b")
        | gsub("^\\s+|\\s+$"; "")
        | gsub("^[-*]\\s+"; "")
        | select(length > 0)
        | select(
            test("\\b(do not|does not|must not|should not|cannot|can.?t|never|not responsible for|without|avoid(s|ed|ing)?|exclude(s|d|ing)?|out of scope|outside (this|the) ticket|free of)\\b|^no\\b|\\b(has|have|with|requires?|[a-z]+s?) no\\b")
            | not
          )
      ]
      | join("\\n");

    def ticket_context_text($ticket):
      (
        (
          try (($ticket.description // "") | capture("(?s)## Ticket Context\\n(?<body>.*?)(\\n## |$)").body)
          catch ""
        ) // ""
      );

    def ticket_scope_text($ticket):
      (
        (if (($ticket.title // null) | type) == "string" then $ticket.title else "" end)
        + "\n"
        + ticket_context_text($ticket)
      ) | owned_scope_text(.);

    def ticket_scope_identity($ticket):
      (if (
        (($ticket.disciplines // null) | type) == "array"
        and all($ticket.disciplines[]; type == "string")
      ) then
        ($ticket.disciplines | map(ascii_downcase) | sort | join(","))
      else
        ""
      end) as $disciplines
      | (ticket_context_text($ticket) | ascii_downcase | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "")) as $context
      | if (($disciplines | length) > 0 and ($context | length) > 0) then
          $disciplines + "|" + $context
        else
          ""
        end;

    def workflow_scope_text($ticket):
      (
        (if (($ticket.title // null) | type) == "string" then $ticket.title else "" end)
        + "\n"
        + ticket_context_text($ticket)
      ) | ascii_downcase;

    def size_rank($size):
      ({"XS": 0, "S": 1, "M": 2, "L": 3, "XL": 4}[(if (($size // null) | type) == "string" then $size else "M" end) | ascii_upcase]) // 2;

    def size_name($rank):
      ["XS", "S", "M", "L", "XL"][$rank];

    def workflow_markers($text):
      [
        if ($text | test("(open|load|import|ingest|capture|collect|select|upload|input|intake)")) then "input" else empty end,
        if ($text | test("(search|filter|sort|browse|list|discover|lookup|query)")) then "discovery" else empty end,
        if ($text | test("(view|display|visual|dashboard|report|chart|table|screen|page)")) then "display" else empty end,
        if ($text | test("(create|edit|update|modify|configure|manage|compose|author|approve|workflow)")) then "mutation" else empty end,
        if ($text | test("(run|execute|process|calculate|transform|sync|integrat|generate|orchestrat|pipeline|job|worker|preview|playback|trigger)")) then "processing" else empty end,
        if ($text | test("(review|test|verify|validate|audit|inspect|simulate)")) then "validation" else empty end,
        if ($text | test("(save|publish|deploy|release|deliver|archive|download|output|export)")) then "delivery" else empty end
      ] | unique;

    def has_ui_surface_terms($text):
      (
        $text
        | test("(\\bui\\b|\\bwindow\\b|\\bdialog\\b|\\bscreen\\b|\\beditor\\b|user-visible|user-facing|visual surface|\\bpanel\\b|\\btoolbar\\b|\\bmenu\\b|\\bform\\b|\\bbutton\\b|controls?|dashboard|page|view|drag-and-drop)")
      );

    def has_owned_runtime_integration($text):
      (
        $text
        | test("((wire|connect|integrat|bind|route|hand off|invoke|call|drive|trigger|back(ed)? by|own)[^\\n.]{0,100}(controller|service|adapter|backend|api|store|domain|queue|orchestrat|backing implementation|preview behavior|export pipeline|render (path|pipeline)|external (command|process)|external [a-z0-9_-]+ process|subprocess|child process)|(controller|service|adapter|backend|api|store|domain|queue|orchestrat|backing implementation|preview behavior|export pipeline|render (path|pipeline)|external (command|process)|external [a-z0-9_-]+ process|subprocess|child process)[^\\n.]{0,100}(wire|connect|integrat|bind|route|invoke|drive|trigger|own))")
      );

    def timing_reasons($text):
      [
        if (
          has_ui_surface_terms($text)
          and has_owned_runtime_integration($text)
        ) then
          "it owns user-facing UI plus explicit runtime integration"
        else
          empty
        end,
        if ($text | test("(\\basync|background (job|worker|process|task)|progress (updates?|reporting|tracking|state)|retr(y|ies|ying)|cancel(l?ation|able)?|live status( updates?| messages?)?|status updates?)")) then
          "it owns explicit asynchronous lifecycle handling"
        else
          empty
        end,
        if (
          ($text | test("((orchestrat|spawn|launch|manage|supervise|stream|communicat)[^\\n.]{0,80}(subprocess|external process|external [a-z0-9_-]+ process|child process|external command)|(subprocess|external process|external [a-z0-9_-]+ process|child process|external command)[^\\n.]{0,80}(orchestrat|spawn|launch|manage|supervise|stream|communicat))"))
          and ($text | test("(test harness|verification harness|integration tests?|end-to-end tests?|smoke harness|test fixture)"))
        ) then
          "it owns external-process orchestration plus its verification harness"
        else
          empty
        end
      ] | unique;

    [
      .[] as $ticket
      | (ticket_scope_text($ticket)) as $scope_text
      | (ticket_scope_identity($ticket)) as $scope_identity
      | (workflow_scope_text($ticket)) as $workflow_scope_text
      | (workflow_markers($workflow_scope_text)) as $workflow_markers
      | (timing_reasons($scope_text)) as $timing_reasons
      | (size_rank($ticket.size)) as $current_rank
      | if (
          (($workflow_markers | length) >= 2)
          and ($workflow_scope_text | test("(multiple (workflow|endpoints?|surfaces?|screens?|views?|commands?)|shared[^\\n.]{0,80}(screen|view|ui|control|workflow)|same (screen|view|interface)|end-to-end|(combines|both)[^\\n.]{0,80}(workflow|endpoints?|screens?|views?|commands?)|(preview|playback)[^\\n.]{0,120}\\band\\b[^\\n.]{0,120}export|export[^\\n.]{0,120}\\band\\b[^\\n.]{0,120}(preview|playback))"))
          and ($workflow_scope_text | test("(\\bcontrols?\\b|\\bui\\b|\\bwindow\\b|\\bdialog\\b|\\bworkflow\\b|\\bscreen\\b|\\bview\\b|\\bwire\\b|\\bconnect\\b)"))
          and (($workflow_scope_text | test("(do not|keep).*?(workflow|endpoints?|screens?|views?|wire|wiring|connect).*?out of this ticket")) | not)
        ) then
          {
            id: $ticket.id,
            reason: "Split this ticket instead of upsizing it because it spans multiple workflow endpoints.",
            split_instead_of_upsize: true
          }
        elif (($timing_reasons | length) > 0 and ($scope_identity | length) > 0 and $current_rank < 3) then
          ([$current_rank + 1, 3] | min) as $target_rank
          | select($target_rank > $current_rank)
          | {
              id: $ticket.id,
              ticket_title: (if (($ticket.title // null) | type) == "string" then $ticket.title else "" end),
              scope_identity: $scope_identity,
              reason: (
                "Increase size from "
                + ((if (($ticket.size // null) | type) == "string" then $ticket.size else "M" end) | ascii_upcase)
                + " to "
                + size_name($target_rank)
                + " because "
                + (($timing_reasons | join("; ")) + ".")
              ),
              size_only: true,
              new_size: size_name($target_rank)
            }
        else
          empty
        end
    ]
  '
}

_realign_apply_size_only_repairs() {
  local tickets_file="$1"
  local original_findings_json="$2"
  local tickets_json=""
  local size_tweaks_json=""
  local final_timing_tweaks_json=""
  local patched_json=""
  local size_tweaks_file=""
  local final_timing_tweaks_file=""

  [[ -f "$tickets_file" ]] || return 0

  tickets_json=$(cat "$tickets_file")
  size_tweaks_json=$(printf '%s' "$original_findings_json" | jq -c '[.tickets_to_tweak[]? | select((.size_only // false) == true and ((.new_size // "") | length) > 0)]')
  final_timing_tweaks_json=$(_realign_timing_risk_recommendations "$tickets_json")
  size_tweaks_file=$(mktemp)
  final_timing_tweaks_file=$(mktemp)
  printf '%s' "$size_tweaks_json" > "$size_tweaks_file"
  printf '%s' "$final_timing_tweaks_json" > "$final_timing_tweaks_file"

  patched_json=$(printf '%s' "$tickets_json" | jq \
    --slurpfile tweak_data "$size_tweaks_file" \
    --slurpfile final_timing_data "$final_timing_tweaks_file" '
    def size_rank($size):
      ({"XS": 0, "S": 1, "M": 2, "L": 3, "XL": 4}[(if (($size // null) | type) == "string" then $size else "M" end) | ascii_upcase]) // 2;

    def size_name($rank):
      ["XS", "S", "M", "L", "XL"][$rank];

    def ticket_context_text($ticket):
      (
        (
          try (($ticket.description // "") | capture("(?s)## Ticket Context\\n(?<body>.*?)(\\n## |$)").body)
          catch ""
        ) // ""
      );

    def ticket_scope_identity($ticket):
      (if (
        (($ticket.disciplines // null) | type) == "array"
        and all($ticket.disciplines[]; type == "string")
      ) then
        ($ticket.disciplines | map(ascii_downcase) | sort | join(","))
      else
        ""
      end) as $disciplines
      | (ticket_context_text($ticket) | ascii_downcase | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "")) as $context
      | if (($disciplines | length) > 0 and ($context | length) > 0) then
          $disciplines + "|" + $context
        else
          ""
        end;

    ($tweak_data[0] // []) as $tweaks
    | ($final_timing_data[0] // []) as $final_timing_tweaks
    | . as $tickets
    | map(
      . as $ticket
      | (ticket_scope_identity($ticket)) as $scope_identity
      | [$tweaks[]? | select((.scope_identity // "") == $scope_identity)] as $matching_tweaks
      | [$final_timing_tweaks[]? | select((.size_only // false) == true and (.scope_identity // "") == $scope_identity)] as $matching_final_tweaks
      | [$tickets[] | select(ticket_scope_identity(.) == $scope_identity)] as $matching_tickets
      | ([size_rank($matching_tweaks[0].new_size), 3] | min) as $target_rank
      | if (
          ($scope_identity | length) > 0
          and ($matching_tweaks | length) == 1
          and ($matching_final_tweaks | length) == 1
          and ($matching_tickets | length) == 1
          and size_rank(.size) < $target_rank
        ) then
          .size = size_name($target_rank)
        else
          .
        end
    )
  ')
  rm -f "$size_tweaks_file" "$final_timing_tweaks_file"

  printf '%s\n' "$patched_json" > "$tickets_file"
}

_realign_limited_edit_issues() {
  local draft_file="$1"
  local candidate_file="$2"
  local findings_json="$3"
  local findings_file=""

  findings_file=$(mktemp)
  printf '%s' "$findings_json" > "$findings_file"

  jq -nr \
    --slurpfile draft "$draft_file" \
    --slurpfile candidate "$candidate_file" \
    --slurpfile findings "$findings_file" '
    def without_dependency_gates:
      if type == "string" then
        sub("(?s)\\r?\\n## Dependency Gates\\r?\\n.*$"; "")
      else
        ""
      end;

    def limited_edit_finding:
      ((.size_only // false) == true)
      or (
        ((.split_instead_of_upsize // false) != true)
        and ((.reason // "") | test("Add a dependency on|Add a ## Dependency Gates section"))
        and (((.reason // "") | test("Verification Contract|Execution Policy|replay|Split this ticket|missing ticket|backing workflow"; "i")) | not)
      );

    def ticket_context_text($ticket):
      (
        (
          try (($ticket.description // "") | capture("(?s)## Ticket Context\\n(?<body>.*?)(\\n## |$)").body)
          catch ""
        ) // ""
      );

    def ticket_scope_identity($ticket):
      (if (
        (($ticket.disciplines // null) | type) == "array"
        and all($ticket.disciplines[]; type == "string")
      ) then
        ($ticket.disciplines | map(ascii_downcase) | sort | join(","))
      else
        ""
      end) as $disciplines
      | (ticket_context_text($ticket) | ascii_downcase | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "")) as $context
      | if (($disciplines | length) > 0 and ($context | length) > 0) then
          $disciplines + "|" + $context
        else
          ""
        end;

    ($draft[0] // []) as $draft_queue
    | ($candidate[0] // []) as $candidate_queue
    | ($findings[0].tickets_to_tweak // []) as $tweaks
    | [
        $tweaks[]
        | select(limited_edit_finding)
        | . as $tweak
        | .id as $id
        | ([$draft_queue[] | select(.id == $id)][0] // null) as $id_before
        | (($tweak.scope_identity // "") as $recorded_scope
           | if ($recorded_scope | length) > 0 then $recorded_scope else ticket_scope_identity($id_before) end) as $scope_identity
        | ([$draft_queue[] | select(ticket_scope_identity(.) == $scope_identity)]) as $draft_scope_matches
        | ([$candidate_queue[] | select(ticket_scope_identity(.) == $scope_identity)]) as $candidate_scope_matches
        | (if (($scope_identity | length) > 0 and ($draft_scope_matches | length) == 1) then
             $draft_scope_matches[0]
           else
             $id_before
           end) as $before
        | (if (($scope_identity | length) > 0 and ($candidate_scope_matches | length) == 1) then
             $candidate_scope_matches[0]
           elif ($scope_identity | length) == 0 then
             ([$candidate_queue[] | select(.id == $id)][0] // null)
           else
             null
           end) as $after
        | if $before == null then
            empty
          elif $after == null then
            "Ticket #\($id) was removed even though its findings permit only size, dependency, or dependency-gate edits."
          elif (($tweak.size_only // false) == true and ($after.size != $before.size and $after.size != ($tweak.new_size // ""))) then
            "Ticket #\($id) changed size outside its allowed draft or deterministic target size."
          elif (($before | del(.id, .size, .dependencies, .description)) != ($after | del(.id, .size, .dependencies, .description))) then
            "Ticket #\($id) changed fields outside its allowed size, dependency, or dependency-gate edit budget."
          elif (($before.description | without_dependency_gates) != ($after.description | without_dependency_gates)) then
            "Ticket #\($id) changed description content outside ## Dependency Gates despite a limited edit budget."
          else
            empty
          end
      ]
    | unique
    | .[]
  '
  local status=$?
  rm -f "$findings_file"
  return "$status"
}

_realign_heuristic_recommendations() {
  local run_dir="$1"
  local tickets_json="$2"
  local include_size_recommendations="${3:-true}"
  local original_findings_json="${4:-}"
  local classification=""
  local context_text=""
  local missing_json='[]'
  local tweak_json='[]'
  local why_json='[]'
  local timing_tweaks_json='[]'
  local original_size_scope_ids_json='[]'
  local safely_applied_size_scope_ids_json='[]'
  local original_size_scope_ids_file=""
  local safely_applied_size_scope_ids_file=""
  local proof_sensitive_ids='[]'
  local missing_contract_ids='[]'
  local missing_execution_policy_ids='[]'
  local replay_drift_ids='[]'
  local packaging_ids='[]'
  local downstream_proof_dep_ids='[]'
  local implementation_gate_ids='[]'
  local implementation_missing_gate_ids='[]'
  local final_missing_dep_ids='[]'
  local final_gate_ids='[]'
  local missing_file=""
  local tweak_file=""
  local why_file=""
  local bootstrap_needed=0
  local bootstrap_present=0

  classification=$(_realign_project_classification "$run_dir")
  context_text=$(cat "${run_dir}/project_context.md" 2>/dev/null || true)

  if [[ "$classification" == "greenfield" ]]; then
    if _realign_bootstrap_foundation_missing "$run_dir" "$context_text"; then
      bootstrap_needed=1
    fi

    if _realign_queue_text_matches "$tickets_json" '(bootstrap|scaffold|app shell|desktop shell|renderer bootstrap|entrypoint|set up .*shell|create .*shell|initialize .*app|runnable .*app|build wiring)'; then
      bootstrap_present=1
    fi

    if [[ "$bootstrap_needed" -eq 1 && "$bootstrap_present" -eq 0 ]]; then
      missing_json=$(_realign_append_missing_ticket \
        "$missing_json" \
        "Bootstrap Runnable App Shell" \
        "Architecture" \
        "The repo is classified as greenfield and the scan says runtime or renderer bootstrap is still missing, but the queue does not contain a concrete runnable shell/bootstrap slice.")
      why_json=$(_realign_append_why \
        "$why_json" \
        "Deterministic check: greenfield repos with no runtime or renderer bootstrap should carry an executable foundation ticket before the queue is treated as ready.")
    fi
  fi

  local ui_runtime_pattern='(controller|runtime|service|adapter|integration|backend|api|store|domain|process|job|worker|queue|orchestrat|synchron|persist|database|data flow|external command|subprocess|child process|command)'
  local ui_surface_pattern='(ui|window|dialog|screen|editor|user-visible|user-facing|visual surface|panel|toolbar|menu|form|button|control|dashboard|page|view|drag-and-drop)'
  local backing_runtime_ids='[]'
  local ui_runtime_ids='[]'
  local missing_backing_dep_ids='[]'

  ui_runtime_ids=$(printf '%s' "$tickets_json" | jq -c --arg ui "$ui_surface_pattern" --arg runtime "$ui_runtime_pattern" '
    [
      .[] |
      select(
        ((.disciplines // []) | index("Frontend") != null)
        and (((.title // "") + "\n" + (.description // "")) | test($ui; "i"))
        and (((.title // "") + "\n" + (.description // "")) | test($runtime; "i"))
      ) |
      .id
    ]
  ')
  backing_runtime_ids=$(printf '%s' "$tickets_json" | jq -c --arg runtime "$ui_runtime_pattern" '
    [
      .[] |
      select(
        ((.disciplines // []) | index("Frontend") == null)
        and (((.title // "") + "\n" + (.description // "")) | test($runtime; "i"))
      ) |
      .id
    ]
  ')
  if [[ "$(printf '%s' "$ui_runtime_ids" | jq 'length')" -gt 0 ]]; then
    if [[ "$(printf '%s' "$backing_runtime_ids" | jq 'length')" -eq 0 ]]; then
      missing_json=$(_realign_append_missing_ticket \
        "$missing_json" \
        "Add Backing Workflow Implementation" \
        "Core" \
        "The queue includes user-facing workflow/runtime surface work, but no non-UI ticket owns the backing service, state, controller, or integration path.")
      why_json=$(_realign_append_why \
        "$why_json" \
        "Deterministic check: user-facing workflow tickets should not count as complete coverage unless a non-UI backing implementation ticket owns the runtime path.")
    else
      missing_backing_dep_ids=$(_realign_ids_missing_dependency_on_any "$tickets_json" "$ui_runtime_ids" "$backing_runtime_ids")
      if [[ "$(printf '%s' "$missing_backing_dep_ids" | jq 'length')" -gt 0 ]]; then
        tweak_json=$(_realign_append_ticket_tweaks \
          "$tweak_json" \
          "$missing_backing_dep_ids" \
          "Add a dependency on the backing workflow/runtime implementation so user-facing surface work does not outrun the runtime path.")
        why_json=$(_realign_append_why \
          "$why_json" \
          "Deterministic check: user-facing workflow tickets should depend on the queue's non-UI runtime counterpart when one exists.")
      fi
    fi
  fi


  timing_tweaks_json=$(_realign_timing_risk_recommendations "$tickets_json")
  if [[ "$include_size_recommendations" != 'true' ]]; then
    if [[ -n "$original_findings_json" ]]; then
      original_size_scope_ids_json=$(printf '%s' "$original_findings_json" | jq -c '
        [.tickets_to_tweak[]? | select((.size_only // false) == true) | (.scope_identity // "") | select(length > 0)]
        | group_by(.)
        | map(select(length == 1) | .[0])
      ')
      original_size_scope_ids_file=$(mktemp)
      printf '%s' "$original_size_scope_ids_json" > "$original_size_scope_ids_file"
      safely_applied_size_scope_ids_json=$(printf '%s' "$tickets_json" | jq -c \
        --slurpfile original_scope_data "$original_size_scope_ids_file" '
        def ticket_context_text($ticket):
          (
            (
              try (($ticket.description // "") | capture("(?s)## Ticket Context\\n(?<body>.*?)(\\n## |$)").body)
              catch ""
            ) // ""
          );
        def ticket_scope_identity($ticket):
          (if (
            (($ticket.disciplines // null) | type) == "array"
            and all($ticket.disciplines[]; type == "string")
          ) then
            ($ticket.disciplines | map(ascii_downcase) | sort | join(","))
          else
            ""
          end) as $disciplines
          | (ticket_context_text($ticket) | ascii_downcase | gsub("\\s+"; " ") | sub("^ "; "") | sub(" $"; "")) as $context
          | if (($disciplines | length) > 0 and ($context | length) > 0) then
              $disciplines + "|" + $context
            else
              ""
            end;
        ($original_scope_data[0] // []) as $original_scope_ids
        | . as $tickets
        | [
          $original_scope_ids[] as $scope_identity
          | select(([$tickets[] | select(ticket_scope_identity(.) == $scope_identity)] | length) == 1)
          | $scope_identity
        ]
      ')
      rm -f "$original_size_scope_ids_file"
      safely_applied_size_scope_ids_file=$(mktemp)
      printf '%s' "$safely_applied_size_scope_ids_json" > "$safely_applied_size_scope_ids_file"
      timing_tweaks_json=$(printf '%s' "$timing_tweaks_json" | jq -c --slurpfile original_scope_data "$safely_applied_size_scope_ids_file" '
        ($original_scope_data[0] // []) as $original_scope_ids
        |
        [
          .[] as $tweak
          | select(
              ($tweak.size_only // false) != true
              or (($original_scope_ids | index($tweak.scope_identity // "")) == null)
            )
          | $tweak
        ]
      ')
      rm -f "$safely_applied_size_scope_ids_file"
    else
      timing_tweaks_json=$(printf '%s' "$timing_tweaks_json" | jq -c '[.[] | select((.size_only // false) != true)]')
    fi
  fi
  if [[ "$(printf '%s' "$timing_tweaks_json" | jq 'length')" -gt 0 ]]; then
    tweak_json=$(_tickets_merge_arrays "$tweak_json" "$timing_tweaks_json")
    why_json=$(_realign_append_why \
      "$why_json" \
      "Deterministic check: tickets with owned timing-risk signals may be upsized by one tier, while tickets spanning multiple workflow endpoints should be split instead of hidden behind a larger size.")
  fi

  proof_sensitive_ids=$(_realign_ids_for_ticket_filter "$tickets_json" 'requires_phased_proof_coordination')
  if [[ "$(printf '%s' "$proof_sensitive_ids" | jq 'length')" -gt 0 ]]; then
    missing_contract_ids=$(_realign_ids_for_ticket_filter "$tickets_json" 'missing_verification_contract')
    missing_execution_policy_ids=$(_realign_ids_for_ticket_filter "$tickets_json" 'missing_execution_policy')
    replay_drift_ids=$(_realign_ids_for_ticket_filter "$tickets_json" 'replay_contract_drift')
    packaging_ids=$(_realign_ids_for_ticket_filter "$tickets_json" 'final_proof_or_packaging')
    downstream_proof_dep_ids=$(_realign_ids_with_dependency_on_any "$tickets_json" "$proof_sensitive_ids")
    implementation_gate_ids=$(jq -nc \
      --argjson downstream "$downstream_proof_dep_ids" \
      --argjson final "$packaging_ids" \
      --argjson proof "$proof_sensitive_ids" \
      '($downstream - $final - $proof)')

    if [[ "$(printf '%s' "$missing_contract_ids" | jq 'length')" -gt 0 ]]; then
      tweak_json=$(_realign_append_ticket_tweaks \
        "$tweak_json" \
        "$missing_contract_ids" \
        "Add a ## Verification Contract section because this ticket depends on live platform behavior or target-runtime proof.")
      why_json=$(_realign_append_why \
        "$why_json" \
        "Deterministic check: proof-sensitive tickets need an explicit Verification Contract so later execution can fail closed on missing target-runtime proof.")
    fi

    if [[ "$(printf '%s' "$missing_execution_policy_ids" | jq 'length')" -gt 0 ]]; then
      tweak_json=$(_realign_append_ticket_tweaks \
        "$tweak_json" \
        "$missing_execution_policy_ids" \
        "Add a ## Execution Policy section so this proof-sensitive ticket runs as one phased unit instead of a monolithic pass/fail blob.")
      why_json=$(_realign_append_why \
        "$why_json" \
        "Deterministic check: proof-sensitive tickets must declare phased execution policy so implementation-complete work can be handled honestly before final proof is settled.")
    fi

    if [[ "$(printf '%s' "$replay_drift_ids" | jq 'length')" -gt 0 ]]; then
      tweak_json=$(_realign_append_ticket_tweaks \
        "$tweak_json" \
        "$replay_drift_ids" \
        "This ticket promises live platform behavior, so its Verification Contract cannot allow replay-only proof. Require target_runtime_required or rename/split the ticket into an honest prototype seam.")
      why_json=$(_realign_append_why \
        "$why_json" \
        "Deterministic check: semantic drift is not allowed when a ticket title or body promises live platform behavior but the verification contract only allows replay proof.")
    fi

    if [[ "$(printf '%s' "$packaging_ids" | jq 'length')" -gt 0 ]]; then
      final_missing_dep_ids=$(_realign_ids_missing_dependency_on_any "$tickets_json" "$packaging_ids" "$proof_sensitive_ids")
      if [[ "$(printf '%s' "$final_missing_dep_ids" | jq 'length')" -gt 0 ]]; then
        tweak_json=$(_realign_append_ticket_tweaks \
          "$tweak_json" \
          "$final_missing_dep_ids" \
          "Add a dependency on the upstream proof-sensitive ticket so packaging or final-proof work cannot outrun the core proof.")
      fi
      final_gate_ids=$(_realign_ids_missing_dependency_gate_on_any "$tickets_json" "$packaging_ids" "$proof_sensitive_ids" 'fully_complete')
      if [[ "$(printf '%s' "$final_gate_ids" | jq 'length')" -gt 0 ]]; then
        tweak_json=$(_realign_append_ticket_tweaks \
          "$tweak_json" \
          "$final_gate_ids" \
          "Add a ## Dependency Gates section that requires the proof-sensitive dependency to reach fully_complete before this packaging or final-proof work starts.")
      fi
      why_json=$(_realign_append_why \
        "$why_json" \
        "Deterministic check: packaging, installer, rollout, and final-proof work must wait for fully_complete proof-sensitive dependencies.")
    fi

    if [[ "$(printf '%s' "$implementation_gate_ids" | jq 'length')" -gt 0 ]]; then
      implementation_missing_gate_ids=$(_realign_ids_missing_dependency_gate_on_any "$tickets_json" "$implementation_gate_ids" "$proof_sensitive_ids" 'implementation_complete')
      if [[ "$(printf '%s' "$implementation_missing_gate_ids" | jq 'length')" -gt 0 ]]; then
        tweak_json=$(_realign_append_ticket_tweaks \
          "$tweak_json" \
          "$implementation_missing_gate_ids" \
          "Add a ## Dependency Gates section that explicitly unlocks this downstream work at implementation_complete for the proof-sensitive dependency it builds on.")
        why_json=$(_realign_append_why \
          "$why_json" \
          "Deterministic check: downstream implementation-adjacent work that can safely proceed before final proof must declare implementation_complete dependency gates explicitly.")
      fi
    fi
  fi

  missing_file=$(mktemp)
  tweak_file=$(mktemp)
  why_file=$(mktemp)
  printf '%s' "$missing_json" > "$missing_file"
  printf '%s' "$tweak_json" > "$tweak_file"
  printf '%s' "$why_json" > "$why_file"

  jq -nc \
    --slurpfile missing_data "$missing_file" \
    --slurpfile tweak_data "$tweak_file" \
    --slurpfile why_data "$why_file" \
    '($missing_data[0] // []) as $missing
    | ($tweak_data[0] // []) as $tweak
    | ($why_data[0] // []) as $why
    |
    {
      missing_tickets_to_add: ($missing | unique_by(.title + "|" + .discipline)),
      tickets_to_tweak: (
        $tweak
        | group_by(.id)
        | map(
            . as $group
            | reduce $group[] as $item (
                {id: $group[0].id, _reasons: []};
                ._reasons += [$item.reason]
                | if (($item.size_only // false) == true) then
                    .size_only = true
                    | .new_size = ($item.new_size // .new_size)
                    | .ticket_title = ($item.ticket_title // .ticket_title)
                    | .scope_identity = ($item.scope_identity // .scope_identity)
                  else
                    .
                  end
                | if (($item.split_instead_of_upsize // false) == true) then
                    .split_instead_of_upsize = true
                  else
                    .
                  end
              )
            | .reason = (._reasons | unique | join(" "))
            | del(._reasons)
          )
      ),
      why: ($why | unique)
    }'
  local status=$?
  rm -f "$missing_file" "$tweak_file" "$why_file"
  return "$status"
}
