# Lumberhack Agent Guide

**For AI assistants:** See [STYLE.md](STYLE.md) for command patterns and project conventions.

This guide is for AI assistants using the shipped `lumberhack` CLI on the current `dev` branch.

Installer behavior:

- `install.sh` installs Lumberhack into `~/.lumberhack`.
- Installed command names are `lumberhack` and `lh`.
- On Windows/Git Bash, the installer also writes `lumberhack.cmd` and `lh.cmd`.
- Lumberhack requires Bash 4.3 or newer. On macOS, do not rely on the stock `/bin/bash`; install modern Bash with Homebrew and put it before `/bin` in `PATH`.
- Do not add repo-source overrides or project-local launcher paths.
- Do not create coding-agent-owned scratch or capture folders inside `.lumberhack/`, generated runtime folders, or worker worktrees. Put disposable captures under `$env:TEMP\codex\...` and durable scratch under `C:\Users\thete\.codex\scratch\...`.

Public command surface:

- `install`
- `uninstall`
- `init`
- `update`
- `scan`
- `assess`
- `delegate`
- `slice`
- `ticketer`
- `realign`
- `apply`
- `run`
- `check`
- `cancel`
- `version`

There is no separate agent-only command set such as `feasibility`, `disciplines`, `tickets`, `status`, or `config`.

## CLI Contract

- `--quiet|-q` is the only global dispatcher flag.
- `--json` is command-local and belongs after JSON-capable workflow commands, for example `lumberhack scan --json`.
- Leading `lumberhack --json scan` is not supported.
- `-j` is not supported anywhere.
- `lumberhack check [ID|latest] [--fix] [--json] [--quiet|-q]` defaults to the latest active run when no selector is provided. Without `--fix`, it only writes a numbered coding-agent report under the selected run. With `--fix`, it may make changes while attempting the report's recommended repair.
- Non-JSON lifecycle commands reject `--json`.
- Hidden Lumberhack env knobs are not supported. Do not rely on `LH_*`, `LUMBERHACK_RUN_ID`, `LUMBERHACK_DEP_*`, or similar ambient env values to change behavior.
- Configurable Lumberhack behavior belongs in `.lumberhack/config.env`.
- Project-scoped workflow commands acquire `.lumberhack/.lock/command/owner` as runtime state. Do not make this a config option or add a bypass flag.
- `cancel` is project-scoped and does not acquire the normal command lock. It stops live processes recorded under `.lumberhack/runtime/processes/`, the project command lock owner, and active run lock owners, then clears stale runtime records. It does not mutate ticket queues or archive runs.
- Lumberhack-launched coding agents must read every applicable project-owned `AGENTS.md`, including nested files and pointer/shared instruction files, before doing task work.

## Recommended Flow

```bash
lumberhack init
lumberhack scan
lumberhack assess "Build a SaaS CRM for small dental clinics"
lumberhack assess --answer
lumberhack delegate --json
lumberhack slice --json
lumberhack ticketer --json
lumberhack realign --json
lumberhack apply --json
```

`scan` inspects the current repo and writes canonical `project-context/analysis.md` plus derived `project-context/metadata.json`. It also mirrors those files to compatibility paths `project_context.md` and `scan_metadata.json`. `scan --from PATH` gives the configured coding agent an existing current-state context file or folder to distill into the same canonical shape in a fresh run. If `PATH` is a `project-context/` bundle, `analysis.md` is canonical source material and `metadata.json` is supporting derived context. `--form` is accepted as a typo alias. Both plain scan and `--from`/`--form` require the configured coding agent.

Without `--run`, `run` creates the next fresh run id after the highest active run or `.lumberhack/aborted-runs/<id>-.../` archive. `--run latest` selects only active runs under `.lumberhack/runs/`.

`assess` owns the future-state concept and writes `development_plan.md`. It asks all materially useful planning questions for the current iteration, includes a recommended default for each, records answers, and avoids questions that can be answered from the repo.

`delegate`, `slice`, and `ticketer` currently consume the compatibility `project_context.md`, `development_plan.md`, and generated support context. Treat `project-context/analysis.md` as the portable canonical source.

`realign` performs only minimal ticket repairs. Serious unresolved concerns are written to `realign-flags.json` and `realign-flags.md` and printed as warnings.

`apply` uses only `ADAPTER` from `.lumberhack/config.env`.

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
└── .lumberhack/
    ├── config.env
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

`execution_memory.md` is generated support context. Lumberhack refreshes it from settled run artifacts so later prompts get compact decisions, queue rationale, proof obligations, non-goals, timing risks, and verification expectations. Do not treat it as user-authored source of truth.

## Config

`.lumberhack/config.env` contains Lumberhack-specific configuration:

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

## Operational Tips

- Prefer `--json` when another tool or agent needs structured output.
- Put `--json` after the command that supports it.
- Use `--run <id|latest>` to target an existing run explicitly.
- Use `update --walk` from nested directories when you want to sync the nearest project root.
- Keep only one project-scoped Lumberhack command active per project. A second command should fail fast with the active pid, command, cwd, and start time.
- Edit `project-context/analysis.md` before `assess` when current-state notes or constraints matter, and mirror to `project_context.md` until downstream consumers move fully to the bundle.
- Make sure `CODING_AGENT` selects an available coding-agent adapter before running `scan`, `assess`, `delegate`, `slice`, `ticketer`, `realign`, `check --fix`, or full `run`; `apply` uses the selected ticket-manager `ADAPTER`.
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
