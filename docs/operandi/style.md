# Lumberhack Style Guide

This file preserves the project style guide that previously lived in the root STYLE.md. The root STYLE.md has been retired; agents and contributors should load this file through AGENTS.md or docs/operandi/README.md.

---

# lumber-hack Development Style Guide

This guide is for contributors working on lumber-hack itself. `README.md` is the user contract; `AGENTS.md` is the agent-facing contract.

## Architecture

- `lumber-hack.sh` is the top-level dispatcher and interactive menu.
- Each public command lives in its own `*.sh` script.
- Planning stage scripts are internal orchestration units and are never routed by the public dispatcher.
- Shared bootstrap and project resolution helpers live in `funcs/helpers.sh`.
- Output mode and rendering live in `funcs/output.sh` and `funcs/prints.sh`.
- Config loading and config mutation live in `funcs/config.sh`.
- Run lifecycle and run path helpers live in `funcs/runs.sh`.
- Run cleanup classification, read-only live-work queries, and archival moves live in `funcs/run_cleanup.sh`.
- Planning-lineage retry validation and copy helpers live in `funcs/run_retry.sh`.
- Assessment document parsing and mutation live in `funcs/assessment.sh`.
- Delivery-target artifact parsing, inference, and validation live in `funcs/delivery_target.sh`.
- Prompt assembly lives in `funcs/prompt_context.sh`.
- Pipeline orchestration and stage prerequisites live in `funcs/pipeline.sh`.
- Ticket contract and flag helpers live in `funcs/tickets.sh`.

## Source of Truth

- The shipped CLI in `lumber-hack.sh` is the public contract.
- Keep command names, options, and examples in sync across:
  - `lumber-hack.sh`
  - `bin/lumberhack`
  - `bin/lumber`
  - `bin/lh`
  - `bin/lumber-hack`
  - `bin/lumberhack.js`
  - `package.json`
  - each public command file header comment
  - `README.md`
  - `AGENTS.md`
  - `tests/README.md`
- Keep `package.json` name set to `lumber-hak` for npm publishing. npm rejects the intended `lumber-hack` package name; do not work around this by mutating the package name only inside the publish workflow.
- Keep public command aliases in simple, lumber-themed, cyberpunk order.
- Keep internal stage names and former aliases out of dispatcher, menu, help, and end-user docs.
- Do not document commands, files, flags, or workflows that do not exist in the current codebase.

## Shell Standards

### Required structure for project-aware commands

Use this pattern unless the script is truly standalone:

1. Start with `set -euo pipefail`.
2. Source `funcs/helpers.sh`.
3. Call `_setup` before touching project state.
4. Use banner comments for major sections.
5. Keep public command headers in this order: title line, `Usage:`, then examples/options blocks.

Internal stage headers instead identify the stage number and contract, state that the file is not a public CLI command, and list only orchestration-facing options. They do not advertise dispatcher usage or aliases.

Standalone scripts such as `install.sh` and `uninstall.sh` may stay self-contained, but should still follow the same header/comment style.

### Layout and alignment

- Treat aligned text as part of the house style, not incidental formatting.
- Treat any visually aligned block as adjacent vertical lists, not one padded left blob.
- In shell `case` arms, help listings, command menus, comment headers, flag groups, and other columnar blocks, start the next column exactly 2 spaces after the longest item in the previous column.
- In `|`-separated command or alias blocks, each alias position is its own vertical column. The `— description` column is just the final column in that sequence.
- In one contiguous block, shorter rows must preserve the width of later empty columns so the final description column still aligns with rows that have more aliases.
- After the last real item on a row, do not render placeholder `|` separators for those empty trailing columns; pad with spaces only until the description column.
- Preserve that same 2-space rule when adding aliases, flags, descriptions, or assignment columns later.
- In `case` arms that assign `CMD=...`, align the assignment column 2 spaces after the longest matcher pattern in that contiguous block.
- In flag-parsing `case "$1"` blocks, a tiny `--help|-h` arm may stay one line, but other flag arms should prefer multi-line bodies for readability when they set state or shift arguments.
- Apply the same scan-friendly alignment to Markdown tables in `README.md`, `AGENTS.md`, and `tests/README.md`.
- Human-facing command lists use aligned columns plus an em dash before the description.
- Use the `# ── Section ─────` banner form for shell section dividers in tracked scripts and tests. Do not mix it with older `# -- Section ---` dividers inside the same project.
- Runtime banner framing should prefer ASCII boxes that match the actual CLI output.

### Applying the alignment rules

Alignment drifts when it is edited row-by-row and checked by eye. Apply the rules above as a measured, whole-block, whole-surface operation:

1. **Inventory every columnar surface before editing any of them.** For the public command family that means the interactive menu `printf` block, the help `printf` block, the dispatcher header comment block, the `case` dispatch arms, and the matching tables and examples in `README.md`, `AGENTS.md`, and `tests/README.md`. They are one shared surface; a row changed in one place must be re-checked in all of them.
2. **Unify wording before aligning.** A command's description must be word-for-word identical across the menu, help output, header comment, and README. Pick the most accurate wording once, propagate it everywhere, then align. Aligning strings that are about to change is wasted work.
3. **Parse each contiguous block as a grid, not as padded strings.** Split every row into its cells — in the menu, `N) name` is one cell; in help and header listings, the canonical name and each alias position are separate cells; the `— description` is always the final cell. Blocks are scoped: a new block (menu vs help vs header) gets its own measured widths.
4. **Compute column widths — never eyeball them.** A column starts exactly 2 spaces after the widest cell in the previous column across *all* rows of the block. Include the awkward rows when measuring: double-digit menu numbers, alias cells that are flags, and rows with no aliases at all. When any cell changes width, recompute and rewrite the entire block — one longer item reflows every row.
5. **Verify by counting characters, not by looking.** Confirm with byte-exact checks: `grep -F` for the exact expected row, or a diff of the full block against the intended layout. Terminal rendering can look aligned while being off by one, especially around `—` and `|`.
6. **Compare the shipped CLI to the docs byte-for-byte.** Run `bash lumber-hack.sh help` and the menu, and diff the output against the `README.md` examples. Doc examples are exact transcripts of runtime output, not approximations.
7. **Pin the drift-prone rows in tests.** Keep Bats assertions on the rows that historically fall off the grid: the widest row, rows with no aliases, rows whose alias is a flag, the first double-digit menu row, and the menu title banner. Extend these pins when adding commands or aliases.

In Markdown tables, additionally escape any literal `|` inside a cell as `\|` so the cell does not split when rendered, and pad every cell so the pipes form straight vertical lines in the source.

### Module headers

- Shared `funcs/*.sh` files should start with a one-line purpose comment after the shebang.
- If a file is re-source guarded, keep the purpose comment above the guard so the file still reads cleanly at the top.
- Aggregator modules should use a banner comment before sourced submodule blocks.

Example — simple two-column list:

```text
printf '  0) init       — Initialise .lumber-hack/ in current directory\n'
printf '  1) run        — Guided full pipeline through apply\n'
printf '  3) retry      — Create a new run from validated planning lineage\n'
```

Example — aligned `case` block:

```bash
case "$choice" in
  0|init)           CMD="init"       ;;
  1|run)            CMD="run"        ;;
  3|retry)          CMD="retry"      ;;
esac
```

Example — readable flag parser:

```bash
while [[ $# -gt 0 ]]; do
  case "$1" in
    --help|-h) _show_help "${BASH_SOURCE[0]}"; exit 0 ;;
    --run)
      run_selector="$2"
      shift 2 ;;
    --json|-j)
      json=1
      shift ;;
  esac
done
```

### Naming

- Internal helpers use an underscore prefix: `_setup`, `_error`
- Public display helpers use clear names: `print_banner`, `print_section`
- Constants are uppercase
- Regular variables use `snake_case`
- Function-scoped variables should be `local` whenever possible
- Runtime control flags parsed from CLI options should stay in local `snake_case` variables where possible.
- If script-level plumbing must be exported between modules, set it explicitly from parsed CLI state in the same command path, and name it so it cannot be mistaken for a supported config key or ambient global knob.
- Do not let pre-existing environment variables change command behavior unless they are documented public config or standard OS runtime inputs.

### Error handling

- Prefer `_error "message"` for fatal script errors.
- Print a short hint before `_error` when the fix is actionable.
- Do not add `exit 1` after `_error`; it already exits.
- Exit from main scripts on failure; do not rely on fallthrough after a fatal error.

### Quoting and spacing

- Quote variable expansions.
- Use `name=value`, never `name = value`.
- Keep conditional spacing consistent: `[[ "$value" == "x" ]]`
- Keep file operations scoped to `.lumber-hack/` unless a script is explicitly a machine-level installer/updater.
- When `jq -r` output flows back into shell variables, loops, prompts, or comparisons, use shared normalization helpers instead of assuming LF-only text.

### Output and JSON

- Prefer `_outf` for non-error human output so quiet mode works everywhere.
- Keep machine-readable output behind command-local `--json|-j`.
- Keep normal output concise: guided prompts, stage changes, warnings, errors, and summaries. Put attempt chatter and other developer diagnostics behind `VERBOSE_OUTPUT=true`.
- Spinners and colors must be TTY-only, quiet-aware, and never written to machine-readable JSON stdout.
- When a command supports `--json|-j`, keep the human output path and JSON output path both tested.
- Do not read hidden lumber-hack behavior from ambient env. CLI behavior comes from explicit args, `.lumber-hack/config.env`, or standard OS runtime environment.

## Isolation Rules

- Core lumber-hack code must not hardcode sibling tool runtime files or product-specific state directories.
- Ticket-manager integrations live under `adapters/ticket_managers/<adapter>/adapter.sh` plus `AGENTS.md` and optional adapter config.
- Coding-agent integrations live under `adapters/coding_agents/<adapter>/adapter.sh`; core must treat `CODING_AGENT` as an opaque adapter selector.
- lumber-hack emits the canonical ticket schema, but core must not hardcode ticket-manager adapter behavior.

## Shared Runtime Rules

- Mutable runtime defaults live in `funcs/config_vars.sh`.
- Project `config.env` files are inert key/value input. Do not source project-owned config files; parse them through `funcs/config.sh`.
- `funcs/helpers.sh` should stay a thin bootstrap that discovers the repo root, provides interactive shell primitives, and sources shared modules.
- Core lumber-hack shell code must stay portable across Bash environments. Do not introduce `flock`, `timeout`, `gtimeout`, `sort -V`, or Python fallbacks when a Bash-native implementation will do.
- Do not hardcode absolute machine paths, usernames, WSL bridges, or repo-external temp locations into runtime code or permanent tests.
- `curl` is acceptable for explicit bootstrap commands. Do not execute remote installers from update or normal run/pipeline commands.
- Coding-agent task stages use the `PIPELINE_TIMEOUT_*` budgets and `PIPELINE_WRAPUP_TIMEOUT_SECONDS`.
- Keep project resolution behavior consistent:
  - `update --walk` enables parent-directory walking
- Repo-local `bin/` wrappers are not part of the tracked public contract. Tests must create their own wrappers or use install-generated ones.
- Internal stage selectors exist only for orchestration and tests. Public lifecycle commands use a positional `latest` or run id selector.

## Pipeline Expectations

- `scan` creates a new run for plain repository scans, invokes the configured coding agent, and refreshes the generated `## Scan Findings` section inside `project_context.md`.
- `scan --from PATH` accepts files or folders as current-state source material, repeats for multiple explicit sources, copies preserved references under `project-context/references/`, and updates the latest run by default so repeated source ingestion merges into the current project context.
- `scan` does not accept the future-state concept; `assess [concept]` owns it.
- `assess --from PATH` accepts files or folders as future-state source material, repeats for multiple explicit sources, and has the configured coding agent summarize the sources into `spec/source_context.md` before the assessment coding-agent task runs.
- `assess` refreshes `spec/research_context.md` with the configured coding agent before each assessment generation or validation round so named-reference research can shape the same-round question set.
- `assess` writes `delivery-target.json` only for validated assessments and mirrors it under `spec/delivery-target.json`.
- `run` must operate on one run directory for the whole invocation.
- `run` always starts a fresh run; `run latest` or `run RUN_ID` must be rejected with `resume` guidance.
- A fresh `run` executes the full pipeline. Stage skipping is not a public workflow contract.
- `resume` resumes an existing run through the normal pipeline after bounded metadata preflight; do not duplicate pipeline scheduling there.
- `retry` allocates a new run from a strictly validated contiguous planning prefix and never mutates its source run.
- `run` may stop after assessment with a partial status when answers are still needed, and `resume` must resume that interview from the next unanswered question.
- `development_plan.md` is the canonical planning artifact for assessment findings, questions, answers, and iteration history.
- `answers.json` is only transient input for non-interactive answering. Partial files must never trigger validation while unanswered questions remain.
- `spec/spec.md` mirrors the current development plan for downstream tools that ingest future-state/spec bundles. Do not make downstream lumber-hack stages depend on it while `development_plan.md` remains canonical.
- `ticket` writes the provisional queue to `unapproved_tickets.json`.
- Per-discipline slice calls atomically publish one `slice-candidate-state.json` bundle before projecting `slice-candidates.json` and candidate flags. The explicit internal finalize pass assigns stable slice IDs, binds every semantic linker input, links the complete cross-discipline graph in an isolated task directory, and atomically publishes the versioned `slice-graph.json` before projecting canonical `slices.json` and flags.
- Slice graph edges are direct artifact prerequisites. Keep only the dependency frontier; never encode queue order as dependencies. Acceptance slices must name their integrated implementation scope and depend on its maximal frontier under full implementation-DAG reachability.
- Ticket converts linked slice IDs to numeric ticket dependencies deterministically. It preserves valid completion gates for those exact prerequisites while removing stale, duplicate, malformed, or non-graph gates.
- `realign` is the single semantic approval gate before apply and writes the final `tickets.json`.
- Realign owns final semantic amendments, records stable-title dependency and proof-ownership diffs in `realign-dependency-amendments.json`, and binds substantive trimmed text from `realign-report.md` into every amendment; it must reject blank justification and ambiguous duplicate identities rather than silently approving unsupported or incorrectly paired changes.
- `apply` imports tickets through the selected adapter and records structured history in `meta.json`; all active request, output, attempt, receipt, and reconciliation evidence must match one identity, and consumed no-side-effects attempts move under `apply-history/` before replacement.
- Adapter names are lowercase simple slugs and adapter discovery must remain inside one canonical link-free immediate child of the correct adapter root. Successful apply evidence must record `status: imported` and an integer imported count exactly equal to the validated ticket count.
- `cancel` must validate contained link-free runtime and lock records, stable process identity, and record generation before signaling or removing state. Internal lock reentry requires both verified ancestry and the unexported handoff token issued by the owning lifecycle command; process-group membership is never authorization.
- Sanitize untrusted artifact text only at the human terminal boundary; preserve exact JSON and local evidence for diagnosis.
- `check --fix` is deterministic and metadata-only. Compare stable recorded status with the validated contiguous artifact prefix, preserve completed artifacts, and keep every non-mutating result at `method: null` with `changed_paths: []`. Semantic stage failures resume through `run.sh`; never hand an execute-capable coding agent the project root for generic repair.
- Optional check narration must receive only a strict untrusted projection with run-relative artifact paths and no process IDs, command text, host paths, or raw artifact content. A blank documented `CODING_AGENT` value is deterministic no-agent mode.
- Lifecycle mutation and report publication must reject symlinked state, run, artifact, and report paths, revalidate destinations inside the selected run, use exclusive numeric allocation, publish files atomically, and expose only reports carrying a final completion marker.
- `clean` archives only inactive run directories, validates all selectors and interactive decisions before mutation, and must not invoke adapters, stop processes, clear locks, or mutate tickets.
- Core lumber-hack must not know about sibling tool internals.
- Only `validated` is an acceptable delegation state. Budget-reached or undecided assessments must stop before downstream planning.
- Downstream planning also requires a valid `delivery-target.json`; skip/resume paths must validate or regenerate it from a validated `development_plan.md` before proceeding.
- The delivery-target artifact is a portable LumberHack planning contract, not a sibling-tool dependency. Keep it generic and do not hardcode AttoShell, Goldfish, or other consumer internals.

## Testing

Use explicit suites:

```bash
bats tests/unit
bats tests/unit/package.bats
bats tests/unit/adapters
```

Do not rely on `bats tests/` as the primary contributor workflow unless discovery is fixed.

### Test conventions

- Keep tests isolated with `tests/helpers/setup.bash`
- Tests should assert both exit status and user-visible behavior
- Stub the test coding-agent adapter for agent-backed stages (`assess`, `delegate`, `slice`, `ticket`, and `run` when those stages execute)
- Use a test coding-agent adapter for `scan`, optional read-only check narration, and `run` tests that cover agent-backed stages. Use a test ticket-manager adapter for `apply`.
- Source `funcs/json_extract.sh` when a subprocess needs JSON extraction helpers
- Prefer fixtures in `tests/fixtures/ai_responses/`
- Keep prompt and adapter fixtures where their scope lives. Runtime prompt assets used by lumber-hack belong in `prompts/`; prompts created only for tests belong under `tests/`.
- If every coding-agent adapter test uses the same test prompt, keep one shared fixture under `tests/unit/adapters/coding_agents/`. If a prompt is specific to one adapter, keep it in that adapter's own test folder.
- Adapter-specific executable test doubles belong in the specific adapter test folder they support. Extensionless files are acceptable when the fixture intentionally mimics an installed command name.
- Keep raw coding-agent responses separate from synthesized saved artifacts and document the distinction when fixtures are regenerated.
- Add regression tests for every runtime bug you fix
- Add regression tests for every new public flag, config contract, or run-selection path
- Assert that internal stages and their former aliases are rejected by the public dispatcher.
- Prefer fixtures for stable baseline state, then override inline only for scenario-specific data
- When testing missing-dependency branches, isolate only the tool under test. Do not accidentally remove `bash` or other approved baseline tools while constructing the fixture environment.
- Prefer fixtures and mock commands on `PATH` over hidden production env overrides.

## Documentation

- `README.md` is for end users of the shipped CLI.
- `AGENTS.md` is for agents using the same shipped CLI.
- `docs/operandi/style.md` is for contributors to the repo.
- `tests/README.md` is for contributor test workflow and layout.
- `CHANGELOG.md` records user-visible behavior changes, installer/update expectations, and portability-impacting changes.
- Keep runtime examples visually consistent with the real CLI output.
- Keep help text, ASCII banner output, and section renderings visually consistent with the shipped CLI.
- Keep full command-alias inventories in `README.md`, not `AGENTS.md`. Agent-facing docs should prefer canonical commands unless an alias is directly required for an automation contract.
- Comments should explain intent, invariants, or tricky data flow. Avoid diary-style comments.

If a behavior is removed, rewrite the docs in the same change. If a behavior is added, add a test in the same change.

## Performance

- Optimize for clarity first, then measure.
- When adding jq-heavy logic, prefer a single pass with explicit helpers over repeated shell subprocess chains.
- Keep prompt assembly, assessment mutation, and ticket merging in shared helpers instead of duplicating those flows across commands.

## Current Non-Goals

These are not part of the current contributor contract and should not be documented as real features unless implemented:

- `release.sh`
- `config.toml`
- alternate agent-only command surfaces

