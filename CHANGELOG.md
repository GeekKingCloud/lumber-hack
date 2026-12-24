# Changelog

## Unreleased

- Realign now requests a read-only JSON proposal and validates it locally. Resume refuses to cancel live work. Reference imports reject linked or out-of-scope paths.
- Atoshell stages outside the run, verifies creation counts and stops on uncertain writes. Dependency checks and gate renumbering preserve the intended prerequisites.
- A paused assessment no longer reports "Pipeline complete" and names the run to resume. Command help ships as plain text. Drafting requests omit repeated project context.

## [1.1.0] - 2026-08-10

### Changes

- Added an atomic candidate-state bundle and versioned slice dependency graph with stable slice identities, all semantic linker inputs bound into its digest, cross-discipline linking, direct prerequisite-frontier edges, explicit optional acceptance scope, and deterministic slice-to-ticket dependency mapping.
- Kept implementation proof local while giving distinct integrated acceptance slices an explicit non-implementation ticket contract; graph-derived dependencies preserve valid completion gates for exact prerequisites, and Realign dependency plus proof-ownership amendments reject blank justification and bind each diff to the substantive agent report.
- Moved linked-slice and generated-ticket JSON through file-backed jq inputs so large contexts, descriptions, flags, and source maps do not cross Windows command-line limits.
- Reduced the public workflow surface to `run`, `resume`, `retry`, `clean`, `check`, and `cancel`, plus setup/admin commands and their supported aliases.
- Added `retry|salvage|stim` as immutable planning-lineage recovery into a new monotonic run.
- Hardened retry preparation with source/destination link checks, before-and-after lineage hashing, automatic archival of rejected provisional runs, and fail-closed handling of ambiguous or partial apply evidence.
- Made apply attempts use unique request/result artifacts so a fresh adapter attempt cannot accept stale output from an earlier side-effect boundary.
- Made `run --json` emit one clean machine-readable document without decorative terminal output.
- Removed dispatcher, menu, help, alias, and documentation paths for the internal scan, assess, delegate, slice, ticket, realign, and apply stages.
- Made fresh `run` a full-pipeline contract and removed public stage-skipping guidance from run and resume.
- Added `lumberhack clean` with `mulch` and `sweep` aliases for prompt-first or explicit non-interactive archival of inactive runs, conservative completed-run filtering, keep selectors, live-work refusal, monotonic ID preservation, and structured cleanup reports.
- Made cleanup archival portable across Linux and macOS, and taught `cancel` to recover abandoned ownerless project-lock reservations safely.
- Hardened `check` with deterministic diagnosis independent of coding-agent report availability, redacted report-agent failures, stage-owned semantic recovery, fail-closed apply evidence identity, link-free run/report paths, structured lock contention, identity-bound numbered reports, and project-locked metadata-only repair with truthful before/after/remaining state.
- Hardened adapter and lifecycle boundaries with canonical link-free adapter slugs, exact imported-count receipts, complete inherited retry evidence, token-bound project-lock adoption, stable process and record identities for cancellation, terminal control sanitization, and preserved malformed metadata before bounded repair.
- Replaced public `run --scan-from` / `--assess-from` with repeatable `--scan SOURCE` / `--spec SOURCE`, with no compatibility aliases.
- Removed `resume --fix` / `--no-fix`; resume now performs bounded deterministic metadata reconstruction automatically when needed, while explicit repair remains `check --fix`.
- Removed `resume --assume` and `retry --assume`; continuation now reuses hashed run-owned invocation settings and source snapshots, while changing assumption mode requires a fresh `run --assume`.
- Added the Atoshell-style `-j` alias everywhere command-local `--json` is supported.

## [0.9.0] - 2026-06-22

### Changes

- Migrated assessment, delegation, slicing, and ticket generation to coding-agent task files; removed direct provider calls, endpoint/API-key config, and the old prompt caller split.
- Updated interactive `run` so scan setup comes before the concept, greenfield users can leave the current project/source path blank instead of cancelling before assessment, and assessment questions are answered one at a time in the terminal.
- Added a visible `run` step map, coding-agent resolution for natural-language source hints, and durable answered/skipped assessment question state so `resume` resumes the exact next unresolved question.
- Fixed interactive `resume` so assessment answering does not repeatedly replay the same question batch when a child answer pass cannot read from the terminal.
- Moved interactive assessment question prompts into the parent `run` command so Windows launchers can ask and save answers in the same terminal before `assess` validates them.
- Added `lumberhack resume [latest|RUN_ID]` with `redouble` and `unpause` aliases to recover interrupted or failed runs with cancellation and corruption preflight before continuing the pipeline.
- Changed `lumberhack run` to always start a fresh run; existing runs are resumed only through `lumberhack resume [latest|RUN_ID]`.
- Made `resume` resume unanswered assessment interviews from the latest run by default, with `--assume` available to let the configured coding agent apply recommended defaults.
- Added visible parent progress spinners while `run` waits on logged child stages, so long assessment/planning steps no longer look frozen.
- Reduced interactive spinner flicker by keeping wait messages stable and repainting only the animation frame.
- Added `VERBOSE_OUTPUT=false` as the default output mode so normal runs show prompts, stage changes, warnings, errors, and summaries while debug loop chatter remains available when requested.
- Made `run` the documented happy path, with interactive guidance for missing concepts, optional local scan/assess source prompts, and `--scan-from` / `--assess-from` pass-through flags.
- Replaced the fixed three-round assessment cap with configurable `LUMBERHACK_ASSESS_MAX_ROUNDS` readiness budget. Budget-reached or unvalidated assessments now stop before delegation instead of being treated as ready.
- Split command documentation into main commands (`run`, `check`, `cancel`) and advanced stage commands for recovery or deliberate manual control.
- Added lumber-hack command aliases in simple/lumber/cyberpunk groups, including `ticket` as the canonical ticket-generation command with `tag` and `map` aliases.
- Renamed ticket generation to the canonical `ticket` command, including `ticket-*` run artifacts and status fields.
- Renamed generated run Markdown artifacts to underscore names (`project_context.md`, `development_plan.md`, and `execution_memory.md`).
- Added `scan_metadata.json` as structured current-state evidence from `scan`, with fixtures and examples mirroring the generated artifact set.
- Added repeatable `scan --from PATH` / `--form PATH` source ingestion for files and folders, with copied current-state references under each run's `project-context/` bundle.
- Added repeatable `assess --from PATH` / `--form PATH` future-state source ingestion for files and folders, with coding-agent source summaries and copied references under each run's `spec/` bundle.
- Capitalized runtime prompt asset filenames and neutralized prompt examples so lumber-hack planning does not inherit one sample project's assumptions.
- Added ticket-manager adapter capabilities preflight so scaffold adapters fail before `apply` writes adapter requests.
- Sharded CI into concise timeout-visible test jobs plus Linux, macOS, and Windows smoke jobs, installed launcher checks, a required-job aggregator, and a shard coverage guard.
- Added `check` for numbered coding-agent run reports and optional `--fix` repair attempts.
- Added `cancel` for project-scoped cleanup of registered lumber-hack process trees, project locks, and run locks without mutating ticket queues or archived runs.
- Added a checked-in `VERSION` file plus `lumberhack version`, `lumberhack --version`, and `lumberhack -v`.
- Added npm/Bun package metadata and package-manager launchers for `lumberhack`, `lumber`, `lh`, and `lumber-hack`, with package smoke coverage across Linux, macOS, and Windows.
- Added GitHub release-triggered npm publishing through trusted publishing, gated by `v*` tags that match both `package.json` and `VERSION`.
- Published the npm package under `lumber-hak` because the npm registry rejects the intended `lumber-hack` package name; installed commands remain `lumberhack`, `lumber`, `lh`, and `lumber-hack`.
- Aligned CLI flag handling with the shared dispatcher contract: `--quiet|-q` remains global, `--json` is command-local for structured-output workflow commands, and the old `-j` JSON alias is rejected.
- Tightened command parsers so commands that do not intentionally accept concepts, selectors, or filters reject unexpected positional arguments before doing work.
- Simplified lifecycle command flags: `init`, `install`, and `uninstall` reject JSON mode, while command-local help remains available for the documented CLI surface.
- Fixed install/update/uninstall paths to `$HOME/lumber-hack` and `$HOME/.local/bin`; tests isolate those paths by setting `HOME`.
- Removed hidden lumber-hack ambient environment behavior knobs; runtime behavior now comes from visible CLI flags, `.lumber-hack/config.env`, and standard shell infrastructure.
- Hardened `.lumber-hack/config.env` loading so project config is parsed as inert key/value data instead of executed as shell code.
- Stopped `update` from executing a remote installer when the install directory is not a git checkout; it now prints manual reinstall instructions.
- Taught `install` and `update` to detect package-manager installs and print npm/Bun update or reinstall guidance instead of treating them as git checkout installs.
- Normalized generated config examples to keep numeric timeout and delay values unquoted, matching the adjacent tool config style.
- Moved `ADAPTER` and `CODING_AGENT` to the top of generated config examples so adapter selectors match their importance in the workflow.
- Made `scan` coding-agent-only current-state discovery, with no deterministic fallback, no concept input, and no `--deep` flag.
- Moved the build concept to `assess [concept]` and `run [concept]`, removed `--force`, and tightened assessment around a moderated planning interview with recommended defaults.
- Replaced public stage suppression with lifecycle-driven `resume` and immutable-lineage `retry` continuation.
- Removed `apply --adapter`; adapter import now uses only `ADAPTER` from `.lumber-hack/config.env`.
- Moved `apply` to the ticket-manager adapter boundary using deterministic request/response JSON instead of asking a coding agent to interpret adapter instructions.
- Added deterministic `adapter.sh` entrypoints for coding-agent adapters under `adapters/coding_agents/<adapter>/` and ticket-manager adapters under `adapters/ticket_managers/<adapter>/`.
- Removed undocumented `CODEX_CMD` and `CLAUDE_CMD` executable overrides; coding-agent adapters resolve installed commands from `PATH`.
- Made Claude inspect mode use read-only planning permissions instead of accepting edits.
- Updated interactive `init` so it can write both ticket-manager `ADAPTER` and available coding-agent `CODING_AGENT` selections.
- Added `realign-flags.json` and `realign-flags.md` warning artifacts for final-review concerns that should not block adapter apply.
- Coordinated verification ownership across ticket generation and realign so expensive target-runtime proof has one primary owner by default, legitimate re-proof and cheap regression reruns remain allowed, and redundant proof-only work is consolidated or flagged before apply.
- Bounded deterministic timing-size correction to one tier from the original draft recommendation, capped automatic correction at `L`, and removed repeated heuristic ratcheting that could turn ordinary focused tickets into `XL` work.
- Fixed clean realign approvals so stale `realign-flags.json` and `realign-flags.md` files from previous attempts are removed instead of being reported again.
- Hardened run resume tests around stage completion metadata so existing delegate, realign, and apply artifacts are only trusted when the matching stage has actually completed.
- Renamed legacy pre-realign prompt, fixture, and helper surfaces to the public `realign` and `assessment_iterations` terminology.
- Clarified that `tests/fixtures/regenerate_fixtures.sh` is maintainer refresh tooling and requires either root `.lumber-hack/config.env` or explicit `--config <path>`.
