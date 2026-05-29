# lumber-hack Jira Adapter

> **Status: outline** — `adapter.sh` validates lumber-hack adapter requests and fails as `not_implemented` until the Jira API behavior is built.

You will create issues in Jira using the Jira REST API v3.

## Required config (`adapters/ticket_managers/jira/config.env`)

- `JIRA_URL` — e.g. `https://yourorg.atlassian.net`
- `JIRA_EMAIL` — Atlassian account email
- `JIRA_API_TOKEN` — API token from https://id.atlassian.com
- `JIRA_PROJECT_KEY` — project key (e.g. `ENG`)

## Authentication

All requests use HTTP Basic auth: `email:api_token` base64-encoded.

```bash
AUTH=$(printf '%s:%s' "$JIRA_EMAIL" "$JIRA_API_TOKEN" | base64)
curl -H "Authorization: Basic $AUTH" -H "Content-Type: application/json" ...
```

## Suggested approach

1. For each discipline, create a Jira Epic: `POST /rest/api/3/issue` with `issuetype: Epic`
2. For each ticket in the discipline, create a Story/Task linked to its Epic
3. Map fields: `size` -> story points custom field, `priority` -> Jira priority name
4. After all issues exist, link dependencies via `POST /rest/api/3/issueLink`

## API reference

- Create issue: `POST /rest/api/3/issue`
- Get fields: `GET /rest/api/3/field`
- Link issues: `POST /rest/api/3/issueLink`
- Docs: https://developer.atlassian.com/cloud/jira/platform/rest/v3/

## Adapter request shape

`adapter.sh` accepts `import_tickets` with a `tickets` array or `add_ticket`
with a single `ticket` object. Every request also includes `project_root`,
`run_id`, `run_dir`, and `output_path`.
