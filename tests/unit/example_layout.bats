#!/usr/bin/env bats
# tests/unit/example_layout.bats — checks for the shipped .lumber-hack.example run

@test ".lumber-hack.example contains a coherent completed planning run" {
  root_dir="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  example_dir="$root_dir/.lumber-hack.example/runs/001"

  files=(
    project_context.md
    scan_metadata.json
    development_plan.md
    delivery-target.json
    execution_memory.md
    disciplines.json
    slice-candidates.json
    slice-candidate-flags.json
    slice-candidate-state.json
    slice-graph-execution-memory.md
    slice-graph.json
    slices.json
    slice-flags.json
    slice-flags.md
    unapproved_tickets.json
    ticket-sources.json
    ticket-flags.json
    ticket-flags.md
    realign-dependency-amendments.json
    realign-dependency-amendments.md
    realign-report.md
    ticket-contract-failures.json
    tickets.json
  )

  for file in "${files[@]}"; do
    [[ -f "$example_dir/$file" ]]
  done

  source "$root_dir/funcs/helpers.sh"
  _slices_graph_artifacts_valid "$example_dir"
  _run_retry_realign_valid "$example_dir"
  jq -e \
    --slurpfile candidates "$example_dir/slice-candidates.json" \
    --slurpfile candidate_flags "$example_dir/slice-candidate-flags.json" '
      .schema_version == 1
      and .slices == $candidates[0]
      and .flags == $candidate_flags[0]
    ' "$example_dir/slice-candidate-state.json" > /dev/null
  jq -e \
    --slurpfile slices "$example_dir/slices.json" \
    --slurpfile tickets "$example_dir/unapproved_tickets.json" '
      . == [
        range(0; ($slices[0] | length)) as $i
        | {
            id:$tickets[0][$i].id,
            discipline:$slices[0][$i].discipline,
            slice:$slices[0][$i].slice,
            slice_id:$slices[0][$i].slice_id
          }
      ]
    ' "$example_dir/ticket-sources.json" > /dev/null

  [[ -f "$example_dir/meta.json" ]]
  [[ -f "$example_dir/invocation.json" ]]
  [[ -f "$example_dir/project-context/analysis.md" ]]
  [[ -f "$example_dir/project-context/metadata.json" ]]
  [[ -f "$example_dir/project-context/references.json" ]]
  [[ -d "$example_dir/project-context/references" ]]
  [[ -f "$example_dir/project-context/references/current-state-notes.md" ]]
  [[ -f "$example_dir/spec/spec.md" ]]
  [[ -f "$example_dir/spec/development_plan.md" ]]
  [[ -f "$example_dir/spec/questions.json" ]]
  [[ -f "$example_dir/spec/source_context.md" ]]
  [[ -f "$example_dir/spec/references.json" ]]
  [[ -d "$example_dir/spec/references" ]]
  [[ -f "$example_dir/spec/references/target-workflow.md" ]]
  jq -e 'type == "array"' "$example_dir/project-context/references.json" > /dev/null
  jq -e 'type == "array" and length > 0' "$example_dir/spec/references.json" > /dev/null
  jq -e 'type == "array" and length > 0' "$example_dir/spec/questions.json" > /dev/null
  jq -e '
    .run_id == "001"
    and .status == "realign_complete"
    and .slice_count == 10
    and .ticket_count == 10
    and .final_ticket_count == 10
    and .realign.status == "completed"
    and .realign.change_mode == "approved_unchanged"
    and (.realign.summary | contains("approved unchanged"))
    and (has("apply") | not)
  ' "$example_dir/meta.json" > /dev/null
  jq -e '
    .schema_version == "1"
    and (.concept | type == "string" and length > 0)
    and .scan_sources == ["docs/current-state-notes.md"]
    and .spec_sources == ["docs/target-workflow.md"]
    and .assume == false
  ' "$example_dir/invocation.json" > /dev/null
  [[ "$(git hash-object "$example_dir/invocation.json")" == "$(jq -r '.invocation_digest' "$example_dir/meta.json")" ]]
}
