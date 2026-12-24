#!/usr/bin/env bats
# tests/unit/tickets.bats — tests for funcs/tickets.sh helpers

load '../helpers/setup.bash'

setup() {
  setup_project
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
}

teardown() {
  teardown_project
}

@test "_discipline_slug normalizes mixed-case labels" {
  run _discipline_slug "QA / Automation"
  [ "$status" -eq 0 ]
  [ "$output" = "qa-automation" ]
}

@test "_ticket_timing_risk_flags_json ignores incidental browser runtime and asset status words" {
  run _ticket_timing_risk_flags_json '{
    "id": 1,
    "title": "Add Responsive Fist Cursor Asset",
    "description": "## Project Context\nKnock on Wood is a tiny static browser interaction.\n\n## Ticket Context\nAdd a fist cursor image for the plank button, keep the component free of runtime requests, and record the asset redistribution status.\n\n## Acceptance Criteria\n- The cursor appears over the plank.\n- The asset license is documented.\n\n## Local Verification\n- Run the focused browser component test command.",
    "disciplines": ["Frontend"],
    "type": "Task",
    "size": "M",
    "priority": "P1",
    "dependencies": []
  }'
  [ "$status" -eq 0 ]
  [[ "$(echo "$output" | jq -c .)" == "[]" ]]
}

@test "_ticket_timing_risk_flags_json reports one owned-complexity flag" {
  run _ticket_timing_risk_flags_json '{
    "id": 1,
    "title": "Build Export Controls",
    "description": "## Project Context\nTrackShift is a local desktop app.\n\n## Ticket Context\nCreate the export controls UI, wire it to the export controller, and stream progress updates with retry and cancellation while the controller runs.\n\n## Acceptance Criteria\n- Export works.\n- Cancellation works.\n\n## Local Verification\n- Run focused export tests.",
    "disciplines": ["Frontend"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": []
  }'
  [ "$status" -eq 0 ]
  [[ "$(echo "$output" | jq 'length')" -eq 1 ]]
  [[ "$(echo "$output" | jq -r '.[0].details')" == *"user-facing UI plus explicit runtime integration"* ]]
  [[ "$(echo "$output" | jq -r '.[0].details')" == *"explicit asynchronous lifecycle handling"* ]]
}

@test "_ticket_timing_risk_flags_json recognizes owned external-process harness work" {
  run _ticket_timing_risk_flags_json '{
    "id": 1,
    "title": "Orchestrate Media Probe Process",
    "description": "## Project Context\nTrackShift probes media locally.\n\n## Ticket Context\nOrchestrate the external FFmpeg process and build an integration test harness for success, timeout, and malformed output.\n\n## Acceptance Criteria\n- Probe output is parsed.\n- Failures are reported.\n\n## Local Verification\n- Run focused probe tests.",
    "disciplines": ["Core"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": []
  }'
  [ "$status" -eq 0 ]
  [[ "$(echo "$output" | jq 'length')" -eq 1 ]]
  [[ "$(echo "$output" | jq -r '.[0].details')" == *"external-process orchestration plus its verification harness"* ]]
}

@test "_ticket_timing_risk_flags_json ignores excluded ownership clauses" {
  run _ticket_timing_risk_flags_json '{
    "id": 1,
    "title": "Polish Export Controls",
    "description": "## Project Context\nTrackShift has an existing export path.\n\n## Ticket Context\nPolish the export controls UI, but do not wire a controller; must not add async progress; no retry behavior; work without cancellation; avoid background jobs; never call the backend API; this ticket is not responsible for live service integration; the component calls no external command; external process orchestration is excluded; subprocess handling is out of scope; the adapter stays outside this ticket; keep the component free of live status updates.\n\n## Acceptance Criteria\n- Existing controls are polished.\n\n## Local Verification\n- Run focused UI tests.",
    "disciplines": ["Frontend"],
    "type": "Task",
    "size": "S",
    "priority": "P2",
    "dependencies": []
  }'
  [ "$status" -eq 0 ]
  [[ "$(echo "$output" | jq -c .)" == "[]" ]]
}

@test "_ticket_timing_risk_flags_json preserves positive ownership beside an exclusion" {
  run _ticket_timing_risk_flags_json '{
    "id": 1,
    "title": "Build Export Controls",
    "description": "## Project Context\nTrackShift exports locally.\n\n## Ticket Context\nBuild the export controls UI and wire it to the export controller, but do not spawn or manage a child process.\n\n## Acceptance Criteria\n- Export controls invoke the controller.\n\n## Local Verification\n- Run focused controller tests.",
    "disciplines": ["Frontend"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": []
  }'
  [ "$status" -eq 0 ]
  [[ "$(echo "$output" | jq 'length')" -eq 1 ]]
  [[ "$(echo "$output" | jq -r '.[0].details')" == *"user-facing UI plus explicit runtime integration"* ]]
  [[ "$(echo "$output" | jq -r '.[0].details')" != *"external-process orchestration"* ]]
}

@test "_slice_flag_groups_for_json ignores excluded timing ownership clauses" {
  run _slice_flag_groups_for_json '[{
    "discipline": "Frontend",
    "slice": "Build Shared Export Screen",
    "context": "Create a shared export screen and controls, but do not wire a controller; must not add async progress; never call the backend API; this slice is not responsible for service integration; it calls no external command; external process orchestration is out of scope."
  }]'
  [ "$status" -eq 0 ]
  [[ "$(echo "$output" | jq '[.[].flags[] | select(.kind == "timing_risk")] | length')" -eq 0 ]]
}

@test "_slice_flag_groups_for_json preserves positive timing ownership beside an exclusion" {
  run _slice_flag_groups_for_json '[{
    "discipline": "Frontend",
    "slice": "Build Shared Export Screen",
    "context": "Create a shared export screen and controls and wire them to the export controller, but external process orchestration is excluded."
  }]'
  [ "$status" -eq 0 ]
  [[ "$(echo "$output" | jq '[.[].flags[] | select(.kind == "timing_risk")] | length')" -eq 1 ]]
}

@test "_ticket_result_contract_issues reports malformed overlap ids without aborting" {
  result_json='{
    "ticket": {
      "id": 1,
      "title": "Review Browser Proof",
      "description": "## Project Context\nA browser feature exists.\n\n## Ticket Context\nReview its proof ownership.\n\n## Acceptance Criteria\n- Ownership is explicit.\n- Existing behavior remains covered.\n\n## Local Verification\n- Run `npm test`.",
      "disciplines": ["QA"],
      "type": "Task",
      "size": "S",
      "priority": "P2",
      "dependencies": []
    },
    "flags": [{
      "kind": "overlap",
      "summary": "Malformed owner references",
      "details": "The coding-agent response used the wrong ticket_ids shape.",
      "ticket_ids": "not-an-array"
    }]
  }'

  run _ticket_result_contract_issues "$result_json" "QA" 1 '[]'
  [ "$status" -eq 0 ]
  [[ "$output" == *"ticket_ids must be an array of numbers"* ]]
}

@test "_ticket_result_contract_issues reports non-object flag members without aborting" {
  result_json='{
    "ticket": {
      "id": 1,
      "title": "Review Browser Proof",
      "description": "## Project Context\nA browser feature exists.\n\n## Ticket Context\nReview its proof ownership.\n\n## Acceptance Criteria\n- Ownership is explicit.\n- Existing behavior remains covered.\n\n## Local Verification\n- Run `npm test`.",
      "disciplines": ["QA"],
      "type": "Task",
      "size": "S",
      "priority": "P2",
      "dependencies": []
    },
    "flags": [1, "not-an-object"]
  }'

  run _ticket_result_contract_issues "$result_json" "QA" 1 '[]'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Every flag must include valid kind, summary, and details"* ]]
}

@test "_ticket_timing_risk_flags_json tolerates a malformed ticket title" {
  run _ticket_timing_risk_flags_json '{
    "id": 1,
    "title": 99,
    "description": "## Project Context\nInvalid agent output.\n\n## Ticket Context\nA narrow fallback ticket.\n\n## Acceptance Criteria\n- Contract repair remains possible.\n\n## Local Verification\n- Not applicable for malformed output.",
    "disciplines": ["QA"],
    "type": "Task",
    "size": "S",
    "priority": "P2",
    "dependencies": []
  }'
  [ "$status" -eq 0 ]
  [[ "$(echo "$output" | jq -c .)" == "[]" ]]
}

@test "_ticket_timing_risk_flags_json preserves JSON when ticket context is missing" {
  run _ticket_timing_risk_flags_json '{
    "id": 1,
    "title": "Malformed Draft",
    "description": "The agent omitted all required description sections.",
    "disciplines": ["Frontend"],
    "type": "Task",
    "size": "S",
    "priority": "P2",
    "dependencies": []
  }'
  [ "$status" -eq 0 ]
  [[ "$(echo "$output" | jq -c .)" == "[]" ]]
}

@test "_tickets_merge_arrays appends ticket arrays" {
  run _tickets_merge_arrays '[{"id":1}]' '[{"id":2}]'
  [ "$status" -eq 0 ]
  [[ "$(echo "$output" | jq 'length')" -eq 2 ]]
}

@test "required slice dependencies replace agent dependencies and strip stale gates" {
  ticket='{"id":3,"title":"Three","description":"## Ticket Context\nThree.\n\n## Dependency Gates\n- 99: fully_complete","dependencies":[99]}'
  run _ticket_apply_required_dependencies "$ticket" '[1,2]'
  [ "$status" -eq 0 ]
  [[ "$(printf '%s' "$output" | jq -c '.dependencies')" == '[1,2]' ]]
  [[ "$output" != *"Dependency Gates"* ]]
}

@test "required slice dependencies preserve valid completion gates" {
  ticket='{"id":3,"title":"Three","description":"## Ticket Context\nThree.\n\n## Dependency Gates\n\n- 1: implementation_complete\n- 2: fully_complete\n- 99: fully_complete","dependencies":[1,2,99]}'
  run _ticket_apply_required_dependencies "$ticket" '[1,2]'
  [ "$status" -eq 0 ]
  jq -e '.dependencies == [1,2]' <<< "$output" > /dev/null
  [[ "$output" == *"- 1: implementation_complete"* ]]
  [[ "$output" == *"- 2: fully_complete"* ]]
  [[ "$output" != *"99: fully_complete"* ]]
}

@test "slice graph assigns stable shell-owned ids and ignores injected graph fields" {
  candidates='[
    {"discipline":"Core","slice":"Second","context":"second","slice_id":"slice-2","depends_on_slices":["slice-1"]},
    {"discipline":"Architecture","slice":"First","context":"first","slice_id":"slice-1","depends_on_slices":[]},
    {"discipline":"Frontend","slice":"Third","context":"third","depends_on_slices":["slice-2"]}
  ]'
  assigned="$(_slices_assign_ids "$candidates")"
  [[ "$(printf '%s' "$assigned" | jq -c '[.[].slice_id]')" == '["slice-1","slice-2","slice-3"]' ]]
  [[ "$(printf '%s' "$assigned" | jq -c '[.[].candidate_ordinal]')" == '[0,1,2]' ]]
  jq -e 'all(.[]; .slice_role == "implementation" and .depends_on_slices == [] and .acceptance_for == [])' <<< "$assigned" > /dev/null
}

@test "slice graph rejects unknown references and dependency cycles" {
  unknown='[{"slice_id":"slice-1","candidate_ordinal":0,"discipline":"Core","slice":"One","context":"one","slice_role":"implementation","acceptance_for":[],"depends_on_slices":["slice-99"]}]'
  run _slices_graph_contract_issues "$unknown"
  [ "$status" -eq 0 ]
  [[ "$output" == *"existing slice_id"* ]]

  cycle='[
    {"slice_id":"slice-1","candidate_ordinal":0,"discipline":"Core","slice":"One","context":"one","slice_role":"implementation","acceptance_for":[],"depends_on_slices":["slice-2"]},
    {"slice_id":"slice-2","candidate_ordinal":1,"discipline":"Core","slice":"Two","context":"two","slice_role":"implementation","acceptance_for":[],"depends_on_slices":["slice-1"]}
  ]'
  run _slices_graph_contract_issues "$cycle"
  [ "$status" -eq 0 ]
  [[ "$output" == *"dependency cycle"* ]]
}

@test "slice graph rejects transitive edges and reduction keeps direct frontier" {
  graph='[
    {"slice_id":"slice-1","candidate_ordinal":0,"discipline":"Core","slice":"One","context":"one","slice_role":"implementation","acceptance_for":[],"depends_on_slices":[]},
    {"slice_id":"slice-2","candidate_ordinal":1,"discipline":"Core","slice":"Two","context":"two","slice_role":"implementation","acceptance_for":[],"depends_on_slices":["slice-1"]},
    {"slice_id":"slice-3","candidate_ordinal":2,"discipline":"Core","slice":"Three","context":"three","slice_role":"implementation","acceptance_for":[],"depends_on_slices":["slice-1","slice-2"]}
  ]'
  run _slices_graph_contract_issues "$graph"
  [ "$status" -eq 0 ]
  [[ "$output" == *"redundant transitive edges"* ]]
  [[ "$(_slices_transitive_reduce "$graph" | jq -c '.[2].depends_on_slices')" == '["slice-2"]' ]]
}

@test "acceptance frontier uses full implementation graph reachability" {
  graph='[
    {"slice_id":"slice-1","candidate_ordinal":0,"discipline":"Core","slice":"One","context":"one","slice_role":"implementation","acceptance_for":[],"depends_on_slices":[]},
    {"slice_id":"slice-2","candidate_ordinal":1,"discipline":"Core","slice":"Two","context":"two","slice_role":"implementation","acceptance_for":[],"depends_on_slices":["slice-1"]},
    {"slice_id":"slice-3","candidate_ordinal":2,"discipline":"Core","slice":"Three","context":"three","slice_role":"implementation","acceptance_for":[],"depends_on_slices":["slice-2"]},
    {"slice_id":"slice-4","candidate_ordinal":3,"discipline":"Frontend","slice":"Four","context":"four","slice_role":"implementation","acceptance_for":[],"depends_on_slices":["slice-1"]},
    {"slice_id":"slice-5","candidate_ordinal":4,"discipline":"QA","slice":"Accept","context":"accept","slice_role":"acceptance","acceptance_for":["slice-1","slice-2","slice-3","slice-4"],"depends_on_slices":["slice-3","slice-4"]}
  ]'
  run _slices_graph_contract_issues "$graph"
  [ "$status" -eq 0 ]
  [ -z "$output" ]

  sparse="$(printf '%s' "$graph" | jq '.[4].depends_on_slices=["slice-2","slice-4"]')"
  run _slices_graph_contract_issues "$sparse"
  [ "$status" -eq 0 ]
  [[ "$output" == *"maximal acceptance_for frontier"* ]]
}

@test "acceptance scope rejects acceptance-of-acceptance ownership" {
  graph='[
    {"slice_id":"slice-1","candidate_ordinal":0,"discipline":"Core","slice":"One","context":"one","slice_role":"implementation","acceptance_for":[],"depends_on_slices":[]},
    {"slice_id":"slice-2","candidate_ordinal":1,"discipline":"Core","slice":"Two","context":"two","slice_role":"implementation","acceptance_for":[],"depends_on_slices":[]},
    {"slice_id":"slice-3","candidate_ordinal":2,"discipline":"QA","slice":"Accept One","context":"accept one","slice_role":"acceptance","acceptance_for":["slice-1","slice-2"],"depends_on_slices":["slice-1","slice-2"]},
    {"slice_id":"slice-4","candidate_ordinal":3,"discipline":"QA","slice":"Accept Two","context":"accept two","slice_role":"acceptance","acceptance_for":["slice-1","slice-3"],"depends_on_slices":["slice-1","slice-3"]}
  ]'
  run _slices_graph_contract_issues "$graph"
  [ "$status" -eq 0 ]
  [[ "$output" == *"only for implementation slices"* ]]
}

@test "implementation slices cannot depend on acceptance slices" {
  graph='[
    {"slice_id":"slice-1","candidate_ordinal":0,"discipline":"Core","slice":"One","context":"one","slice_role":"implementation","acceptance_for":[],"depends_on_slices":["slice-3"]},
    {"slice_id":"slice-2","candidate_ordinal":1,"discipline":"Frontend","slice":"Two","context":"two","slice_role":"implementation","acceptance_for":[],"depends_on_slices":[]},
    {"slice_id":"slice-3","candidate_ordinal":2,"discipline":"QA","slice":"Accept","context":"accept","slice_role":"acceptance","acceptance_for":["slice-1","slice-2"],"depends_on_slices":["slice-1","slice-2"]}
  ]'
  run _slices_graph_contract_issues "$graph"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Implementation slices cannot depend on acceptance slices"* ]]
}

@test "linked graph preserves candidate planning flags" {
  manifest="$(mktemp)"
  candidates="$(mktemp)"
  printf '%s\n' '{"flags":[{"discipline":"Core","slice":"One","flags":[]}]}' > "$manifest"
  printf '%s\n' '[{"discipline":"Core","slice":"One","flags":[{"kind":"scope_risk","summary":"Keep","details":"Preserve this planning concern."}]}]' > "$candidates"

  ! _slice_graph_preserves_candidate_flags "$manifest" "$candidates"
  jq --slurpfile candidates "$candidates" '.flags=$candidates[0]' "$manifest" > "${manifest}.tmp"
  mv "${manifest}.tmp" "$manifest"
  _slice_graph_preserves_candidate_flags "$manifest" "$candidates"
  rm -f "$manifest" "$candidates"
}

@test "slice graph helpers handle large contexts without argv expansion" {
  graph_file="$(mktemp)"
  # Keep the payload above Windows' 32 KiB argv boundary without turning this
  # safety regression into a large-graph performance test.
  jq -n '[range(0; 2) as $i | {
    slice_id:("slice-" + (($i + 1) | tostring)),
    candidate_ordinal:$i,
    discipline:"Core",
    slice:("Large " + (($i + 1) | tostring)),
    context:("x" * 18000),
    slice_role:"implementation",
    acceptance_for:[],
    depends_on_slices:(if $i == 0 then [] else [("slice-" + ($i | tostring))] end)
  }]' > "$graph_file"
  graph="$(cat "$graph_file")"
  rm -f "$graph_file"

  run _slices_graph_contract_issues "$graph" "$graph"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  empty_flags="[]"
  flags="$(_slice_link_flag_groups_from_result "$graph" "$empty_flags")"
  [[ "$(printf '%s' "$flags" | jq 'length')" -eq 2 ]]
}

@test "large ticket normalization and slice projection avoid argv expansion" {
  slice="$(jq -nc '{slice_id:"slice-2",context:("x" * 36000),depends_on_slices:["slice-1"]}')"
  sources='[{"id":1,"slice_id":"slice-1","discipline":"Core","slice":"One"}]'
  tickets='[{"id":1,"title":"One"}]'

  run _slice_dependency_ticket_ids "$slice" "$sources" "$tickets"
  [ "$status" -eq 0 ]
  jq -e '. == [1]' <<< "$output" > /dev/null

  result="$(jq -nc '{ticket:{id:2,title:"Large",description:("y" * 36000),dependencies:[99]},flags:[{kind:"scope_risk",summary:"Keep",details:"Keep flag"}]}')"
  run _ticket_result_apply_required_dependencies "$result" '[1]'
  [ "$status" -eq 0 ]
  jq -e '.ticket.dependencies == [1] and (.ticket.description | length) == 36000 and (.flags | length) == 1' <<< "$output" > /dev/null
}

@test "slice graph manifest binds semantic inputs and requires the complete artifact family" {
  run_dir="$TEST_PROJECT_DIR/.lumber-hack/runs/001"
  mkdir -p "$run_dir"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" "$run_dir/project_context.md"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" "$run_dir/development_plan.md"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/delivery-target.json" "$run_dir/delivery-target.json"
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/execution_memory.md" "$run_dir/execution_memory.md"
  seed_linked_slice_graph "$run_dir"
  digest="$(_slices_graph_input_digest "$run_dir/slice-candidates.json" "$run_dir/slice-candidate-flags.json" "$run_dir")"

  cp "$run_dir/project_context.md" "$run_dir/project_context.original"
  printf '\nChanged project context.\n' >> "$run_dir/project_context.md"
  changed_digest="$(_slices_graph_input_digest "$run_dir/slice-candidates.json" "$run_dir/slice-candidate-flags.json" "$run_dir")"
  [ "$changed_digest" != "$digest" ]
  ! jq -e --arg digest "$changed_digest" '.input_digest == $digest' "$run_dir/slice-graph.json" > /dev/null
  mv "$run_dir/project_context.original" "$run_dir/project_context.md"

  cp "$run_dir/development_plan.md" "$run_dir/development_plan.original"
  printf '\nChanged development plan.\n' >> "$run_dir/development_plan.md"
  changed_digest="$(_slices_graph_input_digest "$run_dir/slice-candidates.json" "$run_dir/slice-candidate-flags.json" "$run_dir")"
  [ "$changed_digest" != "$digest" ]
  ! jq -e --arg digest "$changed_digest" '.input_digest == $digest' "$run_dir/slice-graph.json" > /dev/null
  mv "$run_dir/development_plan.original" "$run_dir/development_plan.md"

  cp "$run_dir/development_plan.md" "$run_dir/development_plan.original"
  sed -E 's/^- \*\*Run ID\*\*: .*/- **Run ID**: 999/' "$run_dir/development_plan.original" > "$run_dir/development_plan.md"
  run_id_only_digest="$(_slices_graph_input_digest "$run_dir/slice-candidates.json" "$run_dir/slice-candidate-flags.json" "$run_dir")"
  [ "$run_id_only_digest" = "$digest" ]
  mv "$run_dir/development_plan.original" "$run_dir/development_plan.md"

  cp "$run_dir/delivery-target.json" "$run_dir/delivery-target.original"
  jq '.product_type += " changed"' "$run_dir/delivery-target.json" > "$run_dir/delivery-target.tmp" && mv "$run_dir/delivery-target.tmp" "$run_dir/delivery-target.json"
  changed_digest="$(_slices_graph_input_digest "$run_dir/slice-candidates.json" "$run_dir/slice-candidate-flags.json" "$run_dir")"
  [ "$changed_digest" != "$digest" ]
  ! jq -e --arg digest "$changed_digest" '.input_digest == $digest' "$run_dir/slice-graph.json" > /dev/null
  mv "$run_dir/delivery-target.original" "$run_dir/delivery-target.json"

  cp "$run_dir/delivery-target.json" "$run_dir/delivery-target.original"
  jq '.source.project_context_file="elsewhere/context.md" | .source.development_plan_file="elsewhere/plan.md"' \
    "$run_dir/delivery-target.json" > "$run_dir/delivery-target.tmp" && mv "$run_dir/delivery-target.tmp" "$run_dir/delivery-target.json"
  path_only_digest="$(_slices_graph_input_digest "$run_dir/slice-candidates.json" "$run_dir/slice-candidate-flags.json" "$run_dir")"
  [ "$path_only_digest" = "$digest" ]
  mv "$run_dir/delivery-target.original" "$run_dir/delivery-target.json"

  cp "$run_dir/slice-graph-execution-memory.md" "$run_dir/slice-graph-execution-memory.original"
  printf '\nChanged graph execution memory.\n' >> "$run_dir/slice-graph-execution-memory.md"
  changed_digest="$(_slices_graph_input_digest "$run_dir/slice-candidates.json" "$run_dir/slice-candidate-flags.json" "$run_dir")"
  [ "$changed_digest" != "$digest" ]
  ! jq -e --arg digest "$changed_digest" '.input_digest == $digest' "$run_dir/slice-graph.json" > /dev/null
  mv "$run_dir/slice-graph-execution-memory.original" "$run_dir/slice-graph-execution-memory.md"

  _slices_graph_artifacts_valid "$run_dir"
  jq '.[0].context="drift"' "$run_dir/slices.json" > "$run_dir/slices.tmp" && mv "$run_dir/slices.tmp" "$run_dir/slices.json"
  ! _slices_graph_artifacts_valid "$run_dir"
  jq '.slices' "$run_dir/slice-graph.json" > "$run_dir/slices.json"
  rm "$run_dir/slice-graph.json"
  ! _slices_graph_artifacts_valid "$run_dir"
  rm "$run_dir/slice-candidates.json"
  ! _slices_graph_artifacts_valid "$run_dir"
  jq '.slices' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slice-graph.json" > "$run_dir/slices.json"
  rm -f "$run_dir/slice-candidate-state.json" "$run_dir/slice-graph.json" "$run_dir/slice-candidates.json"
  printf '[]\n' > "$run_dir/slice-candidate-flags.json"
  ! _slices_graph_artifacts_valid "$run_dir"
}

@test "_tickets_prune_invalid_dependency_gates handles large ticket queues" {
  queue_file="$(mktemp)"
  {
    printf '['
    for i in {1..12}; do
      [[ "$i" -gt 1 ]] && printf ','
      printf '{"id":%s,"title":"Ticket %s","description":"## Project Context\\n' "$i" "$i"
      printf '%*s' 3500 '' | tr ' ' A
      printf '\\n\\n## Dependency Gates\\n- 1: implementation_complete\\n- 99: implementation_complete","disciplines":["Architecture"],"type":"Task","size":"S","priority":"P2","dependencies":[1]}'
    done
    printf ']'
  } > "$queue_file"
  queue_json="$(cat "$queue_file")"
  rm -f "$queue_file"

  run _tickets_prune_invalid_dependency_gates "$queue_json"
  [ "$status" -eq 0 ]
  [[ "$(printf '%s\n' "$output" | jq 'length')" -eq 12 ]]
  [[ "$(printf '%s\n' "$output" | jq -r '.[0].description')" != *"99: implementation_complete"* ]]
}

@test "_tickets_max_id returns the highest id" {
  run _tickets_max_id '[{"id":2},{"id":9}]'
  [ "$status" -eq 0 ]
  [ "$output" = "9" ]
}

@test "_tickets_queue_contract_issues rejects non-canonical disciplines" {
  run _tickets_queue_contract_issues '[
    {
      "id": 1,
      "title": "Create Test Harness",
      "description": "## Project Context\nTrackShift needs a test harness.\n\n## Ticket Context\nSet up baseline validation.\n\n## Acceptance Criteria\n- A minimal harness exists.\n\n## Local Verification\n- Run the harness locally.",
      "disciplines": ["Quality Assurance"],
      "type": "Task",
      "size": "M",
      "priority": "P1",
      "dependencies": []
    }
  ]'
  [ "$status" -eq 0 ]
  [[ "$output" == *"non-canonical disciplines"* ]]
}

@test "_slice_result_contract_issues rejects empty discipline slice output" {
  run _slice_result_contract_issues '{"slices":[],"flags":[]}' "Frontend"
  [ "$status" -eq 0 ]
  [[ "$output" == *"at least one Frontend slice"* ]]
}

@test "_slice_result_contract_issues reports non-object flag members without aborting" {
  result_json='{
    "slices": [{"discipline":"Frontend","slice":"Build plank","context":"Build the plank control."}],
    "flags": [1, "not-an-object"]
  }'

  run _slice_result_contract_issues "$result_json" "Frontend"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Every flag must include valid kind, summary, details, and slice"* ]]
}

@test "_tickets_renumber_dependency_safe_order reorders forward dependencies and rewrites ids" {
  run _tickets_renumber_dependency_safe_order '[
    {
      "id": 1,
      "title": "Bootstrap Runnable App Shell",
      "description": "## Project Context\nNeed a runnable shell.\n\n## Ticket Context\nCreate the shell.\n\n## Acceptance Criteria\n- App shell exists.",
      "disciplines": ["Architecture"],
      "type": "Feature",
      "size": "S",
      "priority": "P1",
      "dependencies": []
    },
    {
      "id": 2,
      "title": "Create Playback Controls",
      "description": "## Project Context\nNeed playback controls.\n\n## Ticket Context\nCreate playback UI.\n\n## Acceptance Criteria\n- Controls exist.",
      "disciplines": ["Frontend"],
      "type": "Feature",
      "size": "S",
      "priority": "P1",
      "dependencies": [3]
    },
    {
      "id": 3,
      "title": "Implement Preview Playback Pipeline",
      "description": "## Project Context\nNeed a preview pipeline.\n\n## Ticket Context\nCreate preview backing logic.\n\n## Acceptance Criteria\n- Preview path exists.",
      "disciplines": ["Core"],
      "type": "Feature",
      "size": "M",
      "priority": "P1",
      "dependencies": [1]
    }
  ]'
  [ "$status" -eq 0 ]
  [[ "$(echo "$output" | jq -r '.[0].title')" == "Bootstrap Runnable App Shell" ]]
  [[ "$(echo "$output" | jq -r '.[1].title')" == "Implement Preview Playback Pipeline" ]]
  [[ "$(echo "$output" | jq -r '.[2].title')" == "Create Playback Controls" ]]
  [[ "$(echo "$output" | jq -c '[.[].id]')" == "[1,2,3]" ]]
  [[ "$(echo "$output" | jq -c '.[0].dependencies')" == "[]" ]]
  [[ "$(echo "$output" | jq -c '.[1].dependencies')" == "[1]" ]]
  [[ "$(echo "$output" | jq -c '.[2].dependencies')" == "[2]" ]]
}

@test "_tickets_renumber_dependency_safe_order reports missing dependency blockers" {
  run_output_file="$(mktemp)"
  if _tickets_renumber_dependency_safe_order '[
    {
      "id": 1,
      "dependencies": [99]
    }
  ]' > "$run_output_file"; then
    status=0
  else
    status=$?
  fi
  run_output="$(cat "$run_output_file")"
  rm -f "$run_output_file"
  [ "$status" -eq 1 ]
  [ "$TICKETS_RENUMBER_FAILURE_REASON" = "missing_dependency" ]
  [[ "$(echo "$TICKETS_RENUMBER_BLOCKED_TICKET_IDS" | jq -c 'sort')" == "[1]" ]]
  [[ "$(echo "$TICKETS_RENUMBER_REMAINING_DEP_IDS" | jq -c 'sort')" == "[99]" ]]
  [ -z "$run_output" ]
}

@test "_tickets_renumber_dependency_safe_order reports dependency cycles and blockers" {
  run_output_file="$(mktemp)"
  if _tickets_renumber_dependency_safe_order '[
    {
      "id": 1,
      "dependencies": [2]
    },
    {
      "id": 2,
      "dependencies": [1]
    }
  ]' > "$run_output_file"; then
    status=0
  else
    status=$?
  fi
  run_output="$(cat "$run_output_file")"
  rm -f "$run_output_file"
  [ "$status" -eq 1 ]
  [ "$TICKETS_RENUMBER_FAILURE_REASON" = "dependency_cycle" ]
  [[ "$(echo "$TICKETS_RENUMBER_BLOCKED_TICKET_IDS" | jq -c 'sort')" == "[1,2]" ]]
  [[ "$(echo "$TICKETS_RENUMBER_REMAINING_DEP_IDS" | jq -c 'sort')" == "[1,2]" ]]
  [ -z "$run_output" ]
}

@test "_single_ticket_contract_issues rejects out-of-order description sections" {
  run _single_ticket_contract_issues '{
    "id": 1,
    "title": "Order Sensitive Ticket",
    "description": "## Acceptance Criteria\n- A local behavior works.\n- It is testable.\n\n## Project Context\nOrder should be fixed.\n\n## Ticket Context\nOwn the slice.\n\n## Local Verification\n- Verify behavior.",
    "disciplines": ["Architecture"],
    "type": "Task",
    "size": "M",
    "priority": "P2",
    "dependencies": []
  }' Architecture 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"Ticket description quality requires all sections"* || "$output" == *"exact order"* ]]
}

@test "_single_ticket_contract_issues rejects too few concrete acceptance criteria bullets" {
  run _single_ticket_contract_issues '{
    "id": 1,
    "title": "Acceptance Criteria Ticket",
    "description": "## Project Context\nTrackShift proof of concept.\n\n## Ticket Context\nCapture the selected slice.\n\n## Acceptance Criteria\n- Do the slice.\n\n## Local Verification\n- Run quick smoke check.",
    "disciplines": ["Frontend"],
    "type": "Task",
    "size": "S",
    "priority": "P2",
    "dependencies": []
  }' Frontend 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"at least 2 concrete Acceptance Criteria"* ]]
}

@test "_single_ticket_contract_issues rejects placeholder local verification" {
  run _single_ticket_contract_issues '{
    "id": 1,
    "title": "Verification Ticket",
    "description": "## Project Context\nTrackShift proof of concept.\n\n## Ticket Context\nCapture the selected slice.\n\n## Acceptance Criteria\n- The slice is implemented.\n- Data flows are wired.\n\n## Local Verification\n- TBD",
    "disciplines": ["Core"],
    "type": "Feature",
    "size": "S",
    "priority": "P2",
    "dependencies": []
  }' Core 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"Local Verification"* ]]
}

@test "_single_ticket_contract_issues requires a verification contract for proof-sensitive tickets" {
  run _single_ticket_contract_issues '{
    "id": 1,
    "title": "Implement Monitor Locking Logic",
    "description": "## Project Context\nLockingGlass must keep a locked monitor pinned during Windows desktop switching.\n\n## Ticket Context\nImplement the COM-backed monitor-lock behavior and react to virtual desktop switches for locked displays.\n\n## Acceptance Criteria\n- Locked monitors stay pinned during Windows virtual desktop switches.\n- The implementation reacts to display and desktop switch events.\n\n## Local Verification\n- Run a local smoke path that exercises the monitor-lock workflow.",
    "disciplines": ["Core"],
    "type": "Feature",
    "size": "L",
    "priority": "P0",
    "dependencies": []
  }' Core 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"Proof-sensitive tickets require a ## Verification Contract section"* ]]
}

@test "_single_ticket_contract_issues rejects replay-only proof for live platform tickets" {
  run _single_ticket_contract_issues '{
    "id": 1,
    "title": "Install Windows Autostart Integration",
    "description": "## Project Context\nLockingGlass needs a real Windows autostart path for the tray app.\n\n## Ticket Context\nWrite the Run-key autostart integration so the background app launches on Windows sign-in.\n\n## Acceptance Criteria\n- The autostart path writes the expected current-user Run entry.\n- The tray app relaunches through the installed autostart path.\n\n## Local Verification\n- Run the autostart command locally and inspect the configured output or registry probe.\n\n## Verification Contract\n- Completion Mode: replay_allowed\n- Target Runtime: windows\n- Required Proof:\n  - Prove the autostart flow works on the live Windows runtime.\n- Disallowed Substitutions:\n  - scripted replay",
    "disciplines": ["Architecture"],
    "type": "Task",
    "size": "M",
    "priority": "P1",
    "dependencies": []
  }' Architecture 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"cannot set Verification Contract Completion Mode to replay_allowed"* ]]
}

@test "_single_ticket_contract_issues requires an execution policy for proof-sensitive tickets" {
  run _single_ticket_contract_issues '{
    "id": 1,
    "title": "Implement Monitor Locking Logic",
    "description": "## Project Context\nLockingGlass must keep a locked monitor pinned during Windows desktop switching.\n\n## Ticket Context\nImplement the COM-backed monitor-lock behavior and react to virtual desktop switches for locked displays.\n\n## Acceptance Criteria\n- Locked monitors stay pinned during Windows virtual desktop switches.\n- The implementation reacts to display and desktop switch events.\n\n## Local Verification\n- Run a local smoke path that exercises the monitor-lock workflow.\n\n## Verification Contract\n- Completion Mode: target_runtime_required\n- Target Runtime: windows\n- Required Proof:\n  - Prove locked monitor behavior stays pinned during real Windows virtual desktop switches.\n- Disallowed Substitutions:\n  - scripted replay",
    "disciplines": ["Core"],
    "type": "Feature",
    "size": "L",
    "priority": "P0",
    "dependencies": []
  }' Core 1
  [ "$status" -eq 0 ]
  [[ "$output" == *"Proof-sensitive tickets require a ## Execution Policy section"* ]]
}

@test "_single_ticket_contract_issues rejects dependency gates that reference non-dependencies" {
  run _single_ticket_contract_issues '{
    "id": 2,
    "title": "Wire Tray App To Live Controller",
    "description": "## Project Context\nLockingGlass should wire the tray flow to the live monitor-lock controller.\n\n## Ticket Context\nConnect the background tray app to the real controller once the monitor-lock implementation exists.\n\n## Acceptance Criteria\n- The tray app talks to the live controller path.\n- The tray flow no longer depends on the prototype seam.\n\n## Local Verification\n- Run the background app locally and verify it reaches the live controller path.\n\n## Verification Contract\n- Completion Mode: target_runtime_required\n- Target Runtime: windows\n- Required Proof:\n  - Prove the tray flow uses the live Windows controller path.\n- Disallowed Substitutions:\n  - scripted replay\n\n## Execution Policy\n- Ticket Model: single_ticket_phased\n- Continue Policy: allow_non_proof_dependents\n- Proof Auto-Repair Attempts: 1\n\n## Dependency Gates\n- 99: implementation_complete",
    "disciplines": ["Architecture"],
    "type": "Feature",
    "size": "M",
    "priority": "P1",
    "dependencies": [1]
  }' Architecture 2
  [ "$status" -eq 0 ]
  [[ "$output" == *"Dependency Gates can only reference ticket dependencies already listed on the ticket"* ]]
}

@test "_tickets_prune_invalid_dependency_gates removes gate lines for non-dependencies" {
  run _tickets_prune_invalid_dependency_gates '[
    {
      "id": 2,
      "title": "Downstream",
      "description": "## Project Context\nContext.\n\n## Ticket Context\nTicket.\n\n## Acceptance Criteria\n- Works.\n\n## Local Verification\n- Run tests.\n\n## Dependency Gates\n- 1: implementation_complete\n- 99: fully_complete",
      "disciplines": ["Core"],
      "type": "Task",
      "size": "S",
      "priority": "P1",
      "dependencies": [1]
    }
  ]'
  [ "$status" -eq 0 ]
  [[ "$output" == *"1: implementation_complete"* ]]
  [[ "$output" != *"99: fully_complete"* ]]
}

@test "renumber maps each gate to its original prerequisite, never to a newly occupied ID" {
  run _tickets_renumber_dependency_safe_order '[
    {"id":1,"dependencies":[2]}, {"id":2,"dependencies":[]},
    {"id":8,"dependencies":[1,2],"description":"## Notes\r\n- 1: fully_complete\r\n## Dependency Gates\r\n- 1: implementation_complete\r\n  - 2: fully_complete\r\n- 3: fully_complete"}]'
  [ "$status" -eq 0 ]
  jq -e '.[2].dependencies == [2,1] and (.[2].description | startswith("## Notes\r\n- 1: fully_complete"))' <<< "$output"
  gates=$(_ticket_dependency_gates_json "$(jq '.[2]' <<< "$output")")
  jq -e '.gates == {"2":"implementation_complete","1":"fully_complete"}' <<< "$gates"
}

@test "invalid dependency gate shows the literal syntax instead of running it" {
  run _ticket_dependency_gate_issues '{"description":"## Dependency Gates\n- 4: invalid"}'
  [ "$status" -eq 0 ]
  [ "$output" = 'Dependency Gates requires bullets in the form `- <ticket id>: implementation_complete|fully_complete`.' ]
}

@test "queue validation rejects missing dependency IDs" {
  run _tickets_dependencies_are_valid '[{"id":1},{"id":2,"dependencies":[1,99]}]'
  [ "$status" -ne 0 ]
  _tickets_dependencies_are_valid '[{"id":1},{"id":2,"dependencies":[1]}]'
}

@test "check attributes the absent dependency to the right ticket" {
  printf '%s\n' '[{"id":1},{"id":2,"dependencies":[1,99]}]' > "$BATS_TEST_TMPDIR/queue"
  run _check_report_ticket_dependency_issues "$BATS_TEST_TMPDIR/queue" '[]'
  [ "$status" -eq 0 ]
  jq -e 'length == 1 and .[0].reason == "missing_ticket_dependency" and (.[0].what_happened | endswith("dependencies: 99"))' <<< "$output"
}

@test "realign distinguishes dependencies on different owners" {
  queue='[{"id":3,"dependencies":[1]},{"id":4,"dependencies":[2]}]'
  [ "$(_realign_ids_missing_dependency_on_any "$queue" '[3,4]' '[2]')" = '[3]' ]
  [ "$(_realign_ids_with_dependency_on_any "$queue" '[2]')" = '[4]' ]
}

@test "proof rules distinguish ordinary words from explicit platform evidence" {
  [ -z "$(_ticket_inferred_target_runtime 'Common utility')" ]
  [ "$(_ticket_inferred_target_runtime 'Linux command line')" = linux ]
  run _ticket_requires_verification_contract '{"title":"Serialize JSON","description":"Build a command line parser"}'
  [ "$status" -ne 0 ]
  _ticket_requires_verification_contract '{"title":"Connect the serial port over USB"}'
  [ "$(_ticket_inferred_target_runtime 'Windows COM integration')" = windows ]
}

@test "large descriptions retain proof obligations under pipefail" {
  set -o pipefail
  local ticket
  ticket=$(jq -nc '{title:"Windows USB driver",description:("context\n" * 30000)}')
  _ticket_requires_verification_contract "$ticket"
  _ticket_promises_live_platform_behavior "$ticket"
  [ "$(_ticket_inferred_target_runtime "$(jq -r '.title,.description' <<< "$ticket")")" = windows ]
}
