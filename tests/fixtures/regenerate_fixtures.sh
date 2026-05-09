#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FIXTURES_DIR="$ROOT_DIR/tests/fixtures"
RESPONSES_DIR="$FIXTURES_DIR/ai_responses"
ASSESSMENT_DIR="$RESPONSES_DIR/assessment"
ASSESSMENT_ITERATIONS_DIR="$FIXTURES_DIR/assessment_iterations/assessment"
SAMPLE_PROJECT_DIR="$FIXTURES_DIR/sample_project"
EXAMPLE_RUN_DIR="$ROOT_DIR/.lumberhack.example/runs/001"
TMP_PARENT="$FIXTURES_DIR/.tmp"
mkdir -p "$TMP_PARENT"
TMP_DIR="$(mktemp -d "$TMP_PARENT/lumberhack-fixtures.XXXXXX")"
config_source=""

usage() {
  cat <<'EOF'
Usage: tests/fixtures/regenerate_fixtures.sh [--config <path>]

Regenerates the checked-in fixture artifacts from a live coding-agent
run. Tests consume the checked-in fixtures; this script is maintainer
refresh tooling and requires real local project config.
EOF
}

cleanup() {
  rm -rf "$TMP_DIR"
  rmdir "$TMP_PARENT" 2>/dev/null || true
}
trap cleanup EXIT

while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h)
      usage
      exit 0 ;;
    --config)
      [[ $# -lt 2 ]] && { printf 'Error: --config requires a path\n' >&2; exit 1; }
      config_source="$2"
      shift 2 ;;
    -*)
      printf 'Error: unknown option for fixture regeneration: %s\n' "$1" >&2
      exit 1 ;;
    *)
      printf 'Error: unexpected argument for fixture regeneration: %s\n' "$1" >&2
      exit 1 ;;
  esac
done

if [[ -z "$config_source" ]]; then
  config_source="$ROOT_DIR/.lumberhack/config.env"
fi

if [[ ! -f "$config_source" ]]; then
  printf 'Error: fixture regeneration requires config. Provide --config <path> or create %s/.lumberhack/config.env\n' "$ROOT_DIR" >&2
  exit 1
fi

validate_regen_config() {
  local file="$1"
  (
    set -euo pipefail
    LUMBERHACK_DIR="$ROOT_DIR"
    # shellcheck source=../../funcs/config.sh
    source "$ROOT_DIR/funcs/config.sh"
    _load_config_file "$file"
    for key in CODING_AGENT; do
      if [[ -z "${!key:-}" ]]; then
        printf 'Error: fixture regeneration config %s must set %s\n' "$file" "$key" >&2
        exit 1
      fi
    done
  )
}

validate_regen_config "$config_source"

concept="Build TrackShift, a Windows executable that lets a user open a video file, inspect its separate audio tracks, place control points on a timeline to adjust volume for selected portions of those tracks, preview the result, and export a corrected video."

cp -R "$SAMPLE_PROJECT_DIR"/. "$TMP_DIR"
mkdir -p "$TMP_DIR/.lumberhack"
cp "$config_source" "$TMP_DIR/.lumberhack/config.env"

run_lumberhack() {
  (
    cd "$TMP_DIR"
    bash "$ROOT_DIR/lumberhack.sh" "$@"
  )
}

capture_initial_assessment() {
  (
    cd "$TMP_DIR"
    source "$ROOT_DIR/funcs/helpers.sh"
    _setup
    _use_run latest > /dev/null
    agent_prompt=$(_build_assess_agent_prompt "$RUN_DIR" "$RUN_DIR/development_plan.md" "1" "$concept")
    _coding_agent_run "inspect" "$PROJECT_ROOT" "$agent_prompt" "$PIPELINE_TIMEOUT_ASSESS" "assess"
  )
}

mkdir -p "$ASSESSMENT_DIR"

run_lumberhack --quiet scan
capture_initial_assessment > "$ASSESSMENT_DIR/assessment-initial.md"
run_lumberhack --quiet assess "$concept" || true

assessment_status=$(jq -r '.status' "$TMP_DIR/.lumberhack/runs/001/meta.json")
if [[ "$assessment_status" != "validated" ]]; then
  cp "$ASSESSMENT_ITERATIONS_DIR/assessment-input-1.json" "$TMP_DIR/.lumberhack/runs/001/answers.json"
  run_lumberhack --quiet assess --answer || true
  assessment_status=$(jq -r '.status' "$TMP_DIR/.lumberhack/runs/001/meta.json")
fi

if [[ "$assessment_status" != "validated" ]]; then
  printf 'Error: fixture regeneration expected a validated assessment after at most one assessment answer round, got %s\n' "$assessment_status" >&2
  exit 1
fi

run_lumberhack --quiet delegate
run_lumberhack --quiet slice
run_lumberhack --quiet ticketer
run_lumberhack --quiet realign

mkdir -p "$RESPONSES_DIR/tickets" "$RESPONSES_DIR/project-context"
mkdir -p "$EXAMPLE_RUN_DIR/project-context"

cp "$TMP_DIR/.lumberhack/runs/001/project_context.md" "$RESPONSES_DIR/project_context.md"
cp "$TMP_DIR/.lumberhack/runs/001/scan_metadata.json" "$RESPONSES_DIR/scan_metadata.json"
cp "$TMP_DIR/.lumberhack/runs/001/project-context/analysis.md" "$RESPONSES_DIR/project-context/analysis.md"
cp "$TMP_DIR/.lumberhack/runs/001/project-context/metadata.json" "$RESPONSES_DIR/project-context/metadata.json"
cp "$TMP_DIR/.lumberhack/runs/001/development_plan.md" "$RESPONSES_DIR/development_plan.md"
cp "$TMP_DIR/.lumberhack/runs/001/execution_memory.md" "$RESPONSES_DIR/execution_memory.md"
cp "$TMP_DIR/.lumberhack/runs/001/disciplines.json" "$RESPONSES_DIR/disciplines.json"
jq '.[0:1]' "$TMP_DIR/.lumberhack/runs/001/disciplines.json" > "$RESPONSES_DIR/disciplines-minimal.json"
cp "$TMP_DIR/.lumberhack/runs/001/slices.json" "$RESPONSES_DIR/slices.json"
cp "$TMP_DIR/.lumberhack/runs/001/slice-flags.json" "$RESPONSES_DIR/slice-flags.json"
cp "$TMP_DIR/.lumberhack/runs/001/slice-flags.md" "$RESPONSES_DIR/slice-flags.md"
cp "$TMP_DIR/.lumberhack/runs/001/unapproved_tickets.json" "$RESPONSES_DIR/unapproved_tickets.json"
cp "$TMP_DIR/.lumberhack/runs/001/tickets.json" "$RESPONSES_DIR/tickets.json"
cp "$TMP_DIR/.lumberhack/runs/001/ticketer-flags.json" "$RESPONSES_DIR/ticketer-flags.json"
cp "$TMP_DIR/.lumberhack/runs/001/ticketer-flags.md" "$RESPONSES_DIR/ticketer-flags.md"

cp "$RESPONSES_DIR/project_context.md" "$EXAMPLE_RUN_DIR/project_context.md"
cp "$RESPONSES_DIR/scan_metadata.json" "$EXAMPLE_RUN_DIR/scan_metadata.json"
cp "$RESPONSES_DIR/project-context/analysis.md" "$EXAMPLE_RUN_DIR/project-context/analysis.md"
cp "$RESPONSES_DIR/project-context/metadata.json" "$EXAMPLE_RUN_DIR/project-context/metadata.json"
cp "$RESPONSES_DIR/development_plan.md" "$EXAMPLE_RUN_DIR/development_plan.md"
cp "$RESPONSES_DIR/execution_memory.md" "$EXAMPLE_RUN_DIR/execution_memory.md"
cp "$RESPONSES_DIR/disciplines.json" "$EXAMPLE_RUN_DIR/disciplines.json"
cp "$RESPONSES_DIR/slices.json" "$EXAMPLE_RUN_DIR/slices.json"
cp "$RESPONSES_DIR/slice-flags.json" "$EXAMPLE_RUN_DIR/slice-flags.json"
cp "$RESPONSES_DIR/slice-flags.md" "$EXAMPLE_RUN_DIR/slice-flags.md"
cp "$RESPONSES_DIR/unapproved_tickets.json" "$EXAMPLE_RUN_DIR/unapproved_tickets.json"
cp "$RESPONSES_DIR/tickets.json" "$EXAMPLE_RUN_DIR/tickets.json"
cp "$RESPONSES_DIR/ticketer-flags.json" "$EXAMPLE_RUN_DIR/ticketer-flags.json"
cp "$RESPONSES_DIR/ticketer-flags.md" "$EXAMPLE_RUN_DIR/ticketer-flags.md"
cp "$TMP_DIR/.lumberhack/runs/001/meta.json" "$EXAMPLE_RUN_DIR/meta.json"

printf 'Updated fixtures from live run in %s\n' "$TMP_DIR"
