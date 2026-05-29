# lumber-hack ClickUp Adapter

> **Status: outline** — `adapter.sh` validates lumber-hack adapter requests and fails as `not_implemented` until the ClickUp API behavior is built.

You will create tasks in ClickUp using the ClickUp REST API v2.

## Required config (`adapters/ticket_managers/clickup/config.env`)

- `CLICKUP_API_TOKEN` — Personal token from ClickUp Settings > Apps
- `CLICKUP_TEAM_ID` — Workspace ID
- `CLICKUP_LIST_ID` — Target list ID

## Authentication

All requests use the `Authorization` header with the personal token:

```bash
curl -H "Authorization: $CLICKUP_API_TOKEN" -H "Content-Type: application/json" ...
```

## Suggested approach

1. For each discipline, create a ClickUp task group/folder (optional)
2. For each ticket, create a task: `POST /api/v2/list/<list_id>/task`
3. Map fields: `priority` via `PRIORITY_MAP_*`, `size` via `SIZE_MAP_*` (time estimate)
4. Set `description` in the task body, and `acceptance_criteria` as a checklist
5. Link dependencies via `POST /api/v2/task/<task_id>/dependency`

## API reference

- Create task: `POST /api/v2/list/{list_id}/task`
- Add dependency: `POST /api/v2/task/{task_id}/dependency`
- Docs: https://clickup.com/api

## Adapter request shape

`adapter.sh` accepts `import_tickets` with a `tickets` array or `add_ticket`
with a single `ticket` object. Every request also includes `project_root`,
`run_id`, `run_dir`, and `output_path`.
