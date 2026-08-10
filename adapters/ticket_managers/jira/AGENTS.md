# lumber-hack Jira Adapter

Status: scaffold. `adapter.sh` validates lumber-hack adapter requests and fails
as `not_implemented`; it does not call Jira today. Use this guide as the
implementation contract for a future coding-agent-owned adapter operation.

## Role

Create Jira issues from canonical lumber-hack tickets. Do not edit
`.lumber-hack/` run artifacts, regenerate tickets, or infer a new ticket schema.
Preserve the request ticket order and include the original lumber-hack ticket id
in each Jira issue description or label.

## Required config

Read adapter settings from `adapters/ticket_managers/jira/config.env` or the
project override copied from it. Treat values as inert `KEY=value` data. Do not
print secrets.

- `JIRA_URL` - Jira Cloud site, for example `https://yourorg.atlassian.net`
- `JIRA_EMAIL` - Atlassian account email
- `JIRA_API_TOKEN` - Atlassian API token
- `JIRA_PROJECT_KEY` - project key, for example `ENG`
- `JIRA_ISSUE_TYPE` - default issue type for imported tickets
- optional custom field ids for story points, epic parent/links, and source ids
- optional priority and size mappings

Jira Cloud Basic auth uses the base64 value of `email:api_token` in the
Authorization header.
Never print `JIRA_API_TOKEN`, the `email:api_token` pair, the base64 auth value,
or the full `Authorization` header. Adapter operation prompts and logs are
durable run artifacts.

```bash
auth="$(printf '%s:%s' "$JIRA_EMAIL" "$JIRA_API_TOKEN" | base64 | tr -d '\n')"
curl -fsS \
  -H "Authorization: Basic $auth" \
  -H "Accept: application/json" \
  -H "Content-Type: application/json" \
  "$JIRA_URL/rest/api/3/myself"
```

## Input format

`adapter.sh` receives:

- `import_tickets` with a `tickets` array
- `add_ticket` with one `ticket` object

Each ticket is the canonical lumber-hack ticket shape: `id`, `title`,
`description`, `size`, `priority`, `disciplines`, and `dependencies`.

## Issue creation

Create each issue with `POST /rest/api/3/issue`. Jira issue fields must match
the project and issue-type create screen. Use metadata endpoints when a field is
unclear; do not guess custom field ids.

Jira Cloud descriptions use Atlassian Document Format, not raw Markdown strings.
Convert the lumber-hack description into an ADF document before sending it.

Minimum body shape:

```json
{
  "fields": {
    "project": { "key": "ENG" },
    "issuetype": { "name": "Story" },
    "summary": "Ticket title",
    "description": {
      "type": "doc",
      "version": 1,
      "content": [
        {
          "type": "paragraph",
          "content": [
            { "type": "text", "text": "Description text" }
          ]
        }
      ]
    },
    "priority": { "name": "High" },
    "labels": ["lumber-hack"]
  }
}
```

Only include optional fields when the corresponding config key is set and the
field is available on the create screen. Story points and epic links are
site-specific custom fields; `JIRA_STORY_POINTS_FIELD` and epic-related fields
must be confirmed for the target Jira site before use.

## Dependency handling

Do not reorder tickets to satisfy dependencies. First create issues in the
request order and record a map from original lumber-hack id to Jira key. After
all issues exist, resolve `dependencies` by adding issue links if
`JIRA_DEPENDENCY_LINK_TYPE` is configured. If link type is unknown, leave
dependency references in the description and report that issue links were not
created.

## Error handling

- Missing config: fail before creating issues.
- Authentication failure or CAPTCHA denial: stop and report.
- Unknown issue type or custom field: stop and ask for corrected config.
- Partial import: return created items and the failure that stopped import.

## Output summary

On success, return JSON with `ok`, `status`, `imported_count` or
`created_count`, `items`, and `error:null`. Each item should include the original
lumber-hack id, Jira issue id, Jira key, and browser URL.

On failure, return `ok:false` with an actionable `error`.

## References

- Jira Cloud Basic auth: https://developer.atlassian.com/cloud/jira/platform/basic-auth-for-rest-apis/
- Jira Create issue: https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-issues/#api-rest-api-3-issue-post
- Jira Edit issue: https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-issues/#api-rest-api-3-issue-issueidorkey-put
- Jira Transition issue: https://developer.atlassian.com/cloud/jira/platform/rest/v3/api-group-issues/#api-rest-api-3-issue-issueidorkey-transitions-post
