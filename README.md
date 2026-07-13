# lumber-hack

lumber-hack turns a repository and a product concept into a durable plan, an adapter-ready ticket queue, and an executed workflow.

## Scope Boundary

`run` is the only fresh-start workflow command. A fresh run always executes the full planning and execution pipeline. Use `resume` to continue the same run, `retry` to create an immutable-lineage recovery run, `check` for diagnosis and repair guidance, `cancel` to stop recorded live work, and `clean` to archive inactive runs.

Pipeline stages are internal implementation contracts. They are not public dispatcher commands, menu choices, aliases, or supported recovery entrypoints.

## Quick Start

```bash
# Install once with npm or Bun.
npm install -g lumber-hack
# or: bun install -g lumber-hack

cd /path/to/project
lumberhack init
lumberhack run "Build a mobile appointment app"
```

For an interrupted or failed workflow:

```bash
lumberhack check
lumberhack resume
lumberhack retry
```

The public command menu is:

```text
Commands:
  init       | plant      | boot       — Initialise .lumber-hack/ in current directory
  run        | hew        | execute    — Guided full pipeline through apply
  resume     | redouble   | unpause    — Repair clear corruption, then resume a run
  retry      | salvage    | stim       — Create a new run from validated planning lineage
  clean      | mulch      | sweep      — Archive inactive runs without changing tickets
  check      | inspect    | ping       — Report run status, issues, and next steps
  cancel     | stump      | terminate  — Stop live lumber-hack work recorded for this project
  update     | whet       | patch      — Update lumber-hack to the latest version
  uninstall  | leave      | purge      — Remove lumber-hack
  install                              — Install lumber-hack on this machine
  help       | --help     | -h         — Print the command menu
  version    | --version  | -v         — Print the lumber-hack version
```

Use canonical command names in automation. Aliases are equivalent interactive conveniences.

## Install

### npm or Bun

```bash
npm install -g lumber-hack
# or
bun install -g lumber-hack
```

Package installs expose `lumberhack`, `lumber`, `lh`, and `lumber-hack`. Run the command directly, for example `lumberhack init`.

Package launchers require Bash 4.3 or newer. On Windows, install Git Bash. Set `LUMBERHACK_BASH` only when the launcher cannot discover the correct Bash executable.

### Installer

Linux or Git Bash:

```bash
curl -fsSL https://raw.githubusercontent.com/GeekKingCloud/lumber-hack/main/install.sh | bash
```

macOS ships an older Bash. Install current dependencies and invoke the installer with Homebrew Bash:

```bash
brew install bash jq git
curl -fsSL https://raw.githubusercontent.com/GeekKingCloud/lumber-hack/main/install.sh | "$(brew --prefix)/bin/bash"
```

The installer checks out lumber-hack under `~/lumber-hack` and creates command wrappers under `~/.local/bin`.

## CLI Contract

- `--quiet|-q` is the only global dispatcher flag. It may appear before or after the command.
- `--json` is command-local and belongs after JSON-capable workflow commands, such as `lumberhack check --json`.
- Leading `lumberhack --json check` is not supported.
- `-j` is not supported.
- Non-JSON lifecycle and admin commands reject `--json`.
- Project behavior comes from explicit command arguments and `.lumber-hack/config.env`, not hidden `LH_*`, `LUMBERHACK_RUN_ID`, or `LUMBERHACK_DEP_*` environment variables.
- Project-scoped commands acquire `.lumber-hack/.lock/command/owner`. Run one project-scoped command at a time.

## Workflow Commands

### `init`

```bash
lumberhack init [--quiet|-q]
```

Initialises `.lumber-hack/`, writes the project config template, and updates project ignore rules.

### `run [concept]`

```bash
lumberhack run "Build a Node.js API with a React frontend"
lumberhack run --scan-from docs/current.md --assess-from designs "Build the new workflow"
lumberhack run --assume --json "Build a CLI password manager"
```

Starts a fresh run and executes the full pipeline. `run` never selects or resumes an existing run, and it does not expose stage skipping. Passing `latest` or a numeric run id as the concept is rejected with `resume` guidance.

| Option | Value | Purpose |
| --- | --- | --- |
| `--scan-from` | file or folder | Add current-state source material; repeat for multiple sources |
| `--assess-from` | file or folder | Add future-state or design material; repeat for multiple sources |
| `--assume` | | Let the configured coding agent apply recommended assessment defaults |
| `--json` | | Emit a machine-readable run summary |
| `--quiet`, `-q` | | Suppress human-readable output |

In an interactive terminal, `run` asks for existing source material, the product concept, optional future-state sources, and unresolved assessment decisions. Press Enter to accept a recommended answer or type `skip` to record that a question was deliberately left unanswered.

### `resume [ID|latest]`

```bash
lumberhack resume
lumberhack resume 3 --fix
lumberhack resume latest --no-fix --json
```

Resumes an existing run through the normal pipeline. With no selector it uses the latest existing run. Before resuming, it performs the same recorded-work cancellation preflight as `cancel`; clear metadata or JSON corruption can be repaired automatically unless `--no-fix` is supplied.

| Option | Purpose |
| --- | --- |
| `--fix` | Always run the check repair path before resuming |
| `--no-fix` | Disable automatic repair before resuming |
| `--assume` | Let the configured coding agent answer unresolved assessment questions |
| `--json` | Emit the resumed workflow summary as JSON |
| `--quiet`, `-q` | Suppress human-readable output |

### `retry [ID|latest]`

```bash
lumberhack retry
lumberhack retry 3
lumberhack retry latest --json
```

Allocates a new monotonic run from the selected source run, which defaults to `latest`. It verifies that the source is inactive, rooted under this project's run directory, symlink-free, and unchanged across the copy. Only the strictly validated contiguous planning prefix and valid partial question, slice, or ticket progress are carried forward; logs, locks, task traces, check reports, runtime state, and stale execution memory are omitted and regenerated where appropriate.

The new run starts at the first incomplete stage. A completed source produces a new `pipeline_complete` no-op run. Apply attempts are fail-closed: a started attempt without a strict completion receipt is not replayed until `apply-reconciliation.json` records `confirmed_complete`, `confirmed_no_side_effects`, or `partial`; partial state remains blocked.

| Option | Purpose |
| --- | --- |
| `--assume` | Let the configured coding agent answer unresolved assessment questions |
| `--json` | Emit lineage and resumed workflow state as JSON |
| `--quiet`, `-q` | Suppress human-readable output |

### `clean`

```bash
lumberhack clean
lumberhack clean --keep latest,3
lumberhack clean --completed --dangerous --json
```

Archives selected inactive runs under `.lumber-hack/aborted-runs/`. `--completed` includes completed runs, `--keep` preserves selectors, and non-interactive cleanup requires `--dangerous`. Cleanup never stops processes, invokes adapters, or mutates ticket state.

### `check [ID|latest]`

```bash
lumberhack check
lumberhack check 3 --fix
lumberhack check latest --json
```

Inspects run metadata, artifacts, planning warnings, and ticket execution state. It writes a numbered report under the selected run. Without `--fix` it is report-only; with `--fix` it may ask the configured coding agent to attempt the recommended repair.

### `cancel`

```bash
lumberhack cancel
lumberhack cancel --json
```

Stops live process trees and lock owners recorded for the current project, then clears stale runtime records. It does not scan arbitrary processes by name, archive runs, invoke adapters, or mutate tickets.

## Admin Commands

### `update`

```bash
lumberhack update
lumberhack update --walk
```

Git installs update with `git pull --ff-only`. Package installs print npm/Bun update guidance and still sync project files. `--walk` searches parent directories for the nearest project root.

### `install`, `uninstall`, `help`, and `version`

```bash
lumberhack install
lumberhack uninstall
lumberhack help
lumberhack version
```

`install` and `uninstall` manage the home checkout and wrappers. `help` prints the public command menu. `version` reads the shipped `VERSION` file.

## Project State

```text
project/
└── .lumber-hack/
    ├── config.env
    ├── runtime/
    ├── aborted-runs/
    └── runs/
        └── 001/
            ├── meta.json
            ├── project_context.md
            ├── development_plan.md
            ├── delivery-target.json
            ├── execution_memory.md
            ├── tickets.json
            └── check_reports/
```

Run directories also contain generated context, planning, queue-review, and ticket execution artifacts. `meta.json` is the lifecycle record; generated Markdown support files are inspectable context, not a replacement for project-owned source material.

## Config

`.lumber-hack/config.env` contains lumber-hack-specific configuration:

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

`ADAPTER` selects the ticket-manager adapter. `CODING_AGENT` selects the coding-agent adapter used for repository analysis, planning, repair, and execution. Keep secrets in the adapter's supported credential store or environment, not in committed project config.

## License

GPL-3.0-only. See [LICENSE](LICENSE).
