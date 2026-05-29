# lumber-hack Agent Guide

**For AI assistants:** See [STYLE.md](STYLE.md) for command patterns and project conventions.

This guide is for AI assistants using the shipped `lumberhack` CLI on the current `dev` branch.

Installer behavior:

- `install.sh` installs lumber-hack into `~/.lumber-hack`.
- Installed command names are `lumberhack`, `lumber`, `lh`, and `lumber-hack`.
- On Windows/Git Bash, the installer also writes `lumberhack.cmd`, `lumber.cmd`, `lh.cmd`, and `lumber-hack.cmd`.
- Do not add repo-source overrides or project-local launcher paths.
- Do not create coding-agent-owned scratch or capture folders inside `.lumber-hack/`, generated runtime folders, or worker worktrees. Put disposable captures under `$env:TEMP\codex\...` and durable scratch under `C:\Users\thete\.codex\scratch\...`.

Public command surface:

- `install`
- `uninstall`
- `init`
- `update`
- `scan`
- `assess`
- `delegate`
- `slice`
- `ticket`
- `realign`
- `apply`
- `run`
- `check`
- `cancel`
- `version`

Command aliases:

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

There is no separate agent-only command set such as `feasibility`, `disciplines`, `tickets`, `status`, or `config`.

## CLI Contract

- `--quiet|-q` is the only global dispatcher flag.
- `--json` is command-local and belongs after JSON-capable workflow commands, for example `lumberhack scan --json`.
- Leading `lumberhack --json scan` is not supported.
- `-j` is not supported anywhere.
- `lumberhack check [ID|latest] [--fix] [--json] [--quiet|-q]` defaults to the latest active run when no selector is provided. Without `--fix`, it only writes a numbered coding-agent report under the selected run. With `--fix`, it may make changes while attempting the report's recommended repair.
- Non-JSON lifecycle commands reject `--json`.
- Hidden lumber-hack env knobs are not supported. Do not rely on `LH_*`, `LUMBERHACK_RUN_ID`, `LUMBERHACK_DEP_*`, or similar ambient env values to change behavior.
- Configurable lumber-hack behavior belongs in `.lumber-hack/config.env`.
- Project-scoped workflow commands acquire `.lumber-hack/.lock/command/owner` as runtime state. Do not make this a config option or add a bypass flag.
- `cancel` is project-scoped and does not acquire the normal command lock. It stops live processes recorded under `.lumber-hack/runtime/processes/`, the project command lock owner, and active run lock owners, then clears stale runtime records. It does not mutate ticket queues or archive runs.
- lumber-hack-launched coding agents must read every applicable project-owned `AGENTS.md`, including nested files and pointer/shared instruction files, before doing task work.

## Recommended Flow

```bash
lumberhack init
lumberhack scan
lumberhack scan --from docs/current-architecture.md --from schemas
lumberhack assess "Build a SaaS CRM for small dental clinics"
lumberhack assess --from figma-notes.md --from target-architecture "Build a SaaS CRM for small dental clinics"
lumberhack assess --answer
lumberhack delegate --json
lumberhack slice --json
lumberhack ticket --json
lumberhack realign --json
lumberhack apply --json
```

`scan` inspects current-state context only and writes `project_context.md`, `scan_metadata.json`, and the `project-context/` bundle. It requires the configured coding agent; if the coding agent is unavailable or fails, `scan` fails.

`scan --from PATH` and `scan --form PATH` accept files or folders as explicit current-state source material. Repeat the flag for multiple sources; no variadic `--from A B C` form exists. Re-running `scan --from PATH` updates the latest run by default so new current-state material is merged into the existing project context rather than replacing unrelated useful context. Source references are copied under `project-context/references/` and summarized in `project-context/references.json`. Future-state concept, design targets, and product requirements still belong to `assess`.

Without `--run`, `run` creates the next fresh run id after the highest active run or `.lumber-hack/aborted-runs/<id>-.../` archive. `--run latest` selects only active runs under `.lumber-hack/runs/`.

`assess` owns the future-state concept and writes `development_plan.md` plus a future-state support bundle under `spec/`. It asks all materially useful planning questions for the current iteration, includes a recommended default for each, records answers, and avoids questions that can be answered from the repo.

`assess --from PATH` and `assess --form PATH` accept files or folders as explicit future-state source material. Repeat the flag for multiple sources; no variadic `--from A B C` form exists. Source material is summarized by the configured coding agent into `spec/source_context.md` before the assessment LLM runs. Inspectable references are copied under `spec/references/` and summarized in `spec/references.json`. Current-state repository context still belongs to `scan`.

`delegate`, `slice`, and `ticket` consume `project_context.md`, `development_plan.md`, and generated support context.

`realign` performs only minimal ticket repairs. Serious unresolved concerns are written to `realign-flags.json` and `realign-flags.md` and printed as warnings.

`apply` uses only `ADAPTER` from `.lumber-hack/config.env`.

## Full Pipeline

```bash
lumberhack run "Build a CLI password manager"
lumberhack run --run latest --json
lumberhack run --skip scan,assess delegate --run latest --json
lumberhack check
lumberhack check latest --fix
lumberhack check latest --json
lumberhack cancel --json
```

`run --skip` accepts comma-separated and space-separated stage names after one `--skip`. Repeated `--skip` is not supported. Every skipped stage validates its required artifacts before later stages run.

## File Layout

```text
project/
└── .lumber-hack/
    ├── config.env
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

`execution_memory.md` is generated support context. lumber-hack refreshes it from settled run artifacts so later prompts get compact decisions, queue rationale, proof obligations, non-goals, timing risks, and verification expectations. Do not treat it as user-authored source of truth.

## Config

`.lumber-hack/config.env` contains lumber-hack-specific configuration:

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

## Operational Tips

- Prefer `--json` when another tool or agent needs structured output.
- Put `--json` after the command that supports it.
- Use `--run <id|latest>` to target an existing run explicitly.
- Use `update --walk` from nested directories when you want to sync the nearest project root.
- Keep only one project-scoped lumber-hack command active per project. A second command should fail fast with the active pid, command, cwd, and start time.
- Edit `project_context.md` before `assess` when current-state notes or constraints matter.
- Make sure `CODING_AGENT` selects an available coding-agent adapter before running `scan`, `realign`, `check --fix`, or full `run`; `apply` uses the selected ticket-manager `ADAPTER`.
- Review `development_plan.md` before generating downstream artifacts.
- On Windows, run Bats suites from the repo root with `bats.cmd`, not WSL.
- Do not start verification with giant combined Bats suites on Windows. They often exceed tool timeouts and waste time without producing a useful failing assertion. Prefer the smallest relevant `tests/unit/<file>.bats`, then one exact `--filter` if needed, and use direct Git Bash CLI smoke checks for the command paths you changed. If a broad suite times out, stop it, check for leftover `bash.exe` processes, and switch to focused verification instead of retrying the same large command.
- If Git Bash/MSYS fails before startup with `Win32 error 5`, `CreateFileMapping`, or `couldn't create signal pipe`, treat it as sandbox/process isolation first. Confirm with:

  ```powershell
  & 'C:\Program Files\Git\bin\bash.exe' -lc "echo bash-ok"
  ```

## Not Part Of The Current Contract

- `feasibility`
- `disciplines`
- `tickets`
- `status`
- `config --set`
- `config.toml`
- `release.sh`
