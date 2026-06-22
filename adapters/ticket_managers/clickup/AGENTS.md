# lumber-hack ClickUp Adapter

Status: scaffold. `adapter.sh` validates lumber-hack adapter requests and fails
as `not_implemented`; it does not call ClickUp today. Use this guide as the
implementation contract for a future coding-agent-owned adapter operation.

## Role

Create ClickUp tasks from canonical lumber-hack tickets. Do not edit
`.lumber-hack/` run artifacts, regenerate tickets, or infer a new ticket schema.
Preserve the request ticket order and include the original lumber-hack ticket id
in each task description or custom field.

## Required config

Read adapter settings from `adapters/ticket_managers/clickup/config.env` or the
project override copied from it. Treat values as inert `KEY=value` data. Do not
print secrets.

- `CLICKUP_API_TOKEN` - personal token or OAuth token
- `CLICKUP_LIST_ID` - target List id for created tasks
- optional `CLICKUP_TEAM_ID` - workspace id, needed for custom task ids
- optional status, priority, size, tag, and custom-field mappings

ClickUp personal tokens are sent directly in the Authorization header:

```bash
curl -fsS \
  -H "Authorization: $CLICKUP_API_TOKEN" \
  -H "Content-Type: application/json" \
  "https://api.clickup.com/api/v2/list/$CLICKUP_LIST_ID/task"
```

## Input format

`adapter.sh` receives:

- `import_tickets` with a `tickets` array
- `add_ticket` with one `ticket` object

Each ticket is the canonical lumber-hack ticket shape: `id`, `title`,
`description`, `size`, `priority`, `disciplines`, and `dependencies`.

## Task creation

Create each task with `POST /api/v2/list/{list_id}/task`.

Minimum body shape:

```json
{
  "name": "Ticket title",
  "markdown_content": "Description plus imported metadata",
  "tags": ["lumber-hack"],
  "priority": 2,
  "time_estimate": 480000
}
```

Notes:

- Prefer `markdown_content` over `description` so multiline descriptions retain
  formatting.
- ClickUp `priority` is numeric: `1` urgent, `2` high, `3` normal, `4` low.
- ClickUp `time_estimate` is milliseconds. If size maps are stored in minutes,
  multiply by `60000` before sending.
- If `CLICKUP_SIZE_CUSTOM_FIELD_ID` is configured, use the custom field instead
  of overloading `time_estimate`.
- If `CLICKUP_SOURCE_ID_CUSTOM_FIELD_ID` is configured, store the original
  lumber-hack id there; otherwise include it in `markdown_content`.
- Required Custom Fields are ignored by default by ClickUp create-task requests;
  set `CLICKUP_CHECK_REQUIRED_CUSTOM_FIELDS=true` only when the target list is
  configured and the adapter supplies all required custom fields.

## Dependency handling

Do not reorder tickets to satisfy dependencies. First create tasks in request
order and record a map from original lumber-hack id to ClickUp task id. After all
tasks exist, create dependencies only if the target workspace supports the
dependency endpoint and the dependency map is complete. If dependency creation is
not implemented, leave dependency references in `markdown_content` and report
that native ClickUp dependencies were not created.

## Error handling

- Missing config: fail before creating tasks.
- Authentication or list access failure: stop and report.
- Unknown status, custom field, or required custom field failure: stop and ask
  for corrected config.
- Partial import: return created items and the failure that stopped import.

## Output summary

On success, return JSON with `ok`, `status`, `imported_count` or
`created_count`, `items`, and `error:null`. Each item should include the original
lumber-hack id, ClickUp task id, and task URL when available.

On failure, return `ok:false` with an actionable `error`.

## References

- ClickUp authentication: https://developer.clickup.com/docs/authentication
- ClickUp Create task: https://developer.clickup.com/reference/createtask
- ClickUp Get tasks: https://developer.clickup.com/reference/gettasks
- ClickUp Update task: https://developer.clickup.com/reference/updatetask
