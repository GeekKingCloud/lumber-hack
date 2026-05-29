# lumber-hack

lumber-hack turns a repository and a product concept into a durable plan and an adapter-ready ticket queue.

Pipeline:

1. `scan` inspects the current repository and writes `project_context.md`.
2. `assess [concept]` interviews the user and writes `development_plan.md` plus the `spec/` support bundle.
3. `delegate` creates discipline briefs.
4. `slice` breaks discipline briefs into ticket-sized slices.
5. `ticket` writes draft tickets plus review flags.
6. `realign` minimally repairs the draft queue into `tickets.json`.
7. `apply` imports tickets through the configured adapter.
8. `check` reports run status, issues, and recommended next steps.

lumber-hack stores artifacts under `.lumber-hack/runs/<id>/`. Fresh run IDs are monotonic across active runs and `.lumber-hack/aborted-runs/<id>-.../` archives, so archived logs keep their original number and are not overwritten by later runs.

Project-scoped workflow commands are exclusive per project. If another `lumberhack` command is already active for the same `.lumber-hack/`, a new workflow command fails fast instead of racing runtime files.

## Quick Start

```bash
curl -fsSL https://raw.githubusercontent.com/GeekKingCloud/lumber-hack/main/install.sh | bash
cd my-project
lumberhack init
lumberhack run "Build a mobile appointment booking app"
```

The shell baseline is `bash`, `git`, and `jq`. Project work also requires the coding-agent adapter configured by `CODING_AGENT` in `.lumber-hack/config.env`.
Interactive `lumberhack init` can configure the LLM endpoint, ticket-manager adapter, and coding-agent adapter.
The installed launcher names are `lumberhack`, `lumber`, `lh`, and `lumber-hack`; on Windows, the installer also writes matching `.cmd` wrappers.

On Windows, run the installer and tests from Git Bash or through `bats.cmd`; do not use WSL for this repo.

## Commands

| Command | Purpose |
|---|---|
| `init` | Initialize `.lumber-hack/` in the current project |
| `scan` | Create a run and inspect current repo state with the coding agent |
| `assess` | Build the future-state plan through a moderated planning interview |
| `delegate` | Produce discipline briefs from the validated plan |
| `slice` | Create dependency-ordered implementation slices |
| `ticket` | Generate draft tickets and ticket flags |
| `realign` | Minimally repair and approve the draft queue |
| `apply` | Import approved tickets through configured adapter |
| `run` | Orchestrate `scan -> assess -> delegate -> slice -> ticket -> realign -> apply` |
| `check` | Report run status, artifact issues, ticket issues, and next steps |
| `cancel` | Stop live lumber-hack work recorded for the current project |
| `install` | Install the CLI locally |
| `update` | Update the CLI and sync project files |
| `uninstall` | Remove local CLI launchers |
| `version` | Print the CLI version |

## Command Aliases

| Simple       | Lumber alias  | Cyberpunk alias |
|--------------|---------------|-----------------|
| `install`    |               |                 |
| `init`       | `plant`       | `boot`          |
| `update`     | `whet`        | `patch`         |
| `uninstall`  | `leave`       | `purge`         |
| `scan`       | `survey`      | `probe`         |
| `assess`     | `size`        | `eval`          |
| `delegate`   | `man`         | `bounce`        |
| `slice`      | `chop`        | `seg`           |
| `ticket`     | `tag`         | `map`           |
| `realign`    | `stack`       | `sync`          |
| `apply`      | `haul`        | `load`          |
| `run`        | `hew`         | `execute`       |
| `check`      | `inspect`     | `ping`          |
| `cancel`     | `stump`       | `terminate`     |

`ticket` is the canonical ticket-generation command.

## CLI Contract

- `--quiet|-q` is the only global flag.
- `--json` is command-local and only belongs after JSON-capable workflow commands.
- Leading `lumberhack --json scan` is not supported.
- `-j` is not supported anywhere.
- `lumberhack check [ID|latest] [--fix] [--json] [--quiet|-q]` defaults to the latest active run when no selector is provided. Without `--fix`, it only writes a numbered coding-agent report under the selected run. With `--fix`, it may make changes while attempting the report's recommended repair.
- Non-JSON lifecycle commands reject `--json`.
- Hidden lumber-hack env knobs are not supported. Behavior comes from CLI args, `.lumber-hack/config.env`, or standard OS/runtime environment such as `HOME`, `PATH`, and temp directories.
- Config values are loaded from `.lumber-hack/config.env`; ambient `LUMBERHACK_*` or `LH_*` variables do not override production behavior.
- The project command lock at `.lumber-hack/.lock/command/owner` is diagnostic runtime state, not user configuration.
- `cancel` is project-scoped. It stops only registered lumber-hack process trees and lock owners for the current project, removes stale records, and does not scan arbitrary OS processes by name.

## Common Usage

### Scan

```bash
lumberhack scan
lumberhack scan --from docs/current-architecture.md --from schemas
lumberhack scan --json
```

`scan` writes `project_context.md`, `scan_metadata.json`, `execution_memory.md`, `project-context/analysis.md`, `project-context/metadata.json`, `project-context/references.json`, and `meta.json`. It uses the selected `CODING_AGENT` adapter to inspect the repository. If the coding-agent adapter is missing, fails, times out, or returns empty findings, `scan` fails loudly.

Use repeated `--from PATH` or `--form PATH` flags to add explicit current-state source material such as existing docs, architecture diagrams, screenshots, schemas, or research notes. Files and folders are both accepted. `--from A --from B` is supported; `--from A B` is not. Source material is summarized into the current project context and copied under `project-context/references/` with a JSON index for later stages. Re-running `scan --from PATH` updates the latest run by default so newly supplied current-state material merges with the existing context instead of creating an unrelated fresh run.

`scan` does not accept the build concept. The concept belongs to `assess`.

### Assess

```bash
lumberhack assess "Build a mobile appointment app"
lumberhack assess --from figma-notes.md --from architecture-diagrams "Build a mobile appointment app"
lumberhack assess --answer
lumberhack assess --assume
lumberhack assess --run latest --json "Build a mobile appointment app"
```

`assess` writes `development_plan.md` and the future-state support bundle under `spec/`. It asks all materially useful planning questions for the current iteration, includes a recommended answer for each, and avoids asking questions that can be answered from the repo or existing artifacts.

Use repeated `--from PATH` or `--form PATH` flags to add explicit future-state source material such as Figma notes, concept art, whiteboard exports, architecture diagrams, schemas, proof requirements, or product docs. Files and folders are both accepted. `--from A --from B` is supported; `--from A B` is not. lumber-hack asks the configured coding agent to summarize these sources into `spec/source_context.md` before the assessment LLM runs, then preserves inspectable references under `spec/references/` with `spec/references.json`. The shell validates and copies paths; the agent owns interpretation.

`answers.json` is the transient input for `assess --answer`; the durable planning state lives in `development_plan.md`.

### Delegate, Slice, Ticket

```bash
lumberhack delegate --json
lumberhack slice --json
lumberhack ticket --json
```

`delegate` writes `disciplines.json`.

`slice` writes:

- `slices.json`
- `slice-flags.json`
- `slice-flags.md`

`ticket` writes:

- `unapproved_tickets.json`
- `ticket-flags.json`
- `ticket-flags.md`
- `ticket-contract-failures.json` when draft tickets need repair guidance

### Realign

```bash
lumberhack realign --json
```

`realign` reads the draft queue and ticket flags, makes only minimal repairs, and writes `tickets.json`. Serious unresolved concerns are written to `realign-flags.json` and `realign-flags.md` and printed as warnings.

### Apply

```bash
lumberhack apply --json
```

`apply` uses only `ADAPTER` from `.lumber-hack/config.env`; there is no adapter override flag.

## Run

```bash
lumberhack run "Build a Node.js API with a React frontend"
lumberhack run --run latest --json
lumberhack run --skip scan,assess delegate --run latest --json
```

`run --skip` accepts comma-separated and space-separated stage names after a single `--skip`. Repeated `--skip` is not supported.

Without `--run`, `run` creates the next fresh run id after the highest active run or aborted-run archive. `--run latest` selects only active runs under `.lumber-hack/runs/`.

### `lumberhack check`

`check` is read-only. It defaults to the latest active run and can also inspect an explicit run id:

```bash
lumberhack check
lumberhack check latest
lumberhack check 12
lumberhack check 12 --fix
lumberhack check --json
```

The command asks the selected coding agent to turn the run artifacts into a human-readable report under `.lumber-hack/runs/<id>/check_reports/<report-number>/report.md`. It also includes run status, completed pipeline steps, artifact errors, ticket-level contract issues, planning warnings from slice/ticket/realign flag files, and recommended next commands.

`--fix` reuses the latest existing check report for that run when one exists, then asks the coding agent to attempt the safest concrete repair and write its fix summary to the same report folder as `fix.md`.

### `lumberhack cancel`

Stop live lumber-hack work recorded for the current project and clean stale runtime records.

```bash
lumberhack cancel
lumberhack cancel --json
```

`cancel` reports registry records, project locks, and run locks with the pid, stage or command, run id when known, action, and log path when available. It sends TERM, waits briefly, then sends KILL to survivors.

Skipped stages must already have valid artifacts:

| Skip stage | Required artifact |
|---|---|
| `scan` | `project_context.md` (`project-context/` is refreshed by `scan`) |
| `assess` | `development_plan.md` (`spec/` is refreshed by `assess`) |
| `delegate` | `disciplines.json` |
| `slice` | `slices.json`, `slice-flags.json` |
| `ticket` | `unapproved_tickets.json`, ticket flags |
| `realign` | `tickets.json` |
| `apply` | none |

## Output Layout

```text
project/
└── .lumber-hack/
    ├── config.env
    ├── runtime/
    │   └── processes/
    └── runs/
        └── 001/
            ├── meta.json
            ├── project_context.md
            ├── scan_metadata.json
            ├── project-context/
            │   ├── analysis.md
            │   ├── metadata.json
            │   ├── references.json
            │   └── references/
            ├── development_plan.md
            ├── spec/
            │   ├── spec.md
            │   ├── development_plan.md
            │   ├── questions.json
            │   ├── source_context.md
            │   ├── references.json
            │   └── references/
            ├── execution_memory.md
            ├── disciplines.json
            ├── slices.json
            ├── slice-flags.json
            ├── slice-flags.md
            ├── unapproved_tickets.json
            ├── ticket-flags.json
            ├── ticket-flags.md
            ├── ticket-contract-failures.json
            ├── realign-flags.json
            ├── realign-flags.md
            └── tickets.json
```

`execution_memory.md` is a generated support artifact. lumber-hack refreshes it from the settled run artifacts so later prompts get compact context: decisions, queue rationale, proof obligations, non-goals, timing risks, and verification expectations.

## Config

`.lumber-hack/config.env` is the only lumber-hack-specific configuration source:

```bash
ADAPTER=
CODING_AGENT=
LLM_URL="https://api.moonshot.ai/v1"
LLM_MODEL="moonshot-v1-32k"
LLM_API_KEY=""
LUMBERHACK_LLM_TIMEOUT=180
LUMBERHACK_LLM_DELAY=0
TIMEOUT_XS=300
TIMEOUT_S=600
TIMEOUT_M=1200
TIMEOUT_L=1800
TIMEOUT_XL=2700
PIPELINE_TIMEOUT_SCAN=1800
PIPELINE_TIMEOUT_ASSESS=900
PIPELINE_TIMEOUT_DELEGATE=1200
PIPELINE_TIMEOUT_SLICE=900
PIPELINE_TIMEOUT_TICKET=900
PIPELINE_TIMEOUT_REALIGN=900
PIPELINE_TIMEOUT_APPLY=1200
PIPELINE_TIMEOUT_GENERAL=900
PIPELINE_WRAPUP_TIMEOUT_SECONDS=120
```

`TIMEOUT_*` is ticket-sizing guidance. `PIPELINE_TIMEOUT_*` and `PIPELINE_WRAPUP_TIMEOUT_SECONDS` control lumber-hack command runtimes.
