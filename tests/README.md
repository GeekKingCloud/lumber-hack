# lumber-hack Test Suite

## Layout

```text
tests/
├── fixtures/
│   ├── ai_responses/
│   ├── assessment_iterations/
│   │   └── assessment/
│   └── sample_project/
├── helpers/
│   └── setup.bash
└── unit/
    └── adapters/
        ├── ticket_managers/
        │   └── <adapter>/
        └── coding_agents/
            └── <adapter>/
```

## Supported Commands

Run the suites explicitly:

```bash
bats tests/unit
bats tests/unit/package.bats
bats tests/unit/adapters
```

For focused development and CI-equivalent shard selection, use the local runner. It reads shard membership directly from `.github/workflows/test.yml`, so the workflow remains the single inventory:

```bash
tests/run-unit.sh --shard core-config
tests/run-unit.sh --shard pipeline-state --filter '^resume '
tests/run-unit.sh tests/unit/package.bats
tests/run-unit.sh --list --all
```

Execution is serial by default. On Linux, `--jobs N` enables opt-in Bats parallelism when GNU `parallel` or `rush` is installed. Keep native Windows and macOS CI in the release gate; local Linux parallelism does not replace platform coverage.

On Windows, run the suites from the repo root with the installed `bats.cmd`
wrapper so they execute through the local Git Bash / MSYS environment:

```text
bats.cmd tests/unit
bats.cmd tests/unit/adapters
```

`bats tests/` is not the recommended contributor entrypoint right now because discovery is not reliable in this repo.

## Release Confidence Pass

For local release signoff, start with focused checks that cover the release-facing surfaces most likely to regress:

These examples use the Windows `bats.cmd` wrapper; on Unix-like shells, use `bats` with the same file list.

```bash
bats.cmd --print-output-on-failure tests/unit/package.bats
bats.cmd --print-output-on-failure tests/unit/assess.bats
bats.cmd --print-output-on-failure tests/unit/run.bats tests/unit/resume.bats tests/unit/retry.bats
bats.cmd --print-output-on-failure tests/unit/check.bats tests/unit/apply.bats tests/unit/project_lock.bats
bats.cmd --print-output-on-failure tests/unit/lumber-hack.bats
bats.cmd --print-output-on-failure tests/unit/style.bats
git diff --check
```

Treat local release confidence as the combination of focused local evidence plus GitHub Actions unit shards, package smoke, and OS smoke jobs. On Windows, do not block release only because a broad Bats command times out before producing a useful assertion; block on a reproducible failing assertion, broken package smoke, broken OS smoke, or missing workflow coverage for a Bats file.

## CI Shards

GitHub Actions runs the same unit surface in timeout-visible shards:

| Job label          | Coverage                                                                                                                              |
|--------------------|---------------------------------------------------------------------------------------------------------------------------------------|
| `Core/config`      | dispatcher, public aliases, removed-stage rejection, config boundaries, package metadata, install/update/uninstall, and basic helpers |
| `Planning/prompts` | scan, assessment, delegation, slicing, ticketing, prompt context, fixtures, and generated examples                                    |
| `Pipeline/state`   | run/resume/retry selection, locks, cancel/check/clean, pipeline orchestration, realign, and ticket contracts                          |
| `Adapters/apply`   | adapter registry, coding-agent adapters, ticket-manager adapters, and apply preflight                                                 |

The workflow includes a shard coverage guard. When a new unit Bats file is added anywhere under `tests/unit/`, update `.github/workflows/test.yml` in the same change.

CI also runs `Package smoke` across npm and Bun on Linux, macOS, and Windows. Those jobs inspect the package tarball, install it globally, and verify direct command invocation for the supported names.

`OS smoke` runs platform smoke checks for Linux, macOS, and Windows. Those jobs syntax-check shipped shell entrypoints, exercise repo-local launchers, and verify installed command wrappers for the supported command names.

## Coverage

- `tests/unit/` covers helpers, run management, the dispatcher, the pipeline scripts, coding-agent task helpers, and JSON extraction utilities.
- Public lifecycle commands should each have a dedicated unit test file.
- `tests/unit/adapters/ticket_managers/<adapter>/` covers ticket-manager adapter contracts.
- `tests/unit/adapters/coding_agents/<adapter>/` covers coding-agent adapter contracts.
- Adapter test directories may include a mock CLI so the suite can validate adapter behavior without a real install or external services.
- Help text and human-facing CLI output should stay aligned with the public dispatcher, including ASCII banner and section formatting.
- Internal stages and their former aliases must have functional dispatcher-rejection coverage; do not replace that boundary with README-shape assertions.
- Command-local flag behavior belongs in `tests/unit/cli_flags.bats`: `--json|-j` is only for structured-output workflow commands, and non-JSON commands reject both forms.
- Public config boundary coverage belongs in `tests/unit/public_config_boundaries.bats`. Production behavior must not be controlled by ambient `LH_*`, `LUMBERHACK_RUN_ID`, or `LUMBERHACK_DEP_*` values.

## Unit Test Ownership

- `tests/unit/adapter_boundaries.bats` owns core/adapter separation and adapter fixture boundaries.
- `tests/unit/adapter_registry.bats` owns adapter registry discovery and selection helpers.
- `tests/unit/agent_tasks.bats` owns reusable coding-agent task prompt, output-file, fallback, and validation helpers.
- `tests/unit/apply.bats` owns ticket import preflight, adapter invocation, and apply history behavior.
- `tests/unit/assess.bats` owns assessment rounds, source ingestion, named-reference research, answers, and budget stopping.
- `tests/unit/assessment_helpers.bats` owns development-plan parsing, metadata, answers, and assessment helper contracts.
- `tests/unit/cancel.bats` owns live-process cancellation, lock cleanup, and cancel JSON/human output.
- `tests/unit/check.bats` owns deterministic and human diagnosis schemas, recorded-status versus contiguous-prefix boundaries, stage-aware guidance, report-agent redaction/no-agent fallback, apply fail-closed behavior, live-work and lock-contention guidance, arbitrary-width report IDs, atomic report publication, path containment, deterministic report identity, bounded metadata repair/no-op outcomes, and post-fix rechecks.
- `tests/unit/clean.bats` owns candidate classification, selector validation, prompt decisions, live-work refusal, archival, and monotonic IDs.
- `tests/unit/resume.bats` owns resume selection and resume-triggered check-fix routing.
- `tests/unit/retry.bats` owns immutable planning-lineage selection, prefix validation, source safety, apply reconciliation, and retry summaries.
- `tests/unit/cli_flags.bats` owns public flag boundaries, JSON flag placement, and rejected shorthand.
- `tests/unit/coding_agent.bats` owns coding-agent adapter loading, task invocation, timeout handling, and prompt handoff.
- `tests/unit/delegate.bats` owns discipline generation and delegate output contracts.
- `tests/unit/dependency_registry.bats` owns dependency lookup and missing-tool reporting.
- `tests/unit/example_layout.bats` owns the shipped `.lumber-hack.example` run fixture layout.
- `tests/unit/execution_context.bats` owns generated execution memory and downstream planning context.
- `tests/unit/fixtures.bats` owns fixture shape, provenance markers, and fixture refresh assumptions.
- `tests/unit/helpers.bats` owns bootstrap helpers, config loading, path resolution, and shared error handling.
- `tests/unit/init.bats` owns project initialization, generated config creation, and `.gitignore` setup.
- `tests/unit/install.bats` owns installer wrappers, command aliases, and install-path behavior.
- `tests/unit/json_extract.bats` owns neutral JSON extraction from coding-agent output.
- `tests/unit/lumber-hack.bats` owns dispatcher help, aliases, version output, menu dispatch, and command routing.
- `tests/unit/package.bats` owns package metadata, bin entries, tarball contents, and npm/Bun launcher smoke.
- `tests/unit/pipeline.bats` owns stage prerequisites, pipeline sequencing, and timeout budget lookup.
- `tests/unit/prints.bats` owns human output helpers, quiet mode, and terminal formatting.
- `tests/unit/process_registry.bats` owns process registry files, stale process detection, and cleanup records.
- `tests/unit/project_lock.bats` owns command lock acquisition, contention reporting, and stale lock cleanup.
- `tests/unit/prompt_context.bats` owns prompt assembly for scan, assess, delegate, slice, ticket, realign, and execution memory.
- `tests/unit/prompts.bats` owns prompt asset presence and task prompt contract checks.
- `tests/unit/public_config_boundaries.bats` owns public config names and rejection of hidden ambient env controls.
- `tests/unit/realign_heuristics.bats` owns deterministic realign repair and flag heuristics.
- `tests/unit/realign.bats` owns internal realign stage behavior, review output, approval gates, and final queue writing.
- `tests/unit/run.bats` owns guided full-pipeline control, fresh-run behavior, source routing, and run JSON summaries.
- `tests/unit/runs.bats` owns run id allocation, latest-run resolution, and run directory helpers.
- `tests/unit/scan_context.bats` owns scan source context preservation, reference indexing, and scan prompt inputs.
- `tests/unit/scan.bats` owns internal scan stage behavior, project context updates, metadata, and JSON output.
- `tests/unit/slice.bats` owns slice generation, discipline filters, repair loops, and slice flags.
- `tests/unit/style.bats` owns shell section-header attachment, common banner casing, and dispatcher alias alignment.
- `tests/unit/ticket.bats` owns draft ticket generation, filters, repair loops, and ticket contract failures.
- `tests/unit/tickets.bats` owns ticket schema validation, canonicalization, and merge helpers.
- `tests/unit/uninstall.bats` owns uninstall cleanup and wrapper removal.
- `tests/unit/update.bats` owns self-update guidance, project sync, and config template refresh.
- `tests/unit/adapters/coding_agents/claude/claude.bats` owns Claude coding-agent adapter command construction.
- `tests/unit/adapters/coding_agents/codex/codex.bats` owns Codex coding-agent adapter command construction.
- `tests/unit/adapters/ticket_managers/atoshell/atoshell.bats` owns Atoshell ticket-manager adapter import/export behavior. It also replays Atoshell's recorded real output (`tests/fixtures/atoshell`) and, with `ATOSHELL_CHECKOUT=/path/to/atoshell`, runs the adapter against that real CLI.

## Conventions

- Use `tests/helpers/setup.bash` to create isolated temp projects.
- Stub `_coding_agent_run` or use the test coding-agent adapter for sourced helper tests that exercise agent-backed helpers.
- Use the test coding-agent adapter in tests that invoke `scan`, optional check narration, or full `run`; use a test ticket-manager adapter for `apply`.
- Check repair tests must prove the bounded changed-path set and artifact state before and after deterministic mutation. A generated `fix.md` alone is not repair evidence; assert `attempted`, `outcome`, `method`, `changed_paths`, `before`, `after`, and `remaining`, plus lock release or refusal as appropriate. Every non-mutating branch must retain `method: null` and `changed_paths: []`.
- Source `funcs/json_extract.sh` or `funcs/helpers.sh` when a subprocess needs JSON extraction helpers.
- `tests/fixtures/sample_project/` is the realistic TrackShift planning seed used to generate the captured AI fixtures.
- `tests/fixtures/ai_responses/` contains captured live TrackShift run artifacts plus documented derived and scenario fixtures.
- `tests/fixtures/assessment_iterations/` contains small synthetic fixtures used to exercise iterative assessment paths in unit tests.
- `tests/fixtures/ai_responses/README.md` documents fixture ownership and regeneration scope.
- `tests/fixtures/assessment_iterations/README.md` documents the purpose of the assessment-loop helpers.
- `tests/fixtures/regenerate_fixtures.sh` is maintainer refresh tooling. It rebuilds the checked-in fixtures from a live coding-agent run using either root `.lumber-hack/config.env` or `--config <path>`.

## Adding Tests

- New command behavior belongs in `tests/unit/`.
- New ticket-manager adapter behavior belongs in `tests/unit/adapters/ticket_managers/<adapter>/`. New coding-agent adapter behavior belongs in `tests/unit/adapters/coding_agents/<adapter>/`.
- Adapter test directories may include mock executables or other local fixtures needed to simulate the target adapter.
- Add a regression test for every bug fix that changes runtime behavior.
