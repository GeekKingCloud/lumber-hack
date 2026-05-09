# Agent Fixture Contract

This directory contains generated run artifacts plus a small number of
scenario-shaped fixtures for parser, realign, and apply tests.

Small canned assessment-loop helpers live separately under
`tests/fixtures/assessment_iterations/`. Those files are the assessment
fixtures consumed by unit tests.

## Live-Run Artifacts

`tests/fixtures/regenerate_fixtures.sh` refreshes these files from a live
coding-agent run:

- `project_context.md`
- `scan_metadata.json`
- `project-context/analysis.md`
- `project-context/metadata.json`
- `development_plan.md`
- `execution_memory.md`
- `disciplines.json`
- `slices.json`
- `slice-flags.json`
- `slice-flags.md`
- `unapproved_tickets.json`
- `ticketer-flags.json`
- `ticketer-flags.md`
- `tickets.json`
- `assessment/assessment-initial.md`

Read the top-level live-run files in that order to follow the representative
pipeline from scan through realign. `.lumberhack.example/runs/001` mirrors the
top-level generated run artifacts, plus `meta.json`, so the example folder
stays representative of a complete run.

## Derived Fixtures

These files are mechanically derived from live-run artifacts by
`regenerate_fixtures.sh`:

- `disciplines-minimal.json`: the first item from `disciplines.json`, used by
  focused resume-path tests.

## Scenario Fixtures

These files are intentionally hand-maintained or scenario-shaped. They are not
part of the live refresh promise:

- `tickets-approved.json`: the patched approval queue used by apply tests and
  the test coding-agent realign patch path.
- `tickets-pre-realign.json`: the draft queue used to exercise realign repair
  behavior before approval.

If one of these files changes, update it with the test path it supports in
mind. Do not imply it came from the current live regenerated run.

## Regeneration

Use `tests/fixtures/regenerate_fixtures.sh --config <path>` to rebuild the
live-run artifacts from a live coding-agent run, or create root
`.lumberhack/config.env` and run the script without arguments.

Tests consume checked-in fixtures directly; regeneration is maintainer refresh
tooling, not part of the normal unit-test path.

Do not hand-edit live-run artifacts. If those artifacts need to change, prefer
regenerating them from the script so the representative run stays internally
consistent.
