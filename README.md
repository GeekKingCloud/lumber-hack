# lumber-hack

lumber-hack turns a repository and a product concept into a durable plan and an adapter-ready ticket queue.

## Scope Boundary

`run` is the intended fresh-start path. It guides the project through scan, assessment, planning, ticket generation, review, and adapter import. `resume`, `check`, `cancel`, and `clean` are the normal support commands. The stage commands are advanced entrypoints for debugging, recovery, reruns, or deliberate manual control. They assume earlier artifacts already exist; if those prerequisites are missing, they fail clearly rather than recreating the whole pipeline implicitly.

lumber-hack stores artifacts under `.lumber-hack/runs/<id>/`. Fresh run IDs are monotonic across active runs and `.lumber-hack/aborted-runs/<id>-.../` archives, so archived logs keep their original number and are not overwritten by later runs.

Project-scoped workflow commands are exclusive per project. If another `lumberhack` command is already active for the same `.lumber-hack/`, a new workflow command fails fast instead of racing runtime files.

## Quick Start

```bash
# One-time package install.
bun install -g lumber-hack
# or: npm install -g lumber-hack

cd my-project
lumberhack init                                      # set up .lumber-hack/ in the current directory
lumberhack run "Build a mobile appointment app"     # guided scan, assessment, planning, tickets, review, and apply
lumberhack resume                                   # continue an interrupted or partial run
lumberhack check                                    # inspect run status and next steps
```

Run `lumberhack` with no arguments for an interactive menu:

```
+--------------------------------------------------+
|            lumber-hack — Menu                    |
+--------------------------------------------------+

  0) init        | plant     | boot       — Initialise .lumber-hack/ in current directory
  1) run         | hew       | execute    — Guided full pipeline through apply
  2) resume      | redouble  | unpause    — Repair clear corruption, then resume a run
  3) check       | inspect   | ping       — Report run status, issues, and next steps
  4) cancel      | stump     | terminate  — Stop live lumber-hack work recorded for this project
  5) clean       | mulch     | sweep      — Archive inactive runs without changing tickets
  6) scan        | survey    | probe      — Step 1: scan codebase and gather requirements
  7) assess      | size      | eval       — Step 2: analyze scope, questions, and requirements
  8) delegate    | man       | bounce     — Step 3: break project into disciplines
  9) slice       | chop      | seg        — Step 4: create dependency-ordered ticket slices
  10) ticket     | tag       | map        — Step 5: generate a draft queue from slices
  11) realign    | stack     | sync       — Step 6: approve or minimally repair the draft queue
  12) apply      | haul      | load       — Step 7: import tickets through the selected adapter
  13) update     | whet      | patch      — Update lumber-hack to the latest version
  14) install                             — Install lumber-hack on this machine
  15) uninstall  | leave     | purge      — Remove lumber-hack
  16) version                             — Print the lumber-hack version
```

After setup, the normal operator loop is `lumberhack run`, `lumberhack resume`
after a partial or failing run, `lumberhack check`, and `lumberhack cancel` when
live work needs to stop. Use `lumberhack clean` to archive old run directories.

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

---

## CLI Contract

- `--quiet|-q` is the only global flag.
- `--json` is command-local and only belongs after JSON-capable workflow commands.
- Leading `lumberhack --json scan` is not supported.
- `-j` is not supported anywhere.
- Non-JSON lifecycle commands reject `--json`.
- Run `lumberhack help`, `lumberhack --help`, or `lumberhack -h` for the command menu.
- Run `lumberhack version`, `lumberhack --version`, or `lumberhack -v` for the installed CLI version.
- Run `lumberhack` with no arguments for the interactive menu.
- Hidden lumber-hack env knobs are not supported. Behavior comes from CLI args, `.lumber-hack/config.env`, or standard OS/runtime environment such as `HOME`, `PATH`, and temp directories.
- Config values are loaded from `.lumber-hack/config.env`; ambient `LUMBERHACK_*` or `LH_*` variables do not override production behavior.
- The project command lock at `.lumber-hack/.lock/command/owner` is diagnostic runtime state, not user configuration.
- `cancel` is project-scoped. It stops only registered lumber-hack process trees and lock owners for the current project, removes stale records, and does not scan arbitrary OS processes by name.
- `clean` never stops processes, invokes adapters, or changes ticket state. Live process or lock records refuse cleanup with `cancel` guidance.
- Normal output stays focused on guided prompts, stage changes, warnings, errors, and final summaries. Set `VERBOSE_OUTPUT=true` in `.lumber-hack/config.env` when debugging detailed pipeline attempts or per-slice/per-ticket loop chatter.
- Interactive terminals show lightweight wait indicators while coding-agent tasks are thinking. Colors are auto-detected and disabled for non-TTY output.

---

## Commands

`ticket` is the canonical ticket-generation command.

### `init`
Aliases: `plant`, `boot`

Initialize `.lumber-hack/` in the current project.

```bash
lumberhack init
```

| Flag       | Aliases  | Values  | Description                     |
|------------|----------|---------|---------------------------------|
| `--quiet`  | `-q`     |         | Suppress human-readable output  |

---

### `run [concept]`
Aliases: `hew`, `execute`

Start a fresh guided planning pipeline. `run` creates the next run id and moves through scan, assess, delegate, slice, ticket, realign, and apply unless stages are skipped.

```bash
lumberhack run "Build a Node.js API with a React frontend"
lumberhack run --scan-from docs/current-architecture.md --assess-from designs "Build a Node.js API with a React frontend"
lumberhack run --skip scan assess --json "Use existing scan and assessment artifacts"
```

| Argument     | Values     | Description                                   |
|--------------|------------|-----------------------------------------------|
| `[concept]`  | free text  | Product idea or planning goal for assessment  |

| Flag             | Aliases  | Values          | Description                                                                   |
|------------------|----------|-----------------|-------------------------------------------------------------------------------|
| `--skip`         |          | stage names     | Skip stages. Accepts comma-separated or space-separated names after one flag  |
| `--scan-from`    |          | file or folder  | Current-state source material for scan. Repeat for multiple sources           |
| `--assess-from`  |          | file or folder  | Future-state or design source material. Repeat for multiple sources           |
| `--assume`       |          |                 | Let the coding agent answer unresolved questions with recommended defaults    |
| `--json`         |          |                 | Emit the final run summary as JSON                                            |
| `--quiet`        | `-q`     |                 | Suppress human-readable output                                                |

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

| Skip stage  | Required artifact                                                           |
|-------------|-----------------------------------------------------------------------------|
| `scan`      | `project_context.md` and scan metadata                                      |
| `assess`    | `development_plan.md` and `delivery-target.json`                            |
| `delegate`  | `disciplines.json` plus delegation completion metadata                      |
| `slice`     | `slices.json` and `slice-flags.json` plus slice completion metadata         |
| `ticket`    | `unapproved_tickets.json` and ticket flags plus ticket completion metadata  |
| `realign`   | `tickets.json` plus realign completion metadata                             |
| `apply`     | None                                                                        |

**Use cases:**

| Goal                                       | Command                                                      |
|--------------------------------------------|--------------------------------------------------------------|
| Start a normal guided workflow             | `lumberhack run "Build a Node.js API"`                       |
| Include existing current-state material    | `lumberhack run --scan-from docs/current.md "Build an API"`  |
| Include future-state source material       | `lumberhack run --assess-from designs "Build an API"`        |
| Reuse existing scan and assessment output  | `lumberhack run --skip scan assess --json "Use artifacts"`   |

---

### `resume [ID|latest]`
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

| Argument        | Values                   | Description                                   |
|-----------------|--------------------------|-----------------------------------------------|
| `[ID\|latest]`  | run id, `latest`, empty  | Existing run to resume; empty means `latest`  |

| Flag             | Aliases  | Values          | Description                                                                  |
|------------------|----------|-----------------|------------------------------------------------------------------------------|
| `--fix`          |          |                 | Always run `check --fix` before resuming                                     |
| `--no-fix`       |          |                 | Skip automatic repair even when clear artifact corruption is detected        |
| `--skip`         |          | stage names     | Forward skipped stages to the resumed pipeline                               |
| `--scan-from`    |          | file or folder  | Forward current-state source material to scan. Repeat for multiple sources   |
| `--assess-from`  |          | file or folder  | Forward future-state source material to assess. Repeat for multiple sources  |
| `--assume`       |          |                 | Let the coding agent answer unresolved questions with recommended defaults   |
| `--json`         |          |                 | Emit the resumed run summary as JSON                                         |
| `--quiet`        | `-q`     |                 | Suppress human-readable output                                               |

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

**Use cases:**

| Goal                                    | Command                       |
|-----------------------------------------|-------------------------------|
| Resume the latest interrupted run       | `lumberhack resume`           |
| Resume a specific run                   | `lumberhack resume 012`       |
| Resume and accept assessment defaults   | `lumberhack resume --assume`  |
| Force a bounded repair before resuming  | `lumberhack resume --fix`     |

---

### `check [ID|latest]`
Aliases: `inspect`, `ping`

Inspect run state and write a numbered report. Without `--fix`, this is diagnostic.

```bash
lumberhack check
lumberhack check latest
lumberhack check 12
lumberhack check 12 --fix
lumberhack check --json
```

| Argument        | Values                   | Description                                    |
|-----------------|--------------------------|------------------------------------------------|
| `[ID\|latest]`  | run id, `latest`, empty  | Run to inspect; empty means latest active run  |

| Flag       | Aliases  | Values  | Description                                              |
|------------|----------|---------|----------------------------------------------------------|
| `--fix`    |          |         | Let the coding agent attempt the safest concrete repair  |
| `--json`   |          |         | Emit the check summary as JSON                           |
| `--quiet`  | `-q`     |         | Suppress human-readable output                           |

The command asks the selected coding agent to turn the run artifacts into a human-readable report under `.lumber-hack/runs/<id>/check_reports/<report-number>/report.md`. It also includes run status, completed pipeline steps, artifact errors, ticket-level contract issues, planning warnings from slice/ticket/realign flag files, and recommended next commands.

`--fix` reuses the latest existing check report for that run when one exists, then asks the coding agent to attempt the safest concrete repair and write its fix summary to the same report folder as `fix.md`.

**Use cases:**

| Goal                          | Command                    |
|-------------------------------|----------------------------|
| Inspect the latest run        | `lumberhack check`         |
| Inspect a specific run        | `lumberhack check 012`     |
| Ask for a bounded repair      | `lumberhack check --fix`   |
| Inspect with structured JSON  | `lumberhack check --json`  |

---

### `cancel`
Aliases: `stump`, `terminate`

Stop live lumber-hack work recorded for the current project and clean stale runtime records. This is mainly for intentionally stopping work before leaving a project or machine; normal recovery should use `resume`, which runs the recorded-work cancellation preflight automatically before resuming.

```bash
lumberhack cancel
lumberhack cancel --json
```

| Flag       | Aliases  | Values  | Description                               |
|------------|----------|---------|-------------------------------------------|
| `--json`   |          |         | Emit one machine-readable summary object  |
| `--quiet`  | `-q`     |         | Suppress human-readable output            |

`cancel` reports registry records, project locks, and run locks with the pid, stage or command, run id when known, action, and log path when available. It sends TERM, waits briefly, then sends KILL to survivors.

---

### `clean`
Aliases: `mulch`, `sweep`

Archive run directories under `.lumber-hack/aborted-runs/<id>-<UTC>/run`. By default, every active run that cannot be conservatively proven complete is a candidate. `--completed` also includes runs whose metadata records both completed adapter apply states.

```bash
lumberhack clean
lumberhack clean --keep latest 7,12
lumberhack clean --completed --dangerous --json
```

| Flag          | Aliases  | Values                         | Description                                      |
|---------------|----------|--------------------------------|--------------------------------------------------|
| `--completed` |          |                                | Include conservatively completed runs            |
| `--keep`      |          | run numbers or `latest`        | Keep repeated, comma-, or space-separated runs   |
| `--dangerous` |          |                                | Bypass prompts; required outside an interactive TTY |
| `--json`      |          |                                | Emit candidates, decisions, archives, and failures |
| `--quiet`     | `-q`     |                                | Suppress human-readable output                   |

All keep selectors are normalized, deduplicated, and validated before prompts or moves. Interactive cleanup asks once for each unkept candidate and gathers every answer before mutation. A live project lock, run lock, or registered process causes a read-only preflight refusal; run `lumberhack cancel` deliberately, then retry. Cleanup rechecks live work before each move and never invokes coding-agent or ticket-manager adapters. Archived IDs remain reserved, so future run IDs stay monotonic.

JSON statuses are `cleaned`, `nothing_to_clean`, and `partial_failure`. The summary includes candidate classifications, explicitly kept runs, interactively declined runs, archived paths, and failures.

---

### `scan`
Aliases: `survey`, `probe`

Refresh or inspect current-state context directly.

```bash
lumberhack scan
lumberhack scan --from docs/current-architecture.md --from schemas
lumberhack scan --json
```

| Flag       | Aliases  | Values          | Description                                                 |
|------------|----------|-----------------|-------------------------------------------------------------|
| `--from`   |          | file or folder  | Current-state source material. Repeat for multiple sources  |
| `--form`   |          | file or folder  | Typo alias for `--from`                                     |
| `--json`   |          |                 | Emit the scan summary as JSON                               |
| `--quiet`  | `-q`     |                 | Suppress human-readable output                              |

`scan` writes `project_context.md`, `scan_metadata.json`, `execution_memory.md`, `project-context/analysis.md`, `project-context/metadata.json`, `project-context/references.json`, and `meta.json`. It uses the selected `CODING_AGENT` adapter to inspect the repository. If the coding-agent adapter is missing, fails, times out, or returns empty findings, `scan` fails loudly.

Use repeated `--from PATH` or `--form PATH` flags to add explicit current-state source material such as existing docs, architecture diagrams, screenshots, schemas, or research notes. Files and folders are both accepted. `--from A --from B` is supported; `--from A B` is not. Source material is summarized into the current project context and copied under `project-context/references/` with a JSON index for later stages. Re-running `scan --from PATH` updates the latest run by default so newly supplied current-state material merges with the existing context instead of creating an unrelated fresh run.

`scan` does not accept the build concept. The concept belongs to `assess`.

---

### `assess [concept]`
Aliases: `size`, `eval`

Create or continue the future-state assessment and interview.

```bash
lumberhack assess "Build a mobile appointment app"
lumberhack assess --from figma-notes.md --from architecture-diagrams "Build a mobile appointment app"
lumberhack assess --answer
lumberhack assess --assume
lumberhack assess --run latest --json "Build a mobile appointment app"
```

| Argument     | Values     | Description                                   |
|--------------|------------|-----------------------------------------------|
| `[concept]`  | free text  | Product idea or planning goal for assessment  |

| Flag        | Aliases  | Values            | Description                                                                           |
|-------------|----------|-------------------|---------------------------------------------------------------------------------------|
| `--from`    |          | file or folder    | Future-state source material. Repeat for multiple sources                             |
| `--form`    |          | file or folder    | Typo alias for `--from`                                                               |
| `--answer`  |          |                   | Apply `answers.json`, then prompt for remaining questions in an interactive terminal  |
| `--assume`  |          |                   | Let the coding agent answer unresolved questions with recommended defaults            |
| `--run`     |          | run id, `latest`  | Use a specific run instead of the latest run                                          |
| `--json`    |          |                   | Emit the assessment summary as JSON                                                   |
| `--quiet`   | `-q`     |                   | Suppress human-readable output                                                        |

`assess` writes `development_plan.md`, `delivery-target.json`, and the future-state support bundle under `spec/`. Before each interview generation or validation round, it asks the configured coding-agent adapter to prepare bounded research context for named external references in the concept or current plan, such as specific products, games, apps, events, APIs, libraries, standards, or domain terms. The assessment coding-agent task uses that research during the same round so follow-up questions can depend on what was just learned. It asks all materially useful planning questions for the current iteration, includes a recommended answer for each, allows interactive users to press Enter for that default, and avoids asking questions that can be answered from the repo, supplied sources, named-reference research, or existing artifacts.

`delivery-target.json` is emitted only after the assessment is validated. It is the hard target-boundary artifact for downstream LumberHack planning: product type, target platform(s), target runtime(s), execution model, primary toolchain, required tools, proof environment, first runnable workflow, deployment target, explicit non-goals, assumptions, and open questions. Ambiguous product surfaces such as "make a game" must be resolved before validation, for example browser game versus Godot, Unreal Engine, Unity, or a local Python runtime.

Use repeated `--from PATH` or `--form PATH` flags to add explicit future-state source material such as Figma notes, concept art, whiteboard exports, architecture diagrams, schemas, proof requirements, or product docs. Files and folders are both accepted. `--from A --from B` is supported; `--from A B` is not. During the interactive `run` setup, natural-language source hints are handed to the configured coding agent to resolve against the working tree; unresolved hints warn and continue instead of crashing the run. lumber-hack asks the configured coding agent to summarize accepted sources into `spec/source_context.md` before the assessment coding-agent task runs, then preserves inspectable references under `spec/references/` with `spec/references.json`. The shell validates and copies paths; the agent owns interpretation.

`answers.json` is an optional transient input for non-interactive `assess --answer`; the durable planning state lives in `development_plan.md`. Partial `answers.json` files are applied safely, but validation waits until all current questions are answered or explicitly skipped. Manual answer files should bind each answer to the current question text, for example `{"answers":{"1":{"question":"...","answer":"..."}}}`; ordinal-only answer files are reserved for LumberHack's internal `--assume` path so stale files cannot silently answer a different question set. In an interactive terminal, `assess --answer` and `resume` resume at the next unanswered question and save progress after each answer or skip.

---

### `delegate`
Aliases: `man`, `bounce`

Regenerate discipline briefs from settled scan and assessment artifacts.

```bash
lumberhack delegate --json
```

| Flag       | Aliases  | Values            | Description                                   |
|------------|----------|-------------------|-----------------------------------------------|
| `--run`    |          | run id, `latest`  | Use a specific run instead of the latest run  |
| `--json`   |          |                   | Emit the delegation summary as JSON           |
| `--quiet`  | `-q`     |                   | Suppress human-readable output                |

`delegate` writes `disciplines.json` and updates completion metadata in `meta.json`.

---

### `slice`
Aliases: `chop`, `seg`

Break discipline briefs into dependency-ordered implementation slices.

```bash
lumberhack slice --json
lumberhack slice --run latest --discipline Frontend --json
```

| Flag            | Aliases  | Values            | Description                                                    |
|-----------------|----------|-------------------|----------------------------------------------------------------|
| `--run`         |          | run id, `latest`  | Use a specific run instead of the latest run                   |
| `--discipline`  |          | discipline name   | Process only the matching discipline and append/update slices  |
| `--json`        |          |                   | Emit the slice summary as JSON                                 |
| `--quiet`       | `-q`     |                   | Suppress human-readable output                                 |

`slice` writes:

- `slices.json`
- `slice-flags.json`
- `slice-flags.md`

---

### `ticket`
Aliases: `tag`, `map`

Convert approved slices into provisional tickets.

`ticket` compares each selected slice with the complete slice plan and earlier tickets before assigning verification. Expensive target-runtime proof gets one primary owner by default, while cheap regression reruns and justified re-proof for changed behavior, distinct layers, or distinct runtimes remain allowed. Redundant proof that cannot be resolved inside the one-ticket-per-slice contract is recorded as an `overlap` flag for `realign`.

```bash
lumberhack ticket --json
lumberhack ticket --run latest --discipline Frontend --slice "Main menu" --json
```

| Flag            | Aliases  | Values            | Description                                   |
|-----------------|----------|-------------------|-----------------------------------------------|
| `--run`         |          | run id, `latest`  | Use a specific run instead of the latest run  |
| `--discipline`  |          | discipline name   | Process only slices under the discipline      |
| `--slice`       |          | slice name        | Process only the matching slice               |
| `--json`        |          |                   | Emit the ticket-generation summary as JSON    |
| `--quiet`       | `-q`     |                   | Suppress human-readable output                |

`ticket` writes:

- `unapproved_tickets.json`
- `ticket-flags.json`
- `ticket-flags.md`
- `ticket-contract-failures.json` when draft tickets need repair guidance

---

### `realign`
Aliases: `stack`, `sync`

Review and approve the provisional queue before adapter import.

```bash
lumberhack realign --json
```

| Flag       | Aliases  | Values            | Description                                   |
|------------|----------|-------------------|-----------------------------------------------|
| `--run`    |          | run id, `latest`  | Use a specific run instead of the latest run  |
| `--json`   |          |                   | Emit the realign summary as JSON              |
| `--quiet`  | `-q`     |                   | Suppress human-readable output                |

`realign` reads the draft queue and ticket flags, makes only minimal repairs, and writes `tickets.json`. Its queue-wide approval pass attempts to consolidate redundant expensive proof or flags unresolved overlap while preserving cheap regression reruns and justified re-proof for changed behavior, distinct test layers, or distinct target runtimes. Deterministic timing guidance is bounded to one size tier from the draft estimate, capped at `L`, instead of repeatedly ratcheting the same signal or automatically assigning `XL`. Serious unresolved concerns are written to `realign-flags.json` and `realign-flags.md` and printed as warnings.

---

### `apply`
Aliases: `haul`, `load`

Import approved tickets through the configured ticket-manager adapter.

```bash
lumberhack apply --json
```

| Flag       | Aliases  | Values            | Description                                   |
|------------|----------|-------------------|-----------------------------------------------|
| `--run`    |          | run id, `latest`  | Use a specific run instead of the latest run  |
| `--json`   |          |                   | Emit the apply summary as JSON                |
| `--quiet`  | `-q`     |                   | Suppress human-readable output                |

`apply` uses only `ADAPTER` from `.lumber-hack/config.env`; there is no adapter override flag.

---

### `install`

Install the CLI locally. `install` has no subcommand aliases.

```bash
lumberhack install
```

| Flag  | Aliases  | Values  | Description       |
|-------|----------|---------|-------------------|
|       |          |         | No command flags  |

---

### `update`
Aliases: `whet`, `patch`

Update the CLI and sync project files.

```bash
lumberhack update
lumberhack update --walk
npm update -g lumber-hack
bun update -g lumber-hack
```

| Flag      | Aliases  | Values  | Description                                                             |
|-----------|----------|---------|-------------------------------------------------------------------------|
| `--walk`  |          |         | Search parent directories for a project `.lumber-hack/` folder to sync  |

For package-manager installs, update with `npm update -g lumber-hack` or `bun update -g lumber-hack`. `lumberhack update` still syncs project files, but it does not self-update a package-managed CLI. Use `update --walk` when running from a nested directory and you want to sync the nearest parent project.

---

### `help`
Aliases: `--help`, `-h`

Print the command menu and global flag summary.

```bash
lumberhack help
lumberhack --help
lumberhack -h
```

| Flag  | Aliases  | Values  | Description       |
|-------|----------|---------|-------------------|
|       |          |         | No command flags  |

---

### `version`
Aliases: `--version`, `-v`

Print the CLI version.

```bash
lumberhack version
lumberhack --version
lumberhack -v
```

| Flag  | Aliases  | Values  | Description       |
|-------|----------|---------|-------------------|
|       |          |         | No command flags  |

---

### `uninstall`
Aliases: `leave`, `purge`

Remove local CLI launchers.

```bash
lumberhack uninstall
```

| Flag  | Aliases  | Values  | Description       |
|-------|----------|---------|-------------------|
|       |          |         | No command flags  |

---

## Project State

```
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
VERBOSE_OUTPUT=false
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
