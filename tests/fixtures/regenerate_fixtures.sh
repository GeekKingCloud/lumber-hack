#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FIXTURES_DIR="$ROOT_DIR/tests/fixtures"
TRACKED_RESPONSES_DIR="$FIXTURES_DIR/ai_responses"
TRACKED_EXAMPLE_RUN_DIR="$ROOT_DIR/.lumber-hack.example/runs/001"
ASSESSMENT_ITERATIONS_DIR="$FIXTURES_DIR/assessment_iterations/assessment"
SAMPLE_PROJECT_DIR="$FIXTURES_DIR/sample_project"
TMP_PARENT="$FIXTURES_DIR/.tmp"
mkdir -p "$TMP_PARENT"
TMP_DIR="$(mktemp -d "$TMP_PARENT/lumber-hack-fixtures.XXXXXX")"
RESPONSES_DIR="$TMP_DIR/publish/ai_responses"
ASSESSMENT_DIR="$RESPONSES_DIR/assessment"
EXAMPLE_RUN_DIR="$TMP_DIR/publish/example-run"
config_source=""

usage() {
  cat <<'EOF'
Usage: tests/fixtures/regenerate_fixtures.sh [--config <path>]

Regenerates the checked-in fixture artifacts from a live coding-agent run.
Tests consume the checked-in fixtures; this script is maintainer refresh tooling
and requires real local project config.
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
  config_source="$ROOT_DIR/.lumber-hack/config.env"
fi

if [[ ! -f "$config_source" ]]; then
  printf 'Error: fixture regeneration requires config. Provide --config <path> or create %s/.lumber-hack/config.env\n' "$ROOT_DIR" >&2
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
mkdir -p "$TMP_DIR/.lumber-hack"
cp "$config_source" "$TMP_DIR/.lumber-hack/config.env"
mkdir -p "$RESPONSES_DIR" "$EXAMPLE_RUN_DIR"
cp -R "$TRACKED_RESPONSES_DIR"/. "$RESPONSES_DIR"
cp -R "$TRACKED_EXAMPLE_RUN_DIR"/. "$EXAMPLE_RUN_DIR"

source "$ROOT_DIR/funcs/config.sh"

run_internal_stage() {
  local stage="$1"
  shift

  # Fixture refresh needs intermediate planning artifacts that the public
  # full-pipeline command intentionally does not expose as separate commands.
  (
    cd "$TMP_DIR"
    bash "$ROOT_DIR/${stage}.sh" "$@"
  )
}

capture_initial_assessment() {
  (
    cd "$TMP_DIR"
    run_internal_stage assess --quiet "$concept" >/dev/null || true
    source "$ROOT_DIR/funcs/helpers.sh"
    _setup
    _use_run latest > /dev/null
    cat "$RUN_DIR/agent-tasks/assess-generation/001/output.md"
  )
}

mkdir -p "$ASSESSMENT_DIR"

run_internal_stage scan --quiet
capture_initial_assessment > "$ASSESSMENT_DIR/assessment-initial.md"
run_internal_stage assess --quiet "$concept" || true

assessment_status=$(jq -r '.status' "$TMP_DIR/.lumber-hack/runs/001/meta.json")
if [[ "$assessment_status" != "validated" ]]; then
  cp "$ASSESSMENT_ITERATIONS_DIR/assessment-input-1.json" "$TMP_DIR/.lumber-hack/runs/001/answers.json"
  run_internal_stage assess --quiet --answer || true
  assessment_status=$(jq -r '.status' "$TMP_DIR/.lumber-hack/runs/001/meta.json")
fi

if [[ "$assessment_status" != "validated" ]]; then
  printf 'Error: fixture regeneration expected a validated assessment after at most one assessment answer round, got %s\n' "$assessment_status" >&2
  exit 1
fi

run_internal_stage delegate --quiet
run_internal_stage slice --quiet
run_internal_stage ticket --quiet
run_internal_stage realign --quiet

mkdir -p "$RESPONSES_DIR/tickets"
mkdir -p "$EXAMPLE_RUN_DIR"

cp "$TMP_DIR/.lumber-hack/runs/001/project_context.md" "$RESPONSES_DIR/project_context.md"
cp "$TMP_DIR/.lumber-hack/runs/001/scan_metadata.json" "$RESPONSES_DIR/scan_metadata.json"
cp "$TMP_DIR/.lumber-hack/runs/001/development_plan.md" "$RESPONSES_DIR/development_plan.md"
cp "$TMP_DIR/.lumber-hack/runs/001/delivery-target.json" "$RESPONSES_DIR/delivery-target.json"
cp "$TMP_DIR/.lumber-hack/runs/001/execution_memory.md" "$RESPONSES_DIR/execution_memory.md"
cp "$TMP_DIR/.lumber-hack/runs/001/disciplines.json" "$RESPONSES_DIR/disciplines.json"
jq '.[0:1]' "$TMP_DIR/.lumber-hack/runs/001/disciplines.json" > "$RESPONSES_DIR/disciplines-minimal.json"
cp "$TMP_DIR/.lumber-hack/runs/001/slice-candidates.json" "$RESPONSES_DIR/slice-candidates.json"
cp "$TMP_DIR/.lumber-hack/runs/001/slice-candidate-flags.json" "$RESPONSES_DIR/slice-candidate-flags.json"
cp "$TMP_DIR/.lumber-hack/runs/001/slice-candidate-state.json" "$RESPONSES_DIR/slice-candidate-state.json"
cp "$TMP_DIR/.lumber-hack/runs/001/slice-graph-execution-memory.md" "$RESPONSES_DIR/slice-graph-execution-memory.md"
cp "$TMP_DIR/.lumber-hack/runs/001/slice-graph.json" "$RESPONSES_DIR/slice-graph.json"
cp "$TMP_DIR/.lumber-hack/runs/001/slices.json" "$RESPONSES_DIR/slices.json"
cp "$TMP_DIR/.lumber-hack/runs/001/slice-flags.json" "$RESPONSES_DIR/slice-flags.json"
cp "$TMP_DIR/.lumber-hack/runs/001/slice-flags.md" "$RESPONSES_DIR/slice-flags.md"
cp "$TMP_DIR/.lumber-hack/runs/001/unapproved_tickets.json" "$RESPONSES_DIR/unapproved_tickets.json"
cp "$TMP_DIR/.lumber-hack/runs/001/ticket-sources.json" "$RESPONSES_DIR/ticket-sources.json"
cp "$TMP_DIR/.lumber-hack/runs/001/tickets.json" "$RESPONSES_DIR/tickets.json"
cp "$TMP_DIR/.lumber-hack/runs/001/ticket-flags.json" "$RESPONSES_DIR/ticket-flags.json"
cp "$TMP_DIR/.lumber-hack/runs/001/ticket-flags.md" "$RESPONSES_DIR/ticket-flags.md"
cp "$TMP_DIR/.lumber-hack/runs/001/realign-dependency-amendments.json" "$RESPONSES_DIR/realign-dependency-amendments.json"
cp "$TMP_DIR/.lumber-hack/runs/001/realign-dependency-amendments.md" "$RESPONSES_DIR/realign-dependency-amendments.md"
cp "$TMP_DIR/.lumber-hack/runs/001/realign-report.md" "$RESPONSES_DIR/realign-report.md"
if [[ -f "$TMP_DIR/.lumber-hack/runs/001/ticket-contract-failures.json" ]]; then
  cp "$TMP_DIR/.lumber-hack/runs/001/ticket-contract-failures.json" "$RESPONSES_DIR/ticket-contract-failures.json"
else
  printf '[]\n' > "$RESPONSES_DIR/ticket-contract-failures.json"
fi

cp "$RESPONSES_DIR/project_context.md" "$EXAMPLE_RUN_DIR/project_context.md"
cp "$RESPONSES_DIR/scan_metadata.json" "$EXAMPLE_RUN_DIR/scan_metadata.json"
mkdir -p "$EXAMPLE_RUN_DIR/project-context/references"
cp "$RESPONSES_DIR/project_context.md" "$EXAMPLE_RUN_DIR/project-context/analysis.md"
cp "$RESPONSES_DIR/scan_metadata.json" "$EXAMPLE_RUN_DIR/project-context/metadata.json"
cat > "$EXAMPLE_RUN_DIR/project-context/references/current-state-notes.md" <<'EOF'
# Current-State Notes

TrackShift is a Windows-first local tool. The current prototype direction assumes local media files, local FFmpeg processing, and a single-user desktop workflow.

The scan context should treat backend services, cloud storage, and account management as absent unless later source material explicitly introduces them.
EOF
cat > "$EXAMPLE_RUN_DIR/project-context/references.json" <<'EOF'
[
  {
    "label": "TrackShift current-state notes",
    "kind": "document",
    "summary": "Example current-state notes supplied through run --scan so downstream agents can inspect original context.",
    "source_path": "docs/current-state-notes.md",
    "copied_path": ".lumber-hack/runs/001/project-context/references/current-state-notes.md"
  }
]
EOF
cp "$RESPONSES_DIR/development_plan.md" "$EXAMPLE_RUN_DIR/development_plan.md"
cp "$RESPONSES_DIR/delivery-target.json" "$EXAMPLE_RUN_DIR/delivery-target.json"
mkdir -p "$EXAMPLE_RUN_DIR/spec/references"
cp "$RESPONSES_DIR/development_plan.md" "$EXAMPLE_RUN_DIR/spec/spec.md"
cp "$RESPONSES_DIR/development_plan.md" "$EXAMPLE_RUN_DIR/spec/development_plan.md"
cat > "$EXAMPLE_RUN_DIR/spec/source_context.md" <<'EOF'
# Future-State Source Material

- The target product is a Windows desktop proof of concept for opening a local video, inspecting available audio tracks, placing gain-control points on a timeline, previewing the corrected mix, and exporting a corrected video.
- Source material favors local FFmpeg-backed processing and a focused manual edit-and-export workflow. Backend, cloud sync, collaboration, and autosave are out of scope for the first pass unless later planning adds them.
EOF
cat > "$EXAMPLE_RUN_DIR/spec/references/target-workflow.md" <<'EOF'
# Target Workflow

1. Open a local video file.
2. Inspect separate audio tracks.
3. Add timeline control points for selected track volume changes.
4. Preview the adjusted mix against the video.
5. Export a corrected video file without changing unrelated video content.
EOF
cat > "$EXAMPLE_RUN_DIR/spec/references.json" <<'EOF'
[
  {
    "label": "TrackShift target workflow",
    "kind": "document",
    "summary": "Example future-state workflow notes supplied through run --spec.",
    "source_path": "docs/target-workflow.md",
    "copied_path": ".lumber-hack/runs/001/spec/references/target-workflow.md"
  }
]
EOF
cat > "$EXAMPLE_RUN_DIR/spec/questions.json" <<'EOF'
[
  {
    "id": "1",
    "question": "Should the first Windows MVP assume a desktop shell that can call FFmpeg locally and keep all processing on the user's machine?",
    "recommended_default": "",
    "scope_impact": "",
    "status": "answered",
    "answer": "Yes. Keep the first version fully local and use the simplest mature desktop/runtime stack that can call FFmpeg reliably on Windows."
  },
  {
    "id": "2",
    "question": "Is session persistence or autosave required for the first pass, or can the MVP focus on one manual edit-and-export workflow per opened file?",
    "recommended_default": "",
    "scope_impact": "",
    "status": "answered",
    "answer": "Focus on a manual edit-and-export workflow first. Session save/load and autosave can wait until after the first useful MVP exists."
  }
]
EOF
cp "$RESPONSES_DIR/execution_memory.md" "$EXAMPLE_RUN_DIR/execution_memory.md"
cp "$RESPONSES_DIR/disciplines.json" "$EXAMPLE_RUN_DIR/disciplines.json"
cp "$RESPONSES_DIR/slice-candidates.json" "$EXAMPLE_RUN_DIR/slice-candidates.json"
cp "$RESPONSES_DIR/slice-candidate-flags.json" "$EXAMPLE_RUN_DIR/slice-candidate-flags.json"
cp "$RESPONSES_DIR/slice-candidate-state.json" "$EXAMPLE_RUN_DIR/slice-candidate-state.json"
cp "$RESPONSES_DIR/slice-graph-execution-memory.md" "$EXAMPLE_RUN_DIR/slice-graph-execution-memory.md"
cp "$RESPONSES_DIR/slice-graph.json" "$EXAMPLE_RUN_DIR/slice-graph.json"
cp "$RESPONSES_DIR/slices.json" "$EXAMPLE_RUN_DIR/slices.json"
cp "$RESPONSES_DIR/slice-flags.json" "$EXAMPLE_RUN_DIR/slice-flags.json"
cp "$RESPONSES_DIR/slice-flags.md" "$EXAMPLE_RUN_DIR/slice-flags.md"
cp "$RESPONSES_DIR/unapproved_tickets.json" "$EXAMPLE_RUN_DIR/unapproved_tickets.json"
cp "$RESPONSES_DIR/ticket-sources.json" "$EXAMPLE_RUN_DIR/ticket-sources.json"
cp "$RESPONSES_DIR/tickets.json" "$EXAMPLE_RUN_DIR/tickets.json"
cp "$RESPONSES_DIR/ticket-flags.json" "$EXAMPLE_RUN_DIR/ticket-flags.json"
cp "$RESPONSES_DIR/ticket-flags.md" "$EXAMPLE_RUN_DIR/ticket-flags.md"
cp "$RESPONSES_DIR/realign-dependency-amendments.json" "$EXAMPLE_RUN_DIR/realign-dependency-amendments.json"
cp "$RESPONSES_DIR/realign-dependency-amendments.md" "$EXAMPLE_RUN_DIR/realign-dependency-amendments.md"
cp "$RESPONSES_DIR/realign-report.md" "$EXAMPLE_RUN_DIR/realign-report.md"
cp "$RESPONSES_DIR/ticket-contract-failures.json" "$EXAMPLE_RUN_DIR/ticket-contract-failures.json"
cp "$TMP_DIR/.lumber-hack/runs/001/meta.json" "$EXAMPLE_RUN_DIR/meta.json"

while IFS= read -r json_file; do
  jq -e . "$json_file" > /dev/null
done < <(find "$RESPONSES_DIR" "$EXAMPLE_RUN_DIR" -type f -name '*.json' -print)

source "$ROOT_DIR/funcs/helpers.sh"
_slices_graph_artifacts_valid "$EXAMPLE_RUN_DIR"
_run_retry_realign_valid "$EXAMPLE_RUN_DIR"

# Publish only after the entire generated family validates. A failed agent run
# or contract check leaves both tracked trees untouched.
cp -R "$RESPONSES_DIR"/. "$TRACKED_RESPONSES_DIR"
cp -R "$EXAMPLE_RUN_DIR"/. "$TRACKED_EXAMPLE_RUN_DIR"

printf 'Updated checked-in fixtures from one validated live run.\n'
