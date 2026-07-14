#!/usr/bin/env bats
# tests/unit/example_layout.bats — checks for the shipped .lumber-hack.example run

@test ".lumber-hack.example mirrors the generated planning fixture artifacts" {
  root_dir="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  fixtures_dir="$root_dir/tests/fixtures/ai_responses"
  example_dir="$root_dir/.lumber-hack.example/runs/001"

  files=(
    project_context.md
    scan_metadata.json
    development_plan.md
    execution_memory.md
    disciplines.json
    slices.json
    slice-flags.json
    slice-flags.md
    unapproved_tickets.json
    ticket-flags.json
    ticket-flags.md
    ticket-contract-failures.json
    tickets.json
  )

  for file in "${files[@]}"; do
    [[ -f "$fixtures_dir/$file" ]]
    [[ -f "$example_dir/$file" ]]
    cmp -s "$fixtures_dir/$file" "$example_dir/$file"
  done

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
  cmp -s "$example_dir/project_context.md" "$example_dir/project-context/analysis.md"
  cmp -s "$example_dir/scan_metadata.json" "$example_dir/project-context/metadata.json"
  cmp -s "$example_dir/development_plan.md" "$example_dir/spec/spec.md"
  cmp -s "$example_dir/development_plan.md" "$example_dir/spec/development_plan.md"
  jq -e 'type == "array"' "$example_dir/project-context/references.json" > /dev/null
  jq -e 'type == "array" and length > 0' "$example_dir/spec/references.json" > /dev/null
  jq -e 'type == "array" and length > 0' "$example_dir/spec/questions.json" > /dev/null
  jq -e '.run_id == "001" and (.status | type == "string")' "$example_dir/meta.json" > /dev/null
  jq -e '
    .schema_version == "1"
    and (.concept | type == "string" and length > 0)
    and .scan_sources == ["docs/current-state-notes.md"]
    and .spec_sources == ["docs/target-workflow.md"]
    and .assume == false
  ' "$example_dir/invocation.json" > /dev/null
  [[ "$(git hash-object "$example_dir/invocation.json")" == "$(jq -r '.invocation_digest' "$example_dir/meta.json")" ]]
}
