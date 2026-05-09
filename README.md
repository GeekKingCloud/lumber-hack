# Lumberhack

Lumberhack turns a repository and a product concept into a durable plan and an adapter-ready ticket queue.

Pipeline:

1. `scan` inspects the current repository or distills source material and writes `project-context/analysis.md`.
2. `assess [concept]` interviews the user and writes `development_plan.md`.
3. `delegate` creates discipline briefs.
4. `slice` breaks discipline briefs into ticket-sized slices.
5. `ticketer` writes draft tickets plus review flags.
6. `realign` minimally repairs the draft queue into `tickets.json`.
7. `apply` imports tickets through the configured adapter.
8. `check` reports run status, issues, and recommended next steps.

Lumberhack stores artifacts under `.lumberhack/runs/<id>/`. Fresh run IDs are monotonic across active runs and `.lumberhack/aborted-runs/<id>-.../` archives, so archived logs keep their original number and are not overwritten by later runs.

Project-scoped workflow commands are exclusive per project. If another `lumberhack` command is already active for the same `.lumberhack/`, a new workflow command fails fast instead of racing runtime files.

## Quick Start

```bash
curl -fsSL https://raw.githubusercontent.com/GeekKingCloud/lumberhack/main/install.sh | bash
cd my-project
lumberhack init
lumberhack run "Build a mobile appointment booking app"
```

The shell baseline is `bash` 4.3 or newer, `git`, and `jq`. Project work also requires the coding-agent adapter configured by `CODING_AGENT` in `.lumberhack/config.env`.
Interactive `lumberhack init` can configure the ticket-manager adapter and coding-agent adapter.

On macOS, the system `/bin/bash` is usually too old. Install modern Bash first:

```bash
brew install bash jq git
curl -fsSL https://raw.githubusercontent.com/GeekKingCloud/lumberhack/main/install.sh | "$(brew --prefix)/bin/bash"
```

On Windows, run the installer and tests from Git Bash or through `bats.cmd`; do not use WSL for this repo.

## Commands

| Command | Purpose |
|---|---|
| `init` | Initialize `.lumberhack/` in the current project |
| `scan` | Create a run and inspect or distill current project context |
| `assess` | Build the future-state plan through a moderated planning interview |
| `delegate` | Produce discipline briefs from the validated plan |
| `slice` | Create dependency-ordered implementation slices |
| `ticketer` | Generate draft tickets and ticketer flags |
| `realign` | Minimally repair and approve the draft queue |
| `apply` | Import approved tickets through configured adapter |
| `run` | Orchestrate `scan -> assess -> delegate -> slice -> ticketer -> realign -> apply` |
| `check` | Report run status, artifact issues, ticket issues, and next steps |
| `cancel` | Stop live Lumberhack work recorded for the current project |
| `install` | Install the CLI locally |
| `update` | Update the CLI and sync project files |
| `uninstall` | Remove local CLI launchers |
| `version` | Print the CLI version |

## CLI Contract

- `--quiet|-q` is the only global flag.
- `--json` is command-local and only belongs after JSON-capable workflow commands.
- Leading `lumberhack --json scan` is not supported.
- `-j` is not supported anywhere.
- `lumberhack check [ID|latest] [--fix] [--json] [--quiet|-q]` defaults to the latest active run when no selector is provided. Without `--fix`, it only writes a numbered coding-agent report under the selected run. With `--fix`, it may make changes while attempting the report's recommended repair.
- Non-JSON lifecycle commands reject `--json`.
- Hidden Lumberhack env knobs are not supported. Behavior comes from CLI args, `.lumberhack/config.env`, or standard OS/runtime environment such as `HOME`, `PATH`, and temp directories.
- Config values are loaded from `.lumberhack/config.env`; ambient `LUMBERHACK_*` or `LH_*` variables do not override production behavior.
- The project command lock at `.lumberhack/.lock/command/owner` is diagnostic runtime state, not user configuration.
- `cancel` is project-scoped. It stops only registered Lumberhack process trees and lock owners for the current project, removes stale records, and does not scan arbitrary OS processes by name.

## Common Usage

### Scan

```bash
lumberhack scan
lumberhack scan --from ./project_context.md
lumberhack scan --form ./project_context.md
lumberhack scan --json
```

`scan` writes the portable `project-context/` bundle, compatibility copies, `execution_memory.md`, and `meta.json`. The portable bundle contains `project-context/analysis.md` as canonical project context and `project-context/metadata.json` as derived structured scan metadata. For compatibility, scan also mirrors those files to `project_context.md` and `scan_metadata.json`. Without `--from`, it uses the selected `CODING_AGENT` adapter to inspect the repository. If the coding-agent adapter is missing, fails, times out, or returns empty findings, `scan` fails loudly.

`scan --from PATH` gives the selected coding agent a current-state context file or folder to read and distill into the same canonical `project-context/analysis.md` shape. If `PATH` is a `project-context/` folder, `analysis.md` is treated as canonical source material and `metadata.json` as supporting derived context. `--form` is accepted as a typo alias for `--from`.

`scan` does not accept the build concept. The concept belongs to `assess`.

### Assess

```bash
lumberhack assess "Build a mobile appointment app"
lumberhack assess --answer
lumberhack assess --assume
lumberhack assess --run latest --json "Build a mobile appointment app"
```

`assess` writes `development_plan.md`. It asks all materially useful planning questions for the current iteration, includes a recommended answer for each, and avoids asking questions that can be answered from the repo or existing artifacts.

`answers.json` is the transient input for `assess --answer`; the durable planning state lives in `development_plan.md`.

### Delegate, Slice, Ticketer

```bash
lumberhack delegate --json
lumberhack slice --json
lumberhack ticketer --json
```

`delegate` writes `disciplines.json`.

`slice` writes:

- `slices.json`
- `slice-flags.json`
- `slice-flags.md`

`ticketer` writes:

- `unapproved_tickets.json`
- `ticketer-flags.json`
- `ticketer-flags.md`
- `ticketer-contract-failures.json` when draft tickets need repair guidance

### Realign

```bash
lumberhack realign --json
```

`realign` reads the draft queue and ticketer flags, makes only minimal repairs, and writes `tickets.json`. Serious unresolved concerns are written to `realign-flags.json` and `realign-flags.md` and printed as warnings.

### Apply

```bash
lumberhack apply --json
```

`apply` uses only `ADAPTER` from `.lumberhack/config.env`; there is no adapter override flag.

## Run

```bash
lumberhack run "Build a Node.js API with a React frontend"
lumberhack run --run latest --json
lumberhack run --skip scan,assess delegate --run latest --json
```

`run --skip` accepts comma-separated and space-separated stage names after a single `--skip`. Repeated `--skip` is not supported.

Without `--run`, `run` creates the next fresh run id after the highest active run or aborted-run archive. `--run latest` selects only active runs under `.lumberhack/runs/`.

### `lumberhack check`

`check` is read-only. It defaults to the latest active run and can also inspect an explicit run id:

```bash
lumberhack check
lumberhack check latest
lumberhack check 12
lumberhack check 12 --fix
lumberhack check --json
```

The command asks the selected coding agent to turn the run artifacts into a human-readable report under `.lumberhack/runs/<id>/check_reports/<report-number>/report.md`. It also includes run status, completed pipeline steps, artifact errors, ticket-level contract issues, planning warnings from slice/ticketer/realign flag files, and recommended next commands.

`--fix` reuses the latest existing check report for that run when one exists, then asks the coding agent to attempt the safest concrete repair and write its fix summary to the same report folder as `fix.md`.

### `lumberhack cancel`

Stop live Lumberhack work recorded for the current project and clean stale runtime records.

```bash
lumberhack cancel
lumberhack cancel --json
```

`cancel` reports registry records, project locks, and run locks with the pid, stage or command, run id when known, action, and log path when available. It sends TERM, waits briefly, then sends KILL to survivors.

Skipped stages must already have valid artifacts:

| Skip stage | Required artifact |
|---|---|
| `scan` | `project-context/analysis.md`, `project-context/metadata.json`, compatibility `project_context.md`, `scan_metadata.json` |
| `assess` | `development_plan.md` |
| `delegate` | `disciplines.json` |
| `slice` | `slices.json`, `slice-flags.json` |
| `ticketer` | `unapproved_tickets.json`, ticketer flags |
| `realign` | `tickets.json` |
| `apply` | none |

## Output Layout

```text
project/
└── .lumberhack/
    ├── config.env
    ├── runtime/
    │   └── processes/
    └── runs/
        └── 001/
            ├── meta.json
            ├── project-context/
            │   ├── analysis.md
            │   └── metadata.json
            ├── project_context.md
            ├── scan_metadata.json
            ├── development_plan.md
            ├── execution_memory.md
            ├── disciplines.json
            ├── slices.json
            ├── slice-flags.json
            ├── slice-flags.md
            ├── unapproved_tickets.json
            ├── ticketer-flags.json
            ├── ticketer-flags.md
            ├── realign-flags.json
            ├── realign-flags.md
            └── tickets.json
```

`execution_memory.md` is a generated support artifact. Lumberhack refreshes it from the settled run artifacts so later prompts get compact context: decisions, queue rationale, proof obligations, non-goals, timing risks, and verification expectations.

## Config

`.lumberhack/config.env` is the only Lumberhack-specific configuration source:

```bash
ADAPTER=
CODING_AGENT=
TIMEOUT_XS=300
TIMEOUT_S=600
TIMEOUT_M=1200
TIMEOUT_L=1800
TIMEOUT_XL=2700
PIPELINE_TIMEOUT_SCAN=1800
PIPELINE_TIMEOUT_ASSESS=900
PIPELINE_TIMEOUT_DELEGATE=1200
PIPELINE_TIMEOUT_SLICE=900
PIPELINE_TIMEOUT_TICKETER=900
PIPELINE_TIMEOUT_REALIGN=900
PIPELINE_TIMEOUT_APPLY=1200
PIPELINE_TIMEOUT_GENERAL=900
PIPELINE_WRAPUP_TIMEOUT_SECONDS=120
```

`TIMEOUT_*` is ticket-sizing guidance. `PIPELINE_TIMEOUT_*` and `PIPELINE_WRAPUP_TIMEOUT_SECONDS` control Lumberhack command runtimes.
