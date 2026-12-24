# Lumberhack Agent Context

This file preserves the project-specific agent contract that previously lived in the root AGENTS.md. The root AGENTS.md is now a compact index; load this file for product boundaries, workflow rules, command expectations, and project-specific operating constraints.

---

# lumber-hack Agent Guide

See [docs/operandi/style.md](docs/operandi/style.md) for contributor conventions. This file defines how coding agents should use the shipped `lumberhack` CLI.

## Intended Path

Use `lumberhack run` for every fresh workflow. A fresh run always executes the full pipeline. Do not invoke internal stage scripts directly and do not construct stage-skipping recovery commands.

Use the lifecycle commands according to run state:

| Command  | Use it for                                                    |
|----------|---------------------------------------------------------------|
| `run`    | Start a fresh full planning and execution workflow            |
| `resume` | Continue an interrupted or incomplete pipeline                |
| `retry`  | Create a new run from the validated lineage of an earlier run |
| `clean`  | Archive inactive run directories                              |
| `check`  | Inspect run state and optionally attempt a recommended repair |
| `cancel` | Stop live work recorded for the current project               |

Use canonical command names in automation. The human-facing alias inventory lives in `README.md`.

## Setup

- `install.sh` installs lumber-hack into `~/lumber-hack`.
- Installed names are `lumberhack`, `lumber`, `lh`, and `lumber-hack`.
- npm and Bun install the package as `lumber-hak` because npm rejects the intended `lumber-hack` package name. Do not rename the product, repo, state directory, or command aliases to match the npm workaround.
- npm and Bun installs expose those names directly; run `lumberhack init`, not a package-manager-prefixed form.
- lumber-hack requires Bash 4.3 or newer. On Windows use Git Bash. On macOS install modern Bash with Homebrew.
- `lumberhack update` uses `git pull --ff-only` for git installs. Package-managed installs print package-manager update guidance and still sync project files.
- Do not add repo-source overrides or project-local launcher paths.
- Keep disposable agent captures outside `.lumber-hack/`, generated runtime folders, and worker worktrees.

## CLI Contract

- `--quiet|-q` is the only global dispatcher flag.
- `--json|-j` is command-local and follows JSON-capable workflow commands.
- Leading `lumberhack --json COMMAND` and `lumberhack -j COMMAND` are unsupported.
- `lumberhack run` starts a fresh full pipeline and never selects an existing run.
- `lumberhack run [--scan SOURCE...] [--spec SOURCE...] [--assume] [--json|-j] [--quiet|-q] [CONCEPT]` accepts repeatable current-state and future-state source inputs.
- `lumberhack resume [ID|latest] [--json|-j] [--quiet|-q]` resumes an existing pipeline with the exact concept, source inputs, and assumption mode recorded at run start.
- `lumberhack retry [ID|latest] [--json|-j] [--quiet|-q]` allocates a new monotonic run, copies the immutable invocation and only validated planning lineage, and continues at the first incomplete point.
- `lumberhack check [ID|latest] [--fix] [--json|-j] [--quiet|-q]` defaults to the latest active run. Deterministic diagnosis is always available; without `--fix` it is report-only.
- `clean` archives inactive runs and never invokes adapters, stops processes, or changes tickets.
- `cancel` stops only registered project work and clears stale runtime records. It does not archive runs or change ticket state.
- Hidden lumber-hack environment controls are unsupported. Behavior belongs in explicit CLI arguments or `.lumber-hack/config.env`.
- State-changing project commands, including `check --fix`, acquire `.lumber-hack/.lock/command/owner`; report-only `check` does not take that lifecycle lock or mutate pipeline state, but it does create local numbered reports beneath the selected run. Do not add a bypass flag.
- Adapter identifiers are lowercase simple slugs. Resolve each adapter as one canonical, link-free immediate child of its adapter root and require regular non-link runner, guide, and config files before reading or execution.
- Apply success requires the exact imported status and an integer imported count equal to the validated ticket count across request, output, receipt, metadata, and inherited retry evidence. Partial or identity-mismatched results remain incomplete.
- `cancel` validates link-free contained runtime registries, stable process identity, and record generations before signaling or deleting. Internal project-lock reentry requires verified ancestry plus the owning lifecycle command's handoff token; process-group membership is never authorization.
- Human terminal output strips ANSI, OSC, C0, C1, and carriage-return controls from artifact text. JSON and local forensic evidence retain the original bytes.
- lumber-hack-launched coding agents must read every applicable project-owned `AGENTS.md`, including nested and pointer/shared instruction files, before task work.

## Operational Flow

```bash
lumberhack init
lumberhack run
lumberhack check
lumberhack resume
lumberhack retry
lumberhack cancel
lumberhack clean
```

`run` asks for current-state source material, the product concept, optional future-state material, and unresolved assessment decisions. Entering `skip` for an assessment question records a deliberate unanswered state; it does not skip a pipeline stage.

`resume` is the normal recovery path for incomplete planning or orchestration. It clears stale records but refuses live work without signalling it, reuses `invocation.json` without semantic overrides, deterministically reconstructs bounded lifecycle metadata when safe, and resumes unresolved assessment questions or failed semantic stages before continuing. Missing or malformed invocation metadata is not reconstructable and must fail before stale cleanup or repair. Explicit deterministic metadata repair remains `check --fix`.

`retry` is the immutable-lineage recovery path. It leaves the selected source run untouched, rejects live or ambiguous apply state, copies `invocation.json` exactly, and starts a separate run from the validated contiguous prefix. It must not accept concept, source, or assumption overrides.

`check` writes numbered deterministic reports beneath the selected run and treats coding-agent narration as optional. Every issue carries plain diagnosis, remaining work, repair guidance, a reusable agent prompt, an exact next command, and an auto-fixability decision. `check --fix` diagnoses before locking, returns structured contention for unrelated live work, and can correct stale lifecycle fields in an intact `meta.json` with a matching invocation digest from the validated contiguous artifact prefix without rerunning completed stages. Every non-mutating fix outcome uses `method: null` and `changed_paths: []`. It never launches a broad mutation agent or repairs ticket/stage semantics. Optional narration receives only a strict untrusted redacted projection with relative artifact paths; leave `CODING_AGENT` blank for deterministic no-agent mode. Run, artifact, and report paths must be link-free and remain inside the selected run. Ambiguous or partial apply effects always fail closed.

## Internal Pipeline Contract

The pipeline implementation remains split across `scan.sh`, `assess.sh`, `delegate.sh`, `slice.sh`, `ticket.sh`, `realign.sh`, and `apply.sh`. These scripts are internal orchestration units, not public commands or aliases. Their parser flags and artifact prerequisites exist for pipeline coordination and tests only.

The internal stages preserve these ownership boundaries:

- Current-state repository context is distinct from future-state product intent.
- A validated `delivery-target.json` is required before downstream queue planning.
- `development_plan.md` is the canonical assessment artifact.
- Slice candidates remain provisional in one atomically published `slice-candidate-state.json` bundle until the internal global linker binds its semantic inputs and publishes a versioned `slice-graph.json`; canonical `slices.json` then carries stable run-scoped slice identities, direct artifact prerequisites, and explicit acceptance scope.
- Slice dependencies describe required artifacts or behavior, not queue order. Implementation tickets keep owned local/component proof; optional acceptance slices own distinct integrated proof and fan in from the maximal prerequisite frontier.
- `tickets.json` is the approved queue; provisional and review artifacts remain inspectable.
- Adapter write readiness is enforced at the internal apply boundary.
- Core artifacts stay adapter-neutral and must not encode sibling-tool runtime state.

## Project State

Each run lives under `.lumber-hack/runs/<id>/`. Important durable artifacts include `meta.json`, immutable `invocation.json`, `project_context.md`, `development_plan.md`, `delivery-target.json`, `execution_memory.md`, the atomic slice-candidate bundle, the linked slice graph, deterministic ticket sources, Realign amendments, the approved ticket queue, execution records, and numbered check reports.

`execution_memory.md` is generated support context. Treat project-owned source and settled run artifacts as authoritative.

## Config

`.lumber-hack/config.env` owns public project configuration. `ADAPTER` selects the ticket-manager adapter and `CODING_AGENT` selects the coding-agent adapter. Runtime defaults are defined in `funcs/config_vars.sh`; project config is parsed as inert key/value input and must never be sourced.

Normal output should remain concise. Use `VERBOSE_OUTPUT=true` only for diagnostic pipeline and execution detail.

## Verification

- Run static checks plus the smallest test file or exact `--filter` that directly covers the behavior changed.
- Do not run unrelated test files or the full local suite by default. GitHub Actions owns full-suite coverage.
- Broaden local coverage only when a focused failure indicates wider impact, shared test infrastructure changed, or a release check was explicitly requested.
- Never ignore a focused failure. Fix it and rerun the same focused check before committing.
- Run Bats from the repository root.
- On Windows use `bats.cmd` and native Git Bash, not WSL.
- For public-surface changes, verify dispatcher routing, removed-command rejection, package contents, and help output together.
- If Git Bash fails before startup with `Win32 error 5`, `CreateFileMapping`, or signal-pipe errors, treat it as process isolation first and report the blocked check accurately.

## Not Public Commands

The internal stage names and their former aliases are intentionally rejected by `lumberhack`. There is no separate agent-only command surface such as `feasibility`, `disciplines`, `tickets`, `status`, or `config --set`.

