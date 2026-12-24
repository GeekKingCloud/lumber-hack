#!/usr/bin/env bats
# tests/unit/run.bats - fresh lifecycle and private target-run tests

load '../helpers/setup.bash'

setup() {
  setup_project
  cd "$TEST_PROJECT_DIR"
  MOCK_BIN_DIR=$(create_mock_coding_agent)
  _set_config_var "$CONFIG_FILE" "ADAPTER" "test_ticket_manager"
  _set_config_var "$CONFIG_FILE" "LUMBERHACK_ASSESS_MAX_ROUNDS" "8"
  for stage in SCAN ASSESS DELEGATE SLICE TICKET REALIGN APPLY; do
    _set_config_var "$CONFIG_FILE" "PIPELINE_TIMEOUT_${stage}" "90"
  done
  _set_config_var "$CONFIG_FILE" "PIPELINE_WRAPUP_TIMEOUT_SECONDS" "1"
  export DELEGATE_MINIMAL=1
}

teardown() { teardown_project; }

seed_ready_run() {
  source "$LUMBERHACK_DIR/funcs/helpers.sh"
  create_run_fixture 001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/project_context.md" .lumber-hack/runs/001/
  printf '{"classification":"existing prototype","evidence":[],"key_files":[],"missing_foundations":[],"constraints":[],"verification_commands":[]}\n' > .lumber-hack/runs/001/scan_metadata.json
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/development_plan.md" .lumber-hack/runs/001/
  RUN_ID=001 RUN_DIR=.lumber-hack/runs/001 _delivery_target_write_from_plan .lumber-hack/runs/001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/disciplines-minimal.json" .lumber-hack/runs/001/disciplines.json
  jq '.status="delegation_complete" | .discipline_count=1' .lumber-hack/runs/001/meta.json > .lumber-hack/runs/001/meta.tmp
  mv .lumber-hack/runs/001/meta.tmp .lumber-hack/runs/001/meta.json
}

seed_ticket_complete_run() {
  seed_ready_run
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slice-flags.json" .lumber-hack/runs/001/
  seed_linked_slice_graph .lumber-hack/runs/001
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/unapproved_tickets.json" .lumber-hack/runs/001/
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/ticket-flags.json" .lumber-hack/runs/001/
  jq -n --slurpfile slices .lumber-hack/runs/001/slices.json '$slices[0] | to_entries | map({id:(.key+1),slice_id:.value.slice_id,discipline:.value.discipline,slice:.value.slice})' > .lumber-hack/runs/001/ticket-sources.json
  jq '.status="ticket_complete" | .ticket_count=10' .lumber-hack/runs/001/meta.json > .lumber-hack/runs/001/meta.tmp
  mv .lumber-hack/runs/001/meta.tmp .lumber-hack/runs/001/meta.json
}

@test "fresh run executes the whole pipeline and records pipeline_complete" {
  export DELEGATE_MINIMAL=0
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/run.sh" --assume --json "Build a focused local app"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.run_id')" = "001" ]
  [ "$(printf '%s\n' "$output" | jq -r '.status')" = "pipeline_complete" ]
  [ "$(printf '%s\n' "$output" | jq -r '.executed_steps | join(",")')" = "scan,assess,delegate,slice,ticket,realign,apply" ]
  jq -e '.status == "pipeline_complete" and .apply.status == "completed"' .lumber-hack/runs/001/meta.json >/dev/null
  jq -e '.schema_version == 2 and .status == "linked" and (.slices | length) == 10' .lumber-hack/runs/001/slice-graph.json >/dev/null
  jq -e '[.[].dependencies] == [[],[1],[2],[3],[4],[5],[3],[4,7],[5,8],[6,9]]' .lumber-hack/runs/001/unapproved_tickets.json >/dev/null
}

@test "run rejects selectors" {
  run bash "$LUMBERHACK_DIR/run.sh" latest
  [ "$status" -ne 0 ]
  [[ "$output" == *"resumed with lumberhack resume"* ]]
}

@test "run and dispatcher reject public skip" {
  run bash "$LUMBERHACK_DIR/run.sh" --skip scan "Build X"
  [ "$status" -ne 0 ]
  [[ "$output" == *"unknown option for run: --skip"* ]]

  run bash "$LUMBERHACK_DIR/lumber-hack.sh" run --skip scan "Build X"
  [ "$status" -ne 0 ]
  [[ "$output" == *"unknown option for run: --skip"* ]]
}

@test "run stops after assess when human answers are still needed" {
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/run.sh" --quiet --json "Build test app"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.status')" = assessment_needs_answers ]
  [ "$(printf '%s\n' "$output" | jq -r '.executed_steps | join(",")')" = scan,assess ]
  [ ! -f .lumber-hack/runs/001/disciplines.json ]
}

@test "run without a concept fails before allocating a run" {
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/run.sh" --quiet --json
  [ "$status" -ne 0 ]
  [[ "$output" == *"run needs a concept"* ]]
  [ -z "$(find .lumber-hack/runs -mindepth 1 -maxdepth 1 -type d 2>/dev/null)" ]
}

@test "resume applies partial saved answers without planning past unanswered questions" {
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/run.sh" --quiet --json "Build test app"
  [ "$status" -eq 0 ]
  cat > .lumber-hack/runs/001/answers.json <<'JSON'
{"answers":{"1":{"question":"Which desktop runtime path should the MVP optimize first for the TrackShift editing flow?","answer":"Use the simplest Windows-local desktop runtime first."}}}
JSON

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/resume.sh" latest --quiet --json
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.status')" = assessment_needs_answers ]
  grep -q '^\*\*Answer\*\*: Use the simplest Windows-local desktop runtime first\.$' .lumber-hack/runs/001/development_plan.md
  [ ! -f .lumber-hack/runs/001/disciplines.json ]
}

@test "resume fails loudly when saved answers are corrupt" {
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/run.sh" --quiet --json "Build test app"
  [ "$status" -eq 0 ]
  printf '{not-json\n' > .lumber-hack/runs/001/answers.json

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/resume.sh" latest --quiet --json
  [ "$status" -ne 0 ]
  [[ "$output" == *"answers.json is not valid assessment answer JSON"* ]]
}

@test "run JSON output escapes free-form concepts" {
  concept='Build "quoted" app \ path'
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/run.sh" --quiet --json "$concept"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" | jq -e --arg concept "$concept" '.concept == $concept' >/dev/null
}

@test "run routes current-state and future-state source paths to their stages" {
  mkdir -p docs designs
  printf '# Current Architecture\n' > docs/current.md
  printf '# Current Constraints\n' > docs/constraints.md
  printf '# Target UX\n' > designs/target.md
  printf '# Target Operations\n' > designs/operations.md
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/run.sh" --quiet -j \
    --scan docs/current.md --scan docs/constraints.md \
    --spec designs/target.md --spec designs/operations.md \
    "Build sourced app"
  [ "$status" -eq 0 ]
  jq -e 'length == 2' .lumber-hack/runs/001/project-context/references.json >/dev/null
  jq -e 'map(select(.summary == "Test future-state material")) | length == 2' .lumber-hack/runs/001/spec/references.json >/dev/null
  grep -q 'Future-State Source Material' .lumber-hack/runs/001/spec/source_context.md
  jq -e '
    .concept == "Build sourced app"
    and .scan_sources == ["docs/current.md", "docs/constraints.md"]
    and .spec_sources == ["designs/target.md", "designs/operations.md"]
    and .assume == false
  ' .lumber-hack/runs/001/invocation.json >/dev/null
  [ "$(git hash-object .lumber-hack/runs/001/invocation.json)" = "$(jq -r '.invocation_digest' .lumber-hack/runs/001/meta.json)" ]
}

@test "interactive future-state sources are sealed in the initial invocation" {
  case "$(uname -s)" in Darwin|MSYS*|MINGW*|CYGWIN*) skip "util-linux script PTY is unavailable" ;; esac
  command -v script >/dev/null 2>&1 || skip "util-linux script PTY is unavailable"

  mkdir -p docs designs
  printf '# Current Architecture\n' > docs/current.md
  printf '# Target UX\n' > designs/target.md
  export PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH"
  run_command="bash $(printf '%q' "$LUMBERHACK_DIR/run.sh") --scan docs/current.md --assume $(printf '%q' 'Build interactive sourced app')"

  run bash -c 'printf "\ndesigns/target.md\n\n" | script -q -e -c "$1" /dev/null' _ "$run_command"

  [ "$status" -eq 0 ]
  jq -e '
    .concept == "Build interactive sourced app"
    and .scan_sources == ["docs/current.md"]
    and .spec_sources == ["designs/target.md"]
  ' .lumber-hack/runs/001/invocation.json >/dev/null
  [ "$(git hash-object .lumber-hack/runs/001/invocation.json)" = "$(jq -r '.invocation_digest' .lumber-hack/runs/001/meta.json)" ]
}

@test "run rejects removed source flag names" {
  for option in --scan-from --assess-from; do
    run bash "$LUMBERHACK_DIR/run.sh" "$option" docs "Build sourced app"
    [ "$status" -ne 0 ]
    [[ "$output" == *"unknown option for run: $option"* ]]
  done
  [ -z "$(find .lumber-hack/runs -mindepth 1 -maxdepth 1 -type d 2>/dev/null)" ]
}

@test "run stops at assessment budget and decision boundaries" {
  _set_config_var "$CONFIG_FILE" "LUMBERHACK_ASSESS_MAX_ROUNDS" "1"
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" RUN_ASSESS_BUDGET_FOLLOWUP=1 bash "$LUMBERHACK_DIR/run.sh" --quiet --json --assume "Build test app"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.status')" = assessment_budget_reached ]
  rm -rf .lumber-hack/runs/001

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" RUN_ASSESS_INITIAL_NEEDS_DECISION=1 bash "$LUMBERHACK_DIR/run.sh" --quiet --json "Build unclear app"
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.status')" = assessment_needs_decision ]
}

@test "resume continues partial slicing without duplicating covered disciplines" {
  seed_ready_run
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/disciplines.json" .lumber-hack/runs/001/disciplines.json
  jq '[.[] | select(.discipline == "Architecture") | {discipline,slice,context}]' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json" > .lumber-hack/runs/001/slice-candidates.json
  jq '[.[] | select(.discipline == "Architecture") | {discipline,slice,flags:[]}]' "$BATS_TEST_DIRNAME/../fixtures/ai_responses/slices.json" > .lumber-hack/runs/001/slice-candidate-flags.json
  jq -n \
    --slurpfile slices .lumber-hack/runs/001/slice-candidates.json \
    --slurpfile flags .lumber-hack/runs/001/slice-candidate-flags.json \
    '{schema_version:1,slices:$slices[0],flags:$flags[0]}' \
    > .lumber-hack/runs/001/slice-candidate-state.json

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/resume.sh" 001 --quiet --json
  [ "$status" -eq 0 ]
  jq -e '[.[] | select(.discipline == "Architecture")] | length == 2' .lumber-hack/runs/001/slices.json >/dev/null
  jq -e '.schema_version == 2 and (.slices | length) == 10' .lumber-hack/runs/001/slice-graph.json >/dev/null
}

@test "resume reuses validated assessment artifacts without regeneration" {
  seed_ready_run
  checksum="$(sha256sum .lumber-hack/runs/001/development_plan.md | awk '{print $1}')"

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/resume.sh" 001 --quiet --json
  [ "$status" -eq 0 ]
  [ "$(sha256sum .lumber-hack/runs/001/development_plan.md | awk '{print $1}')" = "$checksum" ]
  [ "$(printf '%s\n' "$output" | jq -r '.skipped_steps | index("assess") != null')" = true ]
}

@test "resume reruns delegate when output lacks completion metadata" {
  seed_ready_run
  jq '.status="validated"' .lumber-hack/runs/001/meta.json > .lumber-hack/runs/001/meta.tmp
  mv .lumber-hack/runs/001/meta.tmp .lumber-hack/runs/001/meta.json
  printf '[{"discipline":"Architecture","context":"Stale output"}]\n' > .lumber-hack/runs/001/disciplines.json

  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/resume.sh" 001 --quiet --json
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.executed_steps[0]')" = delegate ]
  ! grep -q 'Stale output' .lumber-hack/runs/001/disciplines.json
}

@test "resume reruns realign and fails closed when apply completion evidence is removed" {
  seed_ticket_complete_run
  cp "$BATS_TEST_DIRNAME/../fixtures/ai_responses/tickets-approved.json" .lumber-hack/runs/001/tickets.json
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/resume.sh" 001 --quiet --json
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.executed_steps | join(",")')" = realign,apply ]

  rm -f .lumber-hack/runs/001/apply-attempt.json .lumber-hack/runs/001/apply-receipt.json
  jq '.status="realign_complete" | .realign={status:"completed"} | del(.apply)' .lumber-hack/runs/001/meta.json > .lumber-hack/runs/001/meta.tmp
  mv .lumber-hack/runs/001/meta.tmp .lumber-hack/runs/001/meta.json
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash "$LUMBERHACK_DIR/resume.sh" 001 --quiet --json
  [ "$status" -ne 0 ]
  [[ "$output" == *"ambiguous or partial apply attempt"* ]]
}

@test "private target-run scan starts in the preallocated run without allocating again" {
  create_run_fixture 001
  run env PATH="$TEST_PROJECT_DIR:$MOCK_BIN_DIR:$PATH" bash -c '
    source "$LUMBERHACK_DIR/funcs/helpers.sh"
    _setup
    _acquire_project_command_lock resume
    LH_PROJECT_LOCK_HANDOFF_TOKEN="${LH_PROJECT_LOCK_TOKEN:-}" \
      exec bash "$LUMBERHACK_DIR/run.sh" --lumberhack-internal-target-run 001 --lumberhack-internal-start-stage scan --assume --json "Build X"
  '
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | jq -r '.run_id')" = "001" ]
  [ ! -d .lumber-hack/runs/002 ]
}

@test "paused human summary names the selected run, not a completed pipeline" {
  run bash "$LUMBERHACK_DIR/run.sh" "Build test app" </dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"Pipeline paused"* && "$output" != *"Pipeline complete"* ]]
  [[ "$output" == *"lumberhack resume 001"* ]]
}
