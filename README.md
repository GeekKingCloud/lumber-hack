# lumber-hack

lumber-hack turns a repository and a product concept into a durable plan and an adapter-ready ticket queue.

`run` is the intended path. It guides the project through scan, assessment, planning, ticket generation, review, and adapter import. `retry`/`continue`, `check`, and `cancel` are the normal support commands. The stage commands are advanced entrypoints for debugging, recovery, reruns, or deliberate manual control. They assume earlier artifacts already exist; if those prerequisites are missing, they fail clearly rather than recreating the whole pipeline implicitly.

lumber-hack stores artifacts under `.lumber-hack/runs/<id>/`. Fresh run IDs are monotonic across active runs and `.lumber-hack/aborted-runs/<id>-.../` archives, so archived logs keep their original number and are not overwritten by later runs.

Project-scoped workflow commands are exclusive per project. If another `lumberhack` command is already active for the same `.lumber-hack/`, a new workflow command fails fast instead of racing runtime files.

## Quick Start

```bash
# One-time package install.
bun install -g lumber-hack
# or: npm install -g lumber-hack

cd my-project
lumberhack init
lumberhack run "Build a mobile appointment booking app"
```

After setup, the normal operator loop is `lumberhack run`, `lumberhack retry`
or `lumberhack continue` after a partial/failing run, `lumberhack check`, and
`lumberhack cancel` when live work needs to stop.

## Install

Install through an npm-compatible package manager when you want package-managed updates:

```bash
bun install -g lumber-hack
npm install -g lumber-hack
```

For a git-backed local install on Linux or Git Bash:

```bash
curl -fsSL https://raw.githubusercontent.com/GeekKingCloud/lumber-hack/main/install.sh | bash
```

After either install path, run the CLI directly as `lumberhack`, `lumber`, `lh`, or `lumber-hack`.

For one-off use without a global install:

```bash
bunx lumber-hack version
npx lumber-hack version
bunx -p lumber-hack lumberhack version
npx -p lumber-hack lumberhack version
```

The shell baseline is Bash 4.3 or newer, `git`, and `jq`. On macOS, install modern Bash with Homebrew instead of relying on `/bin/bash`:

```bash
brew install bash jq git
curl -fsSL https://raw.githubusercontent.com/GeekKingCloud/lumber-hack/main/install.sh | "$(brew --prefix)/bin/bash"
```

Project work also requires the coding-agent adapter configured by `CODING_AGENT` in `.lumber-hack/config.env`.
Interactive `lumberhack init` can configure the ticket-manager adapter and coding-agent adapter.
The installed launcher names are `lumberhack`, `lumber`, `lh`, and `lumber-hack`; on Windows, the installer also writes matching `.cmd` wrappers.
Package-manager launchers use `bash` from `PATH`, use Git Bash automatically on Windows when available, and honor `LUMBERHACK_BASH` when a specific Bash executable is needed.

On Windows, run the installer and tests from Git Bash or through `bats.cmd`; do not use WSL for this repo.

## Commands

### Main Commands

| Command | When to use it | Requires | Result |
|---|---|---|---|
| `run` | Start or resume the normal guided workflow | Current project folder and a concept, or interactive answers | Scans, assesses, plans, generates, reviews, and applies tickets |
| `retry` / `continue` | Resume a previous run after a stop or failure | Existing run artifacts | Optionally repairs clear artifact corruption, then resumes the selected run |
| `check` | Inspect the latest/current run or ask for repair guidance | Existing run artifacts | Writes a numbered report and can attempt fixes with `--fix` |
| `cancel` | Stop an active or mistaken run | Active project/run process records | Stops recorded processes and clears stale runtime lock state |

### Advanced Stage Commands

| Command | When to use it | Requires | Result |
|---|---|---|---|
| `scan` | Refresh or inspect current-state context directly | Local project and optional local `--from` sources | `project_context.md`, `scan_metadata.json`, `project-context/` |
| `assess` | Re-run or continue the future-state interview directly | `project_context.md`, concept/answers/sources | `development_plan.md`, `delivery-target.json`, `spec/` |
| `delegate` | Regenerate discipline briefs from settled context | Scan output and validated assessment | `disciplines.json` |
| `slice` | Break discipline briefs into ordered slices | `disciplines.json` | `slices.json`, slice flags |
| `ticket` | Convert slices into provisional tickets | `slices.json` | `unapproved_tickets.json`, ticket flags |
| `realign` | Review and approve the queue before import | Provisional tickets | `tickets.json`, realign flags |
| `apply` | Import approved tickets into the configured adapter | `tickets.json`, adapter config | Adapter-side tickets and apply history |

### Lifecycle Commands

| Command | Purpose |
|---|---|
| `init` | Initialize `.lumber-hack/` in the current project |
| `install` | Install the CLI locally |
| `update` | Update the CLI and sync project files |
| `uninstall` | Remove local CLI launchers |
| `version` | Print the CLI version |

For package-manager installs, update with `npm update -g lumber-hack` or `bun update -g lumber-hack`. `lumberhack update` still syncs project files, but it does not self-update a package-managed CLI.

Normal output stays focused on guided prompts, stage changes, warnings, errors, and final summaries. Set `VERBOSE_OUTPUT=true` in `.lumber-hack/config.env` when debugging detailed pipeline attempts or per-slice/per-ticket loop chatter. Interactive terminals show lightweight wait indicators while coding-agent tasks are thinking; colors are auto-detected and disabled for non-TTY output.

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
| `retry`      | `continue`    |                 |
| `check`      | `inspect`     | `ping`          |
| `cancel`     | `stump`       | `terminate`     |
| `version`    |               |                 |

`ticket` is the canonical ticket-generation command.

## CLI Contract

- `--quiet|-q` is the only global flag.
- `--json` is command-local and only belongs after JSON-capable workflow commands.
- Leading `lumberhack --json scan` is not supported.
- `-j` is not supported anywhere.
- `lumberhack retry [ID|latest] [--fix|--no-fix] [--assume] [--json] [--quiet|-q]` defaults to the latest run, performs a deterministic corruption preflight, auto-runs `check --fix` only for clear invalid metadata/JSON corruption, and then resumes through `run <id>`. `lumberhack continue` is the same command.
- `lumberhack check [ID|latest] [--fix] [--json] [--quiet|-q]` defaults to the latest active run when no selector is provided. Without `--fix`, it only writes a numbered coding-agent report under the selected run. With `--fix`, it may make changes while attempting the report's recommended repair.
- Non-JSON lifecycle commands reject `--json`.
- Hidden lumber-hack env knobs are not supported. Behavior comes from CLI args, `.lumber-hack/config.env`, or standard OS/runtime environment such as `HOME`, `PATH`, and temp directories.
- Config values are loaded from `.lumber-hack/config.env`; ambient `LUMBERHACK_*` or `LH_*` variables do not override production behavior.
- The project command lock at `.lumber-hack/.lock/command/owner` is diagnostic runtime state, not user configuration.
- `cancel` is project-scoped. It stops only registered lumber-hack process trees and lock owners for the current project, removes stale records, and does not scan arbitrary OS processes by name.

## Run

```bash
lumberhack run "Build a Node.js API with a React frontend"
lumberhack run --scan-from docs/current-architecture.md --assess-from designs "Build a Node.js API with a React frontend"
lumberhack run latest --json
lumberhack run latest --skip scan,assess delegate --json
```

Interactive `lumberhack run` starts by asking whether there is an existing project/source path to scan. Enter `.`
to scan the current folder, enter another path to scan source material, describe nearby source material for the
coding agent to resolve, or leave it blank for a greenfield project with no existing codebase. When a scan path is
provided, it offers additional current-state source paths. It then asks for the concept or idea, offers optional
future-state source paths such as design notes or diagrams, and walks assessment questions one at a time. Press
Enter on an assessment question to accept its recommended default, or type `skip` to mark that question explicitly
skipped without inventing an answer.

`run --skip` accepts comma-separated and space-separated stage names after a single `--skip`. Repeated `--skip` is not supported.

Without a run id, `run` creates the next fresh run id after the highest active run or aborted-run archive. Passing `latest` or a numeric run id as the first positional argument resumes an existing run; unknown positionals are treated as the assessment concept.

## Retry / Continue

```bash
lumberhack retry
lumberhack retry latest --json
lumberhack retry 12 --assume
lumberhack retry --fix
lumberhack continue latest
```

`retry` is the recovery-shaped spelling for resuming an existing run. `continue`
is an alias for the same behavior. With no selector, it uses the latest run.
Before handing control to `run`, it runs the same recorded-work cancellation
preflight as `cancel` and saves the summary at `runs/<id>/retry-cancel.json`.
This clears stale locks from interrupted terminal sessions without requiring a
separate manual command. It then checks for clear corruption such as invalid
`meta.json` or invalid JSON artifacts. If that corruption is present, it runs
the existing `check --fix` coding-agent repair path and saves the repair JSON at
`runs/<id>/retry-check-fix.json`; `--fix` forces that repair path and `--no-fix`
skips it.

Use `run latest` when you intentionally want the plain pipeline resume. Use
`retry` or `continue` when you are recovering from an interrupted or failed
operator session and want the preflight repair guard first.
If a run stopped for assessment answers, `continue` resumes the latest run by
default and drops back into the next unanswered question in an interactive
terminal. Use `continue --assume` when you want the configured coding agent to
apply recommended defaults and proceed. Answered and skipped questions are saved
inside `development_plan.md`, so an interrupted terminal interview resumes from
the first unresolved question instead of replaying the whole question round.

## Advanced Stage Usage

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

`assess` writes `development_plan.md`, `delivery-target.json`, and the future-state support bundle under `spec/`. Before each interview generation or validation round, it asks the configured coding-agent adapter to prepare bounded research context for named external references in the concept or current plan, such as specific products, games, apps, events, APIs, libraries, standards, or domain terms. The assessment coding-agent task uses that research during the same round so follow-up questions can depend on what was just learned. It asks all materially useful planning questions for the current iteration, includes a recommended answer for each, allows interactive users to press Enter for that default, and avoids asking questions that can be answered from the repo, supplied sources, named-reference research, or existing artifacts.

`delivery-target.json` is emitted only after the assessment is validated. It is the hard target-boundary artifact for downstream LumberHack planning: product type, target platform(s), target runtime(s), execution model, primary toolchain, required tools, proof environment, first runnable workflow, deployment target, explicit non-goals, assumptions, and open questions. Ambiguous product surfaces such as "make a game" must be resolved before validation, for example browser game versus Godot, Unreal Engine, Unity, or a local Python runtime.

Use repeated `--from PATH` or `--form PATH` flags to add explicit future-state source material such as Figma notes, concept art, whiteboard exports, architecture diagrams, schemas, proof requirements, or product docs. Files and folders are both accepted. `--from A --from B` is supported; `--from A B` is not. During the interactive `run` setup, natural-language source hints are handed to the configured coding agent to resolve against the working tree; unresolved hints warn and continue instead of crashing the run. lumber-hack asks the configured coding agent to summarize accepted sources into `spec/source_context.md` before the assessment coding-agent task runs, then preserves inspectable references under `spec/references/` with `spec/references.json`. The shell validates and copies paths; the agent owns interpretation.

`answers.json` is an optional transient input for non-interactive `assess --answer`; the durable planning state lives in `development_plan.md`. Partial `answers.json` files are applied safely, but validation waits until all current questions are answered or explicitly skipped. Manual answer files should bind each answer to the current question text, for example `{"answers":{"1":{"question":"...","answer":"..."}}}`; ordinal-only answer files are reserved for LumberHack's internal `--assume` path so stale files cannot silently answer a different question set. In an interactive terminal, `assess --answer` and `continue` resume at the next unanswered question and save progress after each answer or skip.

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

Stop live lumber-hack work recorded for the current project and clean stale runtime records. This is mainly for intentionally stopping work before leaving a project or machine; normal recovery should use `retry` or `continue`, which run the recorded-work cancellation preflight automatically before resuming.

```bash
lumberhack cancel
lumberhack cancel --json
```

`cancel` reports registry records, project locks, and run locks with the pid, stage or command, run id when known, action, and log path when available. It sends TERM, waits briefly, then sends KILL to survivors.

Skipped stages must already have valid artifacts:

| Skip stage | Required artifact |
|---|---|
| `scan` | `project_context.md` (`project-context/` is refreshed by `scan`) |
| `assess` | `development_plan.md`, `delivery-target.json` (`spec/` is refreshed by `assess`) |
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
            ├── delivery-target.json
            ├── spec/
            │   ├── spec.md
            │   ├── development_plan.md
            │   ├── delivery-target.json
            │   ├── questions.json
            │   ├── source_context.md
            │   ├── research_context.md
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

`execution_memory.md` is a generated support artifact. lumber-hack refreshes it from the settled run artifacts so later prompts get compact context: decisions, the delivery target, queue rationale, proof obligations, non-goals, timing risks, and verification expectations.

## Config

`.lumber-hack/config.env` is the only lumber-hack-specific configuration source:

```bash
ADAPTER=
CODING_AGENT=
LUMBERHACK_ASSESS_MAX_ROUNDS=8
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

`LUMBERHACK_ASSESS_MAX_ROUNDS` is the assessment interview budget. If that budget is reached before validation, the run stops before delegation so the user can answer the saved questions or raise the budget. `TIMEOUT_*` is ticket-sizing guidance. `PIPELINE_TIMEOUT_*` and `PIPELINE_WRAPUP_TIMEOUT_SECONDS` control lumber-hack command runtimes.

## License

lumber-hack is licensed under the GNU General Public License, version 3. See [LICENSE](LICENSE).
