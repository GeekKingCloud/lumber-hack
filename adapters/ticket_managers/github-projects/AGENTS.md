# lumber-hack GitHub Projects Adapter

> **Status: outline** — `adapter.sh` validates lumber-hack adapter requests and fails as `not_implemented` until the GitHub Projects behavior is built.

You will create GitHub Issues and add them to a GitHub Project using the `gh` CLI.

## Required config (`adapters/ticket_managers/github-projects/config.env`)

- `GITHUB_TOKEN` — Personal access token with `repo` and `project` scopes
- `GITHUB_OWNER` — Org or username
- `GITHUB_REPO` — Repository name
- `GITHUB_PROJECT_NUMBER` — Project board number

## Prerequisites

- `gh` CLI installed and authenticated: `gh auth login`
- Labels for priority and size exist in the repo (see `config.env` for names)

## Suggested approach

1. For each ticket, create a GitHub Issue:
   ```bash
   gh issue create \
     --title "Set up CI pipeline" \
     --body "Description...\n\n## Acceptance criteria\n..." \
     --label "priority: high,size: M,discipline: DevOps" \
     --repo "$GITHUB_OWNER/$GITHUB_REPO"
   ```

2. Add each created issue to the project board:
   ```bash
   gh project item-add "$GITHUB_PROJECT_NUMBER" \
     --owner "$GITHUB_OWNER" \
     --url "<issue_url>"
   ```

3. Resolve dependencies using issue references in the body (`Blocks #123`, `Blocked by #124`)

## API reference

- `gh issue create --help`
- `gh project --help`
- GitHub Projects API: https://docs.github.com/en/issues/planning-and-tracking-with-projects

## Adapter request shape

`adapter.sh` accepts `import_tickets` with a `tickets` array or `add_ticket`
with a single `ticket` object. Every request also includes `project_root`,
`run_id`, `run_dir`, and `output_path`.
