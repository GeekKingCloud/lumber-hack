#!/usr/bin/env bats
# tests/unit/example_layout.bats — checks for the shipped .lumberhack.example run

@test ".lumberhack.example mirrors the generated planning fixture artifacts" {
  root_dir="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  fixtures_dir="$root_dir/tests/fixtures/ai_responses"
  example_dir="$root_dir/.lumberhack.example/runs/001"

  files=(
    project-context/analysis.md
    project-context/metadata.json
    project_context.md
    scan_metadata.json
    development_plan.md
    execution_memory.md
    disciplines.json
    slices.json
    slice-flags.json
    slice-flags.md
    unapproved_tickets.json
    ticketer-flags.json
    ticketer-flags.md
    tickets.json
  )

  for file in "${files[@]}"; do
    [[ -f "$fixtures_dir/$file" ]]
    [[ -f "$example_dir/$file" ]]
    cmp -s "$fixtures_dir/$file" "$example_dir/$file"
  done

  [[ -f "$example_dir/meta.json" ]]
  jq -e '.run_id == "001" and (.status | type == "string")' "$example_dir/meta.json" > /dev/null
}
