# lumber-hack GitHub Projects Adapter

Status: scaffold. `adapter.sh` validates lumber-hack adapter requests and fails
as `not_implemented`; it does not call GitHub today. Use this guide as the
implementation contract for a future coding-agent-owned adapter operation.

## Role

Create one GitHub Issue for each canonical lumber-hack ticket and optionally add
each issue to a GitHub Projects v2 project.

Do not edit `.lumber-hack/` run artifacts, regenerate tickets, or infer a new
ticket schema. Preserve the request ticket order and include the original
lumber-hack ticket id in the GitHub issue body.

## Required config

Read adapter settings from `adapters/ticket_managers/github-projects/config.env`
or the project override copied from it. Treat values as inert `KEY=value` data.
Do not print secrets.

- `GITHUB_TOKEN` - token used as `GH_TOKEN` or an Authorization bearer token
- `GITHUB_OWNER` - org or username that owns the issue repository
- `GITHUB_REPO` - repository name without owner
- `GITHUB_PROJECT_NUMBER` - Projects v2 project number when project import is enabled
- `GITHUB_PROJECT_OWNER` - project owner when different from `GITHUB_OWNER`
- `GITHUB_PROJECT_ID` - optional Projects v2 node id; avoids a lookup by number
- `GITHUB_ADD_TO_PROJECT` - `true` to add created issues to Projects v2
- label mappings for priority, size, discipline, and imported tickets

For issue creation, the token needs issue write access to the target repository.
For Projects v2, the token also needs project access. With `gh`, refresh project
authorization when needed:

```bash
gh auth refresh -s project
```

## Input format

`adapter.sh` receives:

- `import_tickets` with a `tickets` array
- `add_ticket` with one `ticket` object

Each ticket is the canonical lumber-hack ticket shape: `id`, `title`,
`description`, `size`, `priority`, `disciplines`, and `dependencies`.

## Issue creation

Use body files rather than shell-constructing multiline descriptions.

Body content should include:

- original lumber-hack id
- description
- acceptance criteria already embedded in the description
- size
- priority
- disciplines
- dependencies as original lumber-hack ids

Create issues through the REST API, directly or through `gh api`, so the response
contains `number`, `html_url`, and `node_id` for project insertion:

```bash
export GH_TOKEN="$GITHUB_TOKEN"
repo="${GITHUB_OWNER}/${GITHUB_REPO}"

issue_json="$(
  gh api "repos/${repo}/issues" \
    --method POST \
    --field title="$title" \
    --field body=@"$body_file" \
    --field labels[]="$IMPORT_LABEL" \
    --field labels[]="$priority_label" \
    --field labels[]="$size_label"
)"
issue_number="$(printf '%s\n' "$issue_json" | jq -r '.number')"
issue_url="$(printf '%s\n' "$issue_json" | jq -r '.html_url')"
issue_node_id="$(printf '%s\n' "$issue_json" | jq -r '.node_id')"
```

Only send labels that are non-empty and known to exist, unless the future
implementation explicitly creates labels first. GitHub silently dropping or
rejecting label-related fields should be treated as an adapter failure, not as a
successful import.

## Project insertion

If `GITHUB_ADD_TO_PROJECT=true`, add each issue after creation. GitHub Projects
v2 cannot add and update a project item in the same GraphQL call; add the item
first, then update status, size, or priority project fields in separate calls if
those field ids and option ids are configured.

When `GITHUB_PROJECT_ID` is missing, resolve it from owner and project number:

```bash
project_owner="${GITHUB_PROJECT_OWNER:-$GITHUB_OWNER}"
project_id="$(
  gh api graphql \
    -f owner="$project_owner" \
    -F number="$GITHUB_PROJECT_NUMBER" \
    -f query='query($owner:String!, $number:Int!) {
      organization(login:$owner) { projectV2(number:$number) { id } }
      user(login:$owner) { projectV2(number:$number) { id } }
    }' \
    --jq '.data.organization.projectV2.id // .data.user.projectV2.id'
)"
```

Add the issue with:

```bash
project_item_json="$(
  gh api graphql \
    -f projectId="$project_id" \
    -f contentId="$issue_node_id" \
    -f query='mutation($projectId:ID!, $contentId:ID!) {
      addProjectV2ItemById(input:{projectId:$projectId, contentId:$contentId}) {
        item { id }
      }
    }'
)"
```

The simpler `gh project item-add "$GITHUB_PROJECT_NUMBER" --owner "$owner"
--url "$issue_url"` command is acceptable when the adapter does not need the
project item id for field updates.

## Dependency handling

Do not reorder tickets to satisfy dependencies. GitHub dependencies can be
represented in the issue body with original lumber-hack ids and, after all
issues are created, patched with created issue numbers. If the local `gh issue
create` supports `--blocking` / `--blocked-by`, those flags may be used after
the dependency issue numbers are known; otherwise keep body references.

## Output summary

On success, return JSON with `ok`, `status`, `imported_count` or
`created_count`, `items`, and `error:null`. Each item should include the original
lumber-hack id, GitHub issue number, issue URL, issue node id, and project item id
when available.

On failure, return `ok:false` with an actionable `error`.

## References

- GitHub REST Issues: https://docs.github.com/en/rest/issues/issues
- GitHub Projects v2 API: https://docs.github.com/en/issues/planning-and-tracking-with-projects/automating-your-project/using-the-api-to-manage-projects
- GitHub CLI issue create: https://cli.github.com/manual/gh_issue_create
- GitHub CLI project item-add: https://cli.github.com/manual/gh_project_item-add
