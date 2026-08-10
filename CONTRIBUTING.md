# Contributing To lumber-hack

lumber-hack is a shell-based local planning CLI. Changes should stay focused,
portable, and easy to verify.

## Development Setup

Requirements:

- Bash 4.3 or newer
- jq
- git
- Bats for the test suite
- Node.js, npm, and Bun for package smoke tests

From the repo root:

```bash
bash lumber-hack.sh help
bash bin/lumberhack help
```

On Windows, use Git Bash for shell commands and `bats.cmd` for tests. On macOS,
install modern Bash with Homebrew and ensure it appears before `/bin` in `PATH`.

## Before You Change Code

Read:

- `README.md` for the user-facing contract
- `docs/operandi/style.md` for coding and formatting conventions
- `AGENTS.md` for automation, adapter, and workflow behavior
- `tests/README.md` for test structure

Treat these files as part of the same public surface when changing CLI behavior:

- `lumber-hack.sh`
- `bin/lumberhack`
- `bin/lumber`
- `bin/lh`
- `bin/lumber-hack`
- `bin/lumberhack.js`
- `VERSION`
- `package.json`
- `README.md`
- `AGENTS.md`
- `docs/operandi/style.md`
- `tests/README.md`

## Coding Standards

Follow the existing shell style:

- Use `set -euo pipefail`
- Quote shell expansions unless word splitting is intentional
- Keep human output ASCII-framed and column-aligned
- Keep machine-readable output behind command-local `--json|-j`
- Keep project config parsing inert; do not source project-owned config files
- Keep file operations scoped to `.lumber-hack/` unless the script is an installer or updater
- Keep adapter-specific behavior inside adapter folders

## Tests

Run the smallest relevant test first:

```bash
bats tests/unit/<file>.bats
```

On Windows:

```powershell
bats.cmd --print-output-on-failure tests/unit/<file>.bats
```

For release-facing package work, include:

```powershell
bats.cmd --print-output-on-failure tests/unit/package.bats
```

If Windows Git Bash or MSYS fails before a test starts, verify the smallest raw
Git Bash command before treating it as a lumber-hack failure.

## Documentation

Update docs in the same change when behavior changes.

- User-facing CLI behavior belongs in `README.md`
- Agent/automation behavior belongs in `AGENTS.md`
- Contributor conventions belong in `docs/operandi/style.md`
- Test layout and verification notes belong in `tests/README.md`
- Release-visible behavior belongs in `CHANGELOG.md`

## Pull Requests

Submit pull requests against the `dev` branch.

A good PR should include:

- A clear description of the behavior changed
- Focused tests for the change
- Updated docs when the public surface changed
- Notes for any Windows-specific behavior or verification limits
