# lumber-hack Test Suite Assessment

Date: 2026-06-20

## Scope

This assessment covers the release-facing test surface in `tests/unit/`, `.github/workflows/test.yml`, `tests/README.md`, package launcher coverage, and the new assessment research-loop behavior.

## Current Release Confidence

The suite is release-useful. It is not just line coverage: most files own a public command, shared helper contract, adapter boundary, or generated artifact contract. The CI workflow also adds the release checks that are too slow or environment-sensitive for every local Bats run: package tarball inspection, real npm/Bun global installs, supported command-name smoke checks, and OS smoke on Linux, macOS, and Windows.

## High-Value Coverage To Keep

- Public command files under `tests/unit/` should stay. The CLI has a large command surface and the one-file-per-command pattern makes regressions easier to localize.
- `tests/unit/cli_flags.bats` is broad, but it protects the public flag contract that users and agents rely on. Keep it unless it is split into smaller files later.
- `tests/unit/public_config_boundaries.bats` should stay because hidden ambient env controls are a recurring release risk.
- Adapter boundary and registry tests should stay because `apply`, `scan`, `realign`, and `check --fix` depend on tool dispatch rather than only shell-local logic.
- CI package and OS smoke jobs should stay. They prove installable behavior that local unit tests intentionally avoid.

## Brittle Or Low-Value Areas

No current unit file is obviously disposable. The main brittleness is operational: broad Bats runs on Windows/Git Bash can time out or fail before startup, so release verification should use focused Bats files and CI shard results rather than repeatedly rerunning one giant local suite.

The only file I would consider restructuring later is `tests/unit/cli_flags.bats`, because it verifies many commands in one test context. That coverage is important, so the right trim is a split into smaller focused tests, not deletion.

## Added Release-Focused Regressions

- `tests/unit/assess.bats` now pins the failure path for invalid named-reference research output. This matters because the assessment loop now depends on research before asking the user follow-up questions.
- `tests/unit/package.bats` now pins the Node package launcher error message when Bash cannot be launched. This matters for npm/Bun installs, especially Windows users.

## Release Gate Recommendation

For local release signoff, prefer:

```bash
bats.cmd --print-output-on-failure tests/unit/package.bats
bats.cmd --print-output-on-failure tests/unit/assess.bats
bats.cmd --print-output-on-failure tests/unit/run.bats
bats.cmd --print-output-on-failure tests/unit/lumber-hack.bats
git diff --check
```

Treat full-suite confidence as the combination of focused local evidence plus the GitHub Actions shard, package-smoke, and OS-smoke jobs. Do not block release only because a single local broad Bats command times out in the Windows shell environment; block release on a reproducible failing assertion, package smoke failure, or missing CI shard coverage.
