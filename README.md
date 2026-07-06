# lumber-hack

lumber-hack turns a repository and a product concept into a durable plan and an adapter-ready ticket queue.

`run` is the intended fresh-start path. It guides the project through scan, assessment, planning, ticket generation, review, and adapter import. `resume`, `check`, and `cancel` are the normal support commands. The stage commands are advanced entrypoints for debugging, recovery, reruns, or deliberate manual control. They assume earlier artifacts already exist; if those prerequisites are missing, they fail clearly rather than recreating the whole pipeline implicitly.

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

After setup, the normal operator loop is `lumberhack run`, `lumberhack resume`
after a partial/failing run, `lumberhack check`, and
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

Normal output stays focused on guided prompts, stage changes, warnings, errors, and final summaries. Set `VERBOSE_OUTPUT=true` in `.lumber-hack/config.env` when debugging detailed pipeline attempts or per-slice/per-ticket loop chatter. Interactive terminals show lightweight wait indicators while coding-agent tasks are thinking; colors are auto-detected and disabled for non-TTY output.

### Command Aliases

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
| `resume`     | `redouble`     | `unpause`       |
| `check`      | `inspect`     | `ping`          |
| `cancel`     | `stump`       | `terminate`     |
| `version`    |               |                 |

`ticket` is the canonical ticket-generation command.

### CLI Contract

- `--quiet|-q` is the only global flag.
- `--json` is command-local and only belongs after JSON-capable workflow commands.
- Leading `lumberhack --json scan` is not supported.
- `-j` is not supported anywhere.
- `lumberhack resume [ID|latest] [--fix|--no-fix] [--skip stages] [--scan-from PATH] [--assess-from PATH] [--assume] [--json] [--quiet|-q]` defaults to the latest run, performs a deterministic corruption preflight, auto-runs `check --fix` only for clear invalid metadata/JSON corruption, and then resumes the selected run. `lumberhack redouble` and `lumberhack unpause` are aliases for the same command.
- `lumberhack check [ID|latest] [--fix] [--json] [--quiet|-q]` defaults to the latest active run when no selector is provided. Without `--fix`, it only writes a numbered coding-agent report under the selected run. With `--fix`, it may make changes while attempting the report's recommended repair.
- Non-JSON lifecycle commands reject `--json`.
- Hidden lumber-hack env knobs are not supported. Behavior comes from CLI args, `.lumber-hack/config.env`, or standard OS/runtime environment such as `HOME`, `PATH`, and temp directories.
- Config values are loaded from `.lumber-hack/config.env`; ambient `LUMBERHACK_*` or `LH_*` variables do not override production behavior.
- The project command lock at `.lumber-hack/.lock/command/owner` is diagnostic runtime state, not user configuration.
- `cancel` is project-scoped. It stops only registered lumber-hack process trees and lock owners for the current project, removes stale records, and does not scan arbitrary OS processes by name.

### `lumberhack run [options] [concept]`
Aliases: `hew`, `execute`

Start a fresh guided planning pipeline. `run` creates the next run id and moves through scan, assess, delegate, slice, ticket, realign, and apply unless stages are skipped.

```bash
lumberhack run "Build a Node.js API with a React frontend"
lumberhack run --scan-from docs/current-architecture.md --assess-from designs "Build a Node.js API with a React frontend"
lumberhack run --skip scan assess --json "Use existing scan and assessment artifacts"
```

| Flag | Description |
|---|---|
| `--skip <stages>` | Skip one or more stages. Accepts comma-separated and space-separated stage names after one flag. |
| `--scan-from <path>` | Add current-state source material for the scan stage. Repeat for multiple sources. |
| `--assess-from <path>` | Add future-state or design source material for the assess stage. Repeat for multiple sources. |
| `--assume` | Let the configured coding agent answer unresolved assessment questions with recommended defaults. |
| `--json` | Emit the final run summary as JSON. |
| `--quiet`, `-q` | Suppress human-readable output. |
| `--help`, `-h` | Show command help. |

Interactive `lumberhack run` starts by asking whether there is an existing project/source path to scan. Enter `.`
to scan the current folder, enter another path to scan source material, describe nearby source material for the
coding agent to resolve, or leave it blank for a greenfield project with no existing codebase. When a scan path is
provided, it offers additional current-state source paths. It then asks for the concept or idea, offers optional
future-state source paths such as design notes or diagrams, and walks assessment questions one at a time. Press
Enter on an assessment question to accept its recommended default, or type `skip` to mark that question explicitly
skipped without inventing an answer.

`run --skip` accepts comma-separated and space-separated stage names after a single `--skip`. Repeated `--skip` is not supported.

`run` creates the next fresh run id after the highest active run or aborted-run archive. Passing `latest` or a numeric run id to `run` is rejected with `resume` guidance; use `lumberhack resume [latest|RUN_ID]` for existing runs. Other positionals are treated as the assessment concept.

Skipped stages must already have valid artifacts:

| Skip stage | Required artifact |
|---|---|
| `scan` | `project_context.md` and scan metadata |
| `assess` | `development_plan.md` and `delivery-target.json` |
| `delegate` | `disciplines.json` plus delegation completion metadata |
| `slice` | `slices.json` and `slice-flags.json` plus slice completion metadata |
| `ticket` | `unapproved_tickets.json` and ticket flags plus ticket completion metadata |
| `realign` | `tickets.json` plus realign completion metadata |
| `apply` | None |

### `lumberhack resume [ID|latest] [options]`
Aliases: `redouble`, `unpause`

Resume a previous run after an interrupted terminal session, failed stage, or partial assessment interview. With no selector, it uses the latest run.

```bash
lumberhack resume
lumberhack resume latest --json
lumberhack resume 12 --assume
lumberhack resume --fix
lumberhack redouble latest
lumberhack unpause latest
```

| Flag | Description |
|---|---|
| `--fix` | Always run `lumberhack check --fix` before resuming. |
| `--no-fix` | Skip the automatic repair path even when clear artifact corruption is detected. |
| `--skip <stages>` | Forward skipped stages to the resumed pipeline after corruption and cancellation preflight. |
| `--scan-from <path>` | Forward current-state source material to the scan stage. Repeat for multiple sources. |
| `--assess-from <path>` | Forward future-state source material to the assess stage. Repeat for multiple sources. |
| `--assume` | Let the configured coding agent answer unresolved assessment questions with recommended defaults. |
| `--json` | Emit the resumed run summary as JSON. |
| `--quiet`, `-q` | Suppress human-readable output. |
| `--help`, `-h` | Show command help. |

`resume` is the recovery-shaped spelling for continuing an existing run.
`redouble` and `unpause` are aliases for the same behavior. With no selector,
it uses the latest run. Before handing control to the pipeline, it
runs the same recorded-work cancellation preflight as `cancel` and saves the
summary at `runs/<id>/resume-cancel.json`.
This clears stale locks from interrupted terminal sessions without requiring a
separate manual command. It then checks for clear corruption such as invalid
`meta.json` or invalid JSON artifacts. If that corruption is present, it runs
the existing `check --fix` coding-agent repair path and saves the repair JSON at
`runs/<id>/resume-check-fix.json`; `--fix` forces that repair path and `--no-fix`
skips it.

Use `resume` whenever you are continuing an interrupted or partial operator
session. If a run stopped for assessment answers, `resume` resumes the latest
run by default and drops back into the next unanswered question in an
interactive terminal. Use `resume --assume` when you want the configured coding agent to
apply recommended defaults and proceed. Answered and skipped questions are saved
inside `development_plan.md`, so an interrupted terminal interview resumes from
the first unresolved question instead of replaying the whole question round.

### `lumberhack scan [options]`
Aliases: `survey`, `probe`

Refresh or inspect current-state context directly.

```bash
lumberhack scan
lumberhack scan --from docs/current-architecture.md --from schemas
lumberhack scan --json
```

| Flag | Description |
|---|---|
| `--from <path>` | Add a file or folder as current-state source material. Repeat for multiple sources. |
| `--form <path>` | Typo alias for `--from`. |
| `--json` | Emit the scan summary as JSON. |
| `--quiet`, `-q` | Suppress human-readable output. |
| `--help`, `-h` | Show command help. |

`scan` writes `project_context.md`, `scan_metadata.json`, `execution_memory.md`, `project-context/analysis.md`, `project-context/metadata.json`, `project-context/references.json`, and `meta.json`. It uses the selected `CODING_AGENT` adapter to inspect the repository. If the coding-agent adapter is missing, fails, times out, or returns empty findings, `scan` fails loudly.

Use repeated `--from PATH` or `--form PATH` flags to add explicit current-state source material such as existing docs, architecture diagrams, screenshots, schemas, or research notes. Files and folders are both accepted. `--from A --from B` is supported; `--from A B` is not. Source material is summarized into the current project context and copied under `project-context/references/` with a JSON index for later stages. Re-running `scan --from PATH` updates the latest run by default so newly supplied current-state material merges with the existing context instead of creating an unrelated fresh run.

`scan` does not accept the build concept. The concept belongs to `assess`.

### `lumberhack assess [options] [concept]`
Aliases: `size`, `eval`

Create or continue the future-state assessment and interview.

```bash
lumberhack assess "Build a mobile appointment app"
lumberhack assess --from figma-notes.md --from architecture-diagrams "Build a mobile appointment app"
lumberhack assess --answer
lumberhack assess --assume
lumberhack assess --run latest --json "Build a mobile appointment app"
```

| Flag | Description |
|---|---|
| `--from <path>` | Add a file or folder as future-state source material. Repeat for multiple sources. |
| `--form <path>` | Typo alias for `--from`. |
| `--answer` | Apply `answers.json`, then prompt for any remaining unanswered questions in an interactive terminal. |
| `--assume` | Let the configured coding agent answer unresolved questions with recommended defaults. |
| `--run <id|latest>` | Use a specific run instead of the latest run. |
| `--json` | Emit the assessment summary as JSON. |
| `--quiet`, `-q` | Suppress human-readable output. |
| `--help`, `-h` | Show command help. |

`assess` writes `development_plan.md`, `delivery-target.json`, and the future-state support bundle under `spec/`. Before each interview generation or validation round, it asks the configured coding-agent adapter to prepare bounded research context for named external references in the concept or current plan, such as specific products, games, apps, events, APIs, libraries, standards, or domain terms. The assessment coding-agent task uses that research during the same round so follow-up questions can depend on what was just learned. It asks all materially useful planning questions for the current iteration, includes a recommended answer for each, allows interactive users to press Enter for that default, and avoids asking questions that can be answered from the repo, supplied sources, named-reference research, or existing artifacts.

`delivery-target.json` is emitted only after the assessment is validated. It is the hard target-boundary artifact for downstream LumberHack planning: product type, target platform(s), target runtime(s), execution model, primary toolchain, required tools, proof environment, first runnable workflow, deployment target, explicit non-goals, assumptions, and open questions. Ambiguous product surfaces such as "make a game" must be resolved before validation, for example browser game versus Godot, Unreal Engine, Unity, or a local Python runtime.

Use repeated `--from PATH` or `--form PATH` flags to add explicit future-state source material such as Figma notes, concept art, whiteboard exports, architecture diagrams, schemas, proof requirements, or product docs. Files and folders are both accepted. `--from A --from B` is supported; `--from A B` is not. During the interactive `run` setup, natural-language source hints are handed to the configured coding agent to resolve against the working tree; unresolved hints warn and continue instead of crashing the run. lumber-hack asks the configured coding agent to summarize accepted sources into `spec/source_context.md` before the assessment coding-agent task runs, then preserves inspectable references under `spec/references/` with `spec/references.json`. The shell validates and copies paths; the agent owns interpretation.

`answers.json` is an optional transient input for non-interactive `assess --answer`; the durable planning state lives in `development_plan.md`. Partial `answers.json` files are applied safely, but validation waits until all current questions are answered or explicitly skipped. Manual answer files should bind each answer to the current question text, for example `{"answers":{"1":{"question":"...","answer":"..."}}}`; ordinal-only answer files are reserved for LumberHack's internal `--assume` path so stale files cannot silently answer a different question set. In an interactive terminal, `assess --answer` and `resume` resume at the next unanswered question and save progress after each answer or skip.

### `lumberhack delegate [options]`
Aliases: `man`, `bounce`

Regenerate discipline briefs from settled scan and assessment artifacts.

```bash
lumberhack delegate --json
```

| Flag | Description |
|---|---|
| `--run <id|latest>` | Use a specific run instead of the latest run. |
| `--json` | Emit the delegation summary as JSON. |
| `--quiet`, `-q` | Suppress human-readable output. |
| `--help`, `-h` | Show command help. |

`delegate` writes `disciplines.json` and updates completion metadata in `meta.json`.

### `lumberhack slice [options]`
Aliases: `chop`, `seg`

Break discipline briefs into dependency-ordered implementation slices.

```bash
lumberhack slice --json
lumberhack slice --run latest --discipline Frontend --json
```

| Flag | Description |
|---|---|
| `--run <id|latest>` | Use a specific run instead of the latest run. |
| `--discipline <name>` | Process only the matching discipline and append/update its slices. |
| `--json` | Emit the slice summary as JSON. |
| `--quiet`, `-q` | Suppress human-readable output. |
| `--help`, `-h` | Show command help. |

`slice` writes:

- `slices.json`
- `slice-flags.json`
- `slice-flags.md`

### `lumberhack ticket [options]`
Aliases: `tag`, `map`

Convert approved slices into provisional tickets.

```bash
lumberhack ticket --json
lumberhack ticket --run latest --discipline Frontend --slice "Main menu" --json
```

| Flag | Description |
|---|---|
| `--run <id|latest>` | Use a specific run instead of the latest run. |
| `--discipline <name>` | Process only slices under the matching discipline. |
| `--slice <name>` | Process only the matching slice name. |
| `--json` | Emit the ticket-generation summary as JSON. |
| `--quiet`, `-q` | Suppress human-readable output. |
| `--help`, `-h` | Show command help. |

`ticket` writes:

- `unapproved_tickets.json`
- `ticket-flags.json`
- `ticket-flags.md`
- `ticket-contract-failures.json` when draft tickets need repair guidance

### `lumberhack realign [options]`
Aliases: `stack`, `sync`

Review and approve the provisional queue before adapter import.

```bash
lumberhack realign --json
```

| Flag | Description |
|---|---|
| `--run <id|latest>` | Use a specific run instead of the latest run. |
| `--json` | Emit the realign summary as JSON. |
| `--quiet`, `-q` | Suppress human-readable output. |
| `--help`, `-h` | Show command help. |

`realign` reads the draft queue and ticket flags, makes only minimal repairs, and writes `tickets.json`. Serious unresolved concerns are written to `realign-flags.json` and `realign-flags.md` and printed as warnings.

### `lumberhack apply [options]`
Aliases: `haul`, `load`

Import approved tickets through the configured ticket-manager adapter.

```bash
lumberhack apply --json
```

| Flag | Description |
|---|---|
| `--run <id|latest>` | Use a specific run instead of the latest run. |
| `--json` | Emit the apply summary as JSON. |
| `--quiet`, `-q` | Suppress human-readable output. |
| `--help`, `-h` | Show command help. |

`apply` uses only `ADAPTER` from `.lumber-hack/config.env`; there is no adapter override flag.

### `lumberhack check [ID|latest] [options]`
Aliases: `inspect`, `ping`

Inspect run state and write a numbered report. Without `--fix`, this is diagnostic.


```bash
lumberhack check
lumberhack check latest
lumberhack check 12
lumberhack check 12 --fix
lumberhack check --json
```

| Flag | Description |
|---|---|
| `--fix` | Reuse or create the check report, then let the coding agent attempt the safest concrete repair. |
| `--json` | Emit the check summary as JSON. |
| `--quiet`, `-q` | Suppress human-readable output. |
| `--help`, `-h` | Show command help. |

The command asks the selected coding agent to turn the run artifacts into a human-readable report under `.lumber-hack/runs/<id>/check_reports/<report-number>/report.md`. It also includes run status, completed pipeline steps, artifact errors, ticket-level contract issues, planning warnings from slice/ticket/realign flag files, and recommended next commands.

`--fix` reuses the latest existing check report for that run when one exists, then asks the coding agent to attempt the safest concrete repair and write its fix summary to the same report folder as `fix.md`.

### `lumberhack cancel [options]`
Aliases: `stump`, `terminate`

Stop live lumber-hack work recorded for the current project and clean stale runtime records. This is mainly for intentionally stopping work before leaving a project or machine; normal recovery should use `resume`, which runs the recorded-work cancellation preflight automatically before resuming.

```bash
lumberhack cancel
lumberhack cancel --json
```

| Flag | Description |
|---|---|
| `--json` | Emit one machine-readable summary object. |
| `--quiet`, `-q` | Suppress human-readable output. |
| `--help`, `-h` | Show command help. |

`cancel` reports registry records, project locks, and run locks with the pid, stage or command, run id when known, action, and log path when available. It sends TERM, waits briefly, then sends KILL to survivors.

### Lifecycle Commands

| Command | Aliases | Flags | Purpose |
|---|---|---|---|
| `init` | `plant`, `boot` | `--quiet|-q`, `--help|-h` | Initialize `.lumber-hack/` in the current project. |
| `install` | none | `--quiet|-q`, `--help|-h` | Install the CLI locally. |
| `update` | `whet`, `patch` | `--walk`, `--quiet|-q`, `--help|-h` | Update the CLI and sync project files. |
| `uninstall` | `leave`, `purge` | `--quiet|-q`, `--help|-h` | Remove local CLI launchers. |
| `version` | none | `--version`, `-v` through the dispatcher | Print the CLI version. |

For package-manager installs, update with `npm update -g lumber-hack` or `bun update -g lumber-hack`. `lumberhack update` still syncs project files, but it does not self-update a package-managed CLI. Use `update --walk` when running from a nested directory and you want to sync the nearest parent project.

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
