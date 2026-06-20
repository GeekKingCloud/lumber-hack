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

On Windows, run the suites from the repo root with the installed `bats.cmd`
wrapper so they execute through the local Git Bash / MSYS environment:

```text
bats.cmd tests/unit
bats.cmd tests/unit/adapters
```

`bats tests/` is not the recommended contributor entrypoint right now because discovery is not reliable in this repo.

## CI Shards

GitHub Actions runs the same unit surface in timeout-visible shards:

| Job label | Coverage |
|---|---|
| `Core/config` | dispatcher, command aliases, config, public boundaries, package metadata, install/update/uninstall, and basic helpers |
| `Planning/prompts` | scan, assessment, delegation, slicing, ticketing, prompt context, fixtures, and generated examples |
| `Pipeline/state` | run selection, locks, cancel/check, pipeline orchestration, realign, and ticket contracts |
| `Adapters/apply` | adapter registry, coding-agent adapters, ticket-manager adapters, and apply preflight |

The workflow includes a shard coverage guard. When a new unit Bats file is added anywhere under `tests/unit/`, update `.github/workflows/test.yml` in the same change.

CI also runs `Package smoke` across npm and Bun on Linux, macOS, and Windows. Those jobs inspect the package tarball, install it globally, and verify direct command invocation for the supported names.

`OS smoke` runs platform smoke checks for Linux, macOS, and Windows. Those jobs syntax-check shipped shell entrypoints, exercise repo-local launchers, and verify installed command wrappers for the supported command names.

## Coverage

- `tests/unit/` covers helpers, run management, the dispatcher, the pipeline scripts, and LLM utilities.
- Public commands should each have a dedicated unit test file.
- `tests/unit/adapters/ticket_managers/<adapter>/` covers ticket-manager adapter contracts.
- `tests/unit/adapters/coding_agents/<adapter>/` covers coding-agent adapter contracts.
- Adapter test directories may include a mock CLI so the suite can validate adapter behavior without a real install or external services.
- Help text and human-facing CLI output should stay aligned with the shipped scripts, including ASCII banner and section formatting.
- Command-local flag behavior belongs in `tests/unit/cli_flags.bats`: `--json` is only for structured-output workflow commands, and `-j` is rejected everywhere.
- Public config boundary coverage belongs in `tests/unit/public_config_boundaries.bats`. Production behavior must not be controlled by ambient `LH_*`, `LUMBERHACK_RUN_ID`, or `LUMBERHACK_DEP_*` values.

## Conventions

- Use `tests/helpers/setup.bash` to create isolated temp projects.
- Stub `_llm_call` in sourced helper tests that exercise LLM-backed helpers.
- Use the test coding-agent adapter in tests that invoke `scan`, coding-agent repair/check paths, or full `run`; use a test ticket-manager adapter for `apply`.
- Export `_llm_extract_json` when a subprocess needs it.
- `tests/fixtures/sample_project/` is the realistic TrackShift planning seed used to generate the captured AI fixtures.
- `tests/fixtures/ai_responses/` contains captured live TrackShift run artifacts plus documented derived and scenario fixtures.
- `tests/fixtures/assessment_iterations/` contains small synthetic fixtures used to exercise iterative assessment paths in unit tests.
- `tests/fixtures/ai_responses/README.md` documents fixture ownership and regeneration scope.
- `tests/fixtures/assessment_iterations/README.md` documents the purpose of the assessment-loop helpers.
- `tests/fixtures/regenerate_fixtures.sh` is maintainer refresh tooling. It rebuilds the checked-in fixtures from a live coding-agent + AI run using either root `.lumber-hack/config.env` or `--config <path>`.

## Adding Tests

- New command behavior belongs in `tests/unit/`.
- New ticket-manager adapter behavior belongs in `tests/unit/adapters/ticket_managers/<adapter>/`. New coding-agent adapter behavior belongs in `tests/unit/adapters/coding_agents/<adapter>/`.
- Adapter test directories may include mock executables or other local fixtures needed to simulate the target adapter.
- Add a regression test for every bug fix that changes runtime behavior.
