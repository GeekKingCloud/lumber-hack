# lumber-hack Agent Guide

**For AI assistants:** See [STYLE.md](STYLE.md) for command patterns and project conventions.

This guide is for AI assistants using the shipped `lumberhack` CLI on the current `dev` branch.

Installer behavior:

- `install.sh` installs lumber-hack into `~/lumber-hack`.
- Installed command names are `lumberhack`, `lumber`, `lh`, and `lumber-hack`.
- npm and Bun package installs expose the same command names directly; users should run `lumberhack init`, not `npm lumberhack init` or another package-manager-prefixed command.
- On Windows/Git Bash, the installer also writes `lumberhack.cmd`, `lumber.cmd`, `lh.cmd`, and `lumber-hack.cmd`.
- lumber-hack requires Bash 4.3 or newer. On macOS, do not rely on the stock `/bin/bash`; install modern Bash with Homebrew and put it before `/bin` in `PATH`, or set `LUMBERHACK_BASH` for package launchers.
- `lumberhack update` uses `git pull --ff-only` for git-based installs. If the install is package-managed, it prints npm/Bun update guidance and still syncs project files. If the install is not a git checkout, it prints the manual reinstall command and does not execute a remote installer fallback.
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
- `resume`
- `check`
- `cancel`
- `clean`
- `version`

`ticket` is the canonical ticket-generation command.
Use canonical command names in automation and agent instructions. The full
human-facing alias inventory lives in `README.md`.

There is no separate agent-only command set such as `feasibility`, `disciplines`, `tickets`, `status`, or `config`.

## Intended User Path

`run` is the intended fresh-start happy path. Coding agents should default to `lumberhack run` when the user wants a new full workflow, then use `resume` to resume interrupted or failed work, `check` to inspect or repair run state, `cancel` to stop mistaken or stuck live work, and `clean` to archive old runs. The stage commands are advanced entrypoints for recovery, debugging, reruns, or deliberate manual control; they expect their upstream artifacts to already exist and should fail clearly when prerequisites are missing.

### Main Commands

| Command | When to use it | Requires | Result |
|---|---|---|---|
| `run` | Start the guided workflow with a fresh run id | Current project folder and a concept, or interactive answers | Scans, assesses, plans, generates, reviews, and applies tickets |
| `resume` | Resume after an interrupted or failed workflow | Existing run artifacts | Corruption preflight, optional check-fix repair, then pipeline resume |
| `check` | Inspect latest/current run state or ask for repair guidance | Existing run artifacts | Numbered report and optional `--fix` attempt |
| `cancel` | Stop an active or mistaken run | Active process or lock records | Stops registered work and clears stale runtime records |
| `clean` | Archive old run directories | Inactive run records; `--dangerous` outside a TTY | Moves selected runs under `aborted-runs` without adapter or ticket mutation |

### Advanced Stage Commands

| Command | When to use it | Requires | Result |
|---|---|---|---|
| `scan` | Refresh or inspect current-state context directly | Local project and optional local `--from` sources | `project_context.md`, `scan_metadata.json`, `project-context/` |
| `assess` | Re-run or continue the future-state interview directly | `project_context.md`, concept/answers/sources | `development_plan.md`, `delivery-target.json`, `spec/` |
| `delegate` | Regenerate discipline briefs from settled context | Scan output and validated assessment | `disciplines.json` |
| `slice` | Break discipline briefs into ordered slices | `disciplines.json` | `slices.json`, slice flags |
| `ticket` | Convert slices into provisional tickets | `slices.json` | `unapproved_tickets.json`, ticket flags |
| `realign` | Review and approve the queue before import | Provisional tickets | `tickets.json`, realign flags |
| `apply` | Import approved tickets through the configured adapter | `tickets.json`, adapter config | Adapter-side tickets and apply history |

## CLI Contract

- `--quiet|-q` is the only global dispatcher flag.
- `--json` is command-local and belongs after JSON-capable workflow commands, for example `lumberhack scan --json`.
- Leading `lumberhack --json scan` is not supported.
- `-j` is not supported anywhere.
- `lumberhack check [ID|latest] [--fix] [--json] [--quiet|-q]` defaults to the latest active run when no selector is provided. Without `--fix`, it only writes a numbered coding-agent report under the selected run. With `--fix`, it may make changes while attempting the report's recommended repair.
- `lumberhack resume [ID|latest] [--fix|--no-fix] [--skip stages] [--scan-from PATH] [--assess-from PATH] [--assume] [--json] [--quiet|-q]` defaults to the latest run, runs the same recorded-work cancellation preflight as `cancel`, auto-runs `check --fix` only for clear invalid metadata/JSON corruption, and then resumes the selected run. `lumberhack redouble` and `lumberhack unpause` are aliases for the same command.
- `lumberhack run` is the primary guided command. In an interactive terminal, it asks for existing project/source material before the concept. Enter `.` to scan the current folder, enter another path, describe nearby source material for the coding agent to resolve, or leave it blank for a greenfield project with no existing codebase. When scan context is available, it offers additional current-state sources; after the concept, it offers optional future-state/design sources and then walks assessment questions one at a time. Press Enter to accept a recommended default, or type `skip` to save an explicit skipped state for that question.
- `lumberhack run --scan-from PATH` passes local current-state source material to `scan --from`; repeat for multiple paths.
- `lumberhack run --assess-from PATH` passes local future-state source material to `assess --from`; repeat for multiple paths.
- `--scan-from` is invalid when `run` skips or resumes past scan. `--assess-from` is invalid when `run` skips assess.
- Non-JSON lifecycle commands reject `--json`.
- Hidden lumber-hack env knobs are not supported. Do not rely on `LH_*`, `LUMBERHACK_RUN_ID`, `LUMBERHACK_DEP_*`, or similar ambient env values to change behavior.
- Configurable lumber-hack behavior belongs in `.lumber-hack/config.env`.
- Project-scoped workflow commands acquire `.lumber-hack/.lock/command/owner` as runtime state. Do not make this a config option or add a bypass flag.
- `cancel` is project-scoped and does not acquire the normal command lock. It stops live processes recorded under `.lumber-hack/runtime/processes/`, the project command lock owner, and active run lock owners, then clears stale runtime records. It does not mutate ticket queues or archive runs. Treat it as the manual emergency stop; normal interrupted-run recovery should use `resume`, which performs this preflight automatically.
- `cancel` also clears an abandoned ownerless project-lock reservation after a short race-safe grace period; ordinary commands continue to fail closed on ownerless reservations.
- `clean|mulch|sweep` archives default non-completed candidates under `.lumber-hack/aborted-runs/<id>-<UTC>/run`. `--completed` expands the candidate set; `--keep` accepts repeated, comma-separated, and space-separated numeric selectors or `latest`; and non-TTY use requires `--dangerous`. It performs read-only live-work preflight and per-move rechecks, never invokes adapters or changes tickets, and sends live-work users to `cancel`.
- lumber-hack-launched coding agents must read every applicable project-owned `AGENTS.md`, including nested files and pointer/shared instruction files, before doing task work.

## Recommended Flow

```bash
lumberhack init
lumberhack run
lumberhack resume
lumberhack check
lumberhack cancel --json
lumberhack clean
```

`scan` inspects current-state context only and writes `project_context.md`, `scan_metadata.json`, and the `project-context/` bundle. It requires the configured coding agent; if the coding agent is unavailable or fails, `scan` fails.

`scan --from PATH` and `scan --form PATH` accept files or folders as explicit current-state source material. Repeat the flag for multiple sources; no variadic `--from A B C` form exists. Re-running `scan --from PATH` updates the latest run by default so new current-state material is merged into the existing project context rather than replacing unrelated useful context. Source references are copied under `project-context/references/` and summarized in `project-context/references.json`. Future-state concept, design targets, and product requirements still belong to `assess`.

`run` creates the next fresh run id after the highest active run or `.lumber-hack/aborted-runs/<id>-.../` archive. Passing `latest` or a numeric run id to `run` is rejected with `resume` guidance.

`assess` owns the future-state concept and writes `development_plan.md`, `delivery-target.json`, plus a future-state support bundle under `spec/`. Before each interview generation or validation round, it asks the configured coding-agent adapter to prepare bounded research context for named external references in the concept or current plan, such as specific products, games, apps, events, APIs, libraries, standards, or domain terms. The assessment coding-agent task uses that research during the same round so follow-up questions can depend on what was just learned. It asks high-leverage planning questions until the assessment validates or reaches the configured `LUMBERHACK_ASSESS_MAX_ROUNDS` interview budget. Every question includes a recommended default; interactive users can press Enter to accept that default. Budget-reached assessments are not ready for downstream delegation.

`resume` must first run the recorded-work cancellation preflight, then resume unanswered assessment questions as part of the normal run flow. If a partial `answers.json` exists, apply those answers first, then prompt for the remaining questions in an interactive terminal or fail clearly before validation in non-interactive mode. Answered and skipped question state is durable in `development_plan.md`; do not replay resolved questions or require users to hand-edit JSON when a terminal answer loop is available.

`delivery-target.json` is the validated platform/runtime boundary artifact. It must be present and valid before `delegate`, `slice`, `ticket`, `realign`, or `apply` can proceed. Keep it LumberHack-owned and generic: product type, target platforms/runtimes, execution model, primary toolchain, required tools, proof environment, first runnable workflow, deployment target, explicit non-goals, assumptions, and open questions. Do not encode sibling-tool state or require another Autodev tool to consume it.

`assess --from PATH` and `assess --form PATH` accept files or folders as explicit future-state source material. Repeat the flag for multiple sources; no variadic `--from A B C` form exists. Interactive `run` may accept natural-language source hints and ask the configured coding agent to resolve them against the working tree; unresolved hints should warn and continue rather than abort. Source material is summarized by the configured coding agent into `spec/source_context.md` before the assessment coding-agent task runs. Inspectable references are copied under `spec/references/` and summarized in `spec/references.json`. Current-state repository context still belongs to `scan`.

`delegate`, `slice`, and `ticket` consume `project_context.md`, `development_plan.md`, and generated support context.

`ticket` instructs the agent to prefer one primary owner for each expensive proof surface across the complete slice plan while preserving narrow ticket-local verification, cheap regression reruns, and justified re-proof. `realign` performs only minimal ticket repairs, attempting queue-wide consolidation of redundant expensive proof or flagging unresolved overlap, plus a single timing-size correction from the draft estimate bounded to one tier and capped at `L`. Serious unresolved concerns are written to `realign-flags.json` and `realign-flags.md` and printed as warnings.

`apply` uses only `ADAPTER` from `.lumber-hack/config.env`.

## Full Pipeline

```bash
lumberhack run "Build a CLI password manager"
lumberhack resume latest --json
lumberhack run --skip scan,assess delegate --json "Use existing scan and assessment artifacts"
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

`execution_memory.md` is generated support context. lumber-hack refreshes it from settled run artifacts so later prompts get compact decisions, delivery target, queue rationale, proof obligations, non-goals, timing risks, and verification expectations. Do not treat it as user-authored source of truth.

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

## Operational Tips

- Prefer `--json` when another tool or agent needs structured output.
- Put `--json` after the command that supports it.
- Keep normal human output concise. Use `VERBOSE_OUTPUT=true` only for debug-level pipeline attempt logs, adapter detail, and per-slice or per-ticket loop chatter.
- Use `resume <id|latest>` when recovering from an interrupted or failed run and you want corruption preflight first. `run` always starts a fresh pipeline run. Stage commands still use `--run <id|latest>`.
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
