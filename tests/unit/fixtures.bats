#!/usr/bin/env bats
# tests/unit/fixtures.bats — tests for fixture maintenance tooling

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/../.." && pwd)"
  TEST_ROOT="$(mktemp -d)"
  mkdir -p "$TEST_ROOT/tests/fixtures"
  cp "$REPO_ROOT/tests/fixtures/regenerate_fixtures.sh" "$TEST_ROOT/tests/fixtures/regenerate_fixtures.sh"
}

teardown() {
  [[ -n "${TEST_ROOT:-}" ]] && rm -rf "$TEST_ROOT"
}

readme_section_items() {
  local readme="$1"
  local heading="$2"

  awk -v heading="$heading" '
    $0 == "## " heading {
      in_section = 1
      next
    }
    in_section && /^## / {
      exit
    }
    in_section && /^- `/ {
      line = $0
      sub(/^- `/, "", line)
      sub(/`.*/, "", line)
      print line
    }
  ' "$readme"
}

@test "fixture regeneration requires an explicit or root project config" {
  run bash "$TEST_ROOT/tests/fixtures/regenerate_fixtures.sh"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: fixture regeneration requires config. Provide --config <path> or create"* ]]
}

@test "ai response fixture manifest matches documented ownership" {
  local responses_dir="$REPO_ROOT/tests/fixtures/ai_responses"
  local readme="$responses_dir/README.md"
  local script="$REPO_ROOT/tests/fixtures/regenerate_fixtures.sh"
  local live_artifacts=()
  local derived_fixtures=()
  local scenario_fixtures=()
  local expected=()
  local actual=()
  local fixture=""
  local source_pattern=""
  local destination_pattern=""

  mapfile -t live_artifacts < <(readme_section_items "$readme" "Live-Run Artifacts")
  mapfile -t derived_fixtures < <(readme_section_items "$readme" "Derived Fixtures")
  mapfile -t scenario_fixtures < <(readme_section_items "$readme" "Scenario Fixtures")
  expected=("${live_artifacts[@]}" "${derived_fixtures[@]}" "${scenario_fixtures[@]}")

  mapfile -t actual < <(
    cd "$responses_dir"
    find . -type f ! -name README.md | sed 's#^\./##' | sort
  )
  mapfile -t expected < <(printf '%s\n' "${expected[@]}" | sort)

  [ "${#actual[@]}" -eq "${#expected[@]}" ]
  diff <(printf '%s\n' "${expected[@]}") <(printf '%s\n' "${actual[@]}")

  for fixture in "${live_artifacts[@]}"; do
    if [[ "$fixture" == "assessment/assessment-initial.md" ]]; then
      grep -q 'capture_initial_assessment > "$ASSESSMENT_DIR/assessment-initial.md"' "$script"
      continue
    fi

    source_pattern="\$TMP_DIR/.lumber-hack/runs/001/$fixture"
    destination_pattern="\$RESPONSES_DIR/$fixture"
    grep -Fq "$source_pattern" "$script"
    grep -Fq "$destination_pattern" "$script"
  done

  grep -Fq "jq '.[0:1]'" "$script"
  grep -Fq '$RESPONSES_DIR/disciplines-minimal.json' "$script"

  for fixture in "${scenario_fixtures[@]}"; do
    ! grep -Fq "\$RESPONSES_DIR/$fixture" "$script"
  done

  ! grep -Eq 'RESPONSES_DIR/.*TMP_DIR/.lumber-hack/runs/001' "$script"
}
