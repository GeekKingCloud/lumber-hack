# lumber-hack V1 Alignment Plan

## Summary

Bring lumber-hack up to the same release-readiness bar Reef and Atoshell now have, without blindly copying Reef's architecture. lumber-hack remains the planning and queue-generation tool: agent and LLM work should own ambiguous planning judgment, while deterministic shell should own config, run state, adapter import, validation, locks, and filesystem changes.

The main goals are to remove old project-domain bias, strengthen scan/context contracts, align naming/style/docs/tests, shard CI like the other tools, and make examples/fixtures prove the real generated layout.

## Key Changes

### Public contract and docs

- Update `README.md`, `AGENTS.md`, `STYLE.md`, `tests/README.md`, and `CHANGELOG.md` to match the current CLI and v1 behavior.
- Fix the `assess` contract drift: it should ask all materially useful planning questions for the current iteration, not artificially one question at a time.
- Document why lumber-hack keeps `execution_memory.md`: it is planning support context, unlike Reef, and should remain lumber-hack-owned.

### Run artifact naming and layout

- Rename generated run files to underscore names: `project_context.md`, `development_plan.md`, and `execution_memory.md`.
- Update all code, prompts, docs, tests, `.lumberhack.example`, and fixtures to use only underscore filenames after migration.
- Add update/migration behavior for existing hyphenated run artifacts, but new runs should write only the v1 names.
- Keep `.lumberhack/runs/<id>/` visible and user-facing; do not copy Reef's `.reef/internal` split because lumber-hack run outputs are part of the planning product.

### Prompt and agent boundary cleanup

- Capitalize prompt Markdown filenames while preserving sensible folders, for example `prompts/agent/SCAN.md`.
- Strengthen `scan` to match Reef's context-scan quality: direct repo inspection, maturity classification, evidence, architecture, key files, conventions, verification commands, constraints, and missing foundations.
- Add a small structured scan contract, preferably a JSON sidecar or required metadata block, so deterministic realign logic does not scrape loose prose.
- Remove desktop/media/project-specific examples and heuristics from generic prompts and core logic. Keep the fixed discipline taxonomy, but make examples neutral.
- Centralize discipline definitions so `assess`, `delegate`, `slice`, `ticket`, docs, and validators cannot drift.

### Deterministic adapter and config behavior

- Keep `apply` and ticket-manager adapter writes deterministic. Unlike Reef's agent-first ticket-manager operations, lumber-hack is importing planned tickets and should not use a coding agent for exact adapter mutations.
- Add adapter capability/status checks so scaffold adapters are reported as scaffolded instead of failing only at apply time.
- Tighten the Atoshell adapter guide and script behavior around installed CLI usage, initialization, and update expectations.
- Add a parity guard between `_config_template()` and `.lumberhack.example/config.env`.
- Replace raw appended config-update keys with section-aware, comment-preserving migration output.

### Style and structure

- Normalize section headers and spacing across command scripts, helper modules, and tests.
- Add light high-level comments to complex helper modules, especially run state, config migration, adapter registry, realign heuristics, and prompt assembly.
- Thin `funcs/helpers.sh` or move startup instrumentation into a focused module so helpers stays bootstrap/source-order glue.
- Decide `aborted-runs` deliberately: either keep it with a documented lumber-hack-specific reason or rename to `failed-runs` with migration coverage.

## Test Plan

### CI and static gates

- Rewrite `.github/workflows/test.yml` into named shards like Reef and Atoshell.
- Add a guard that every `tests/unit/*.bats` file is assigned to a shard.
- Add `permissions: contents: read`.
- Add Windows smoke coverage for Git Bash, `.cmd` launcher behavior, help/version/error paths, and installer wrapper basics.

### Focused local tests

- Run Windows-native checks with `bats.cmd`, not WSL.
- Start with config/init/update/example/fixture tests, then prompt/scan/assess tests, then apply/adapter tests.
- Run broad unit suites only after focused gates pass.

### Regression coverage

- Add tests for underscore artifact migration and new-run output.
- Add prompt tests proving capitalized prompt assets are used and stable role text does not drift inline.
- Add scan contract tests for maturity classification and structured sidecar/metadata.
- Add docs/CLI drift tests for command inventory, `--json`, no `-j`, and assessment question behavior.
- Extend `.lumberhack.example` tests so the example mirrors real generated artifacts, including realign flag files if they are guaranteed outputs.

## Assumptions

- lumber-hack is still pre-v1 enough for a hard public cleanup, but existing local run folders should be migrated where practical.
- Reef's lessons apply as principles, not a forced architecture copy.
- `execution_memory.md` stays in lumber-hack.
- Ticket-manager `apply` stays deterministic.
- Domain-specific heuristics should not remain in generic core unless they become explicit optional profiles.
