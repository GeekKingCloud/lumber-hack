# Changelog

## [Unreleased]

### Changes

- Renamed generated run Markdown artifacts to underscore names (`project_context.md`, `development_plan.md`, and `execution_memory.md`) and added update-time migration for older run folders.
- Added `scan_metadata.json` as structured current-state evidence from `scan`, with fixtures and examples mirroring the generated artifact set.
- Capitalized runtime prompt asset filenames and neutralized prompt examples so Lumberhack planning does not inherit one sample project's assumptions.
- Added ticket-manager adapter capabilities preflight so scaffold adapters fail before `apply` writes adapter requests.
- Sharded CI into concise timeout-visible test jobs plus a Windows smoke job and shard coverage guard.
- Added `check` for numbered coding-agent run reports and optional `--fix` repair attempts.
- Added `cancel` for project-scoped cleanup of registered Lumberhack process trees, project locks, and run locks without mutating ticket queues or archived runs.
- Added a checked-in `VERSION` file plus `lumberhack version`, `lumberhack --version`, and `lumberhack -v`.
- Aligned CLI flag handling with the shared dispatcher contract: `--quiet|-q` remains global, `--json` is command-local for structured-output workflow commands, and the old `-j` JSON alias is rejected.
- Tightened command parsers so commands that do not intentionally accept concepts, selectors, or filters reject unexpected positional arguments before doing work.
- Simplified lifecycle commands: `init`, `install`, and `uninstall` no longer expose command-local help or JSON modes, while `update --help` remains for `--walk`.
- Fixed install/update/uninstall paths to `$HOME/.lumberhack` and `$HOME/.local/bin`; tests isolate those paths by setting `HOME`.
- Removed hidden Lumberhack ambient environment behavior knobs; runtime behavior now comes from visible CLI flags, `.lumberhack/config.env`, and standard shell infrastructure.
- Hardened `.lumberhack/config.env` loading so project config is parsed as inert key/value data instead of executed as shell code.
- Stopped `update` from executing a remote installer when the install directory is not a git checkout; it now prints manual reinstall instructions.
- Normalized generated config examples to keep numeric timeout and delay values unquoted, matching the shared Reef/Atoshell config style.
- Moved `ADAPTER` and `CODING_AGENT` to the top of generated config examples so adapter selectors match their importance in the workflow.
- Made `scan` coding-agent-only current-state discovery, with no deterministic fallback, no concept input, and no `--deep` flag.
- Documented and enforced Bash 4.3+ as the shell baseline so stock macOS `/bin/bash` fails fast with modern Bash install guidance instead of failing mid-command.
- Moved the build concept to `assess [concept]` and `run [concept]`, removed `--force`, and tightened assessment around a moderated planning interview with recommended defaults.
- Replaced `run` stage suppression flags with single-use `--skip`, which accepts comma-separated and space-separated stage names and validates required artifacts before continuing.
- Removed `apply --adapter`; adapter import now uses only `ADAPTER` from `.lumberhack/config.env`.
- Moved `apply` to the ticket-manager adapter boundary using deterministic request/response JSON instead of asking a coding agent to interpret adapter instructions.
- Added deterministic `adapter.sh` entrypoints for coding-agent adapters under `adapters/coding_agents/<adapter>/` and ticket-manager adapters under `adapters/ticket_managers/<adapter>/`.
- Removed undocumented `CODEX_CMD` and `CLAUDE_CMD` executable overrides; coding-agent adapters resolve installed commands from `PATH`.
- Made Claude inspect mode use read-only planning permissions instead of accepting edits.
- Updated interactive `init` so it can write both ticket-manager `ADAPTER` and available coding-agent `CODING_AGENT` selections.
- Added `realign-flags.json` and `realign-flags.md` warning artifacts for final-review concerns that should not block adapter apply.
- Renamed legacy pre-realign prompt, fixture, and helper surfaces to the public `realign` and `assessment_iterations` terminology.
- Clarified that `tests/fixtures/regenerate_fixtures.sh` is maintainer refresh tooling and requires either root `.lumberhack/config.env` or explicit `--config <path>`.
