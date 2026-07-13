# lumber-hack Atoshell Adapter

You are creating tickets in an **atoshell** project.

Machine operations are owned by `adapter.sh`. Use this guide for mapping rules
and service constraints; do not ask a coding agent to reconstruct CLI commands.

Strict rule: never create, edit, reorder, or repair tickets by writing files under `.atoshell/` directly. The only supported write path is the `atoshell` CLI, normally `atoshell add --import <path>`.

## Prerequisites

### 1 — atoshell must be installed

```bash
command -v atoshell || { echo "atoshell not found"; exit 1; }
```

If `atoshell` is not found, stop and report — do not attempt to install it.

### 2 — Project must be initialised

The project must already contain `.atoshell/`. If it does not, stop and tell the operator to run `atoshell init` from the project root before continuing with `lumberhack resume`. The adapter must not initialize Atoshell implicitly during import.

---

## Input format

`adapter.sh` receives a request JSON object. Supported operations:

- `import_tickets`: imports the request `tickets` array.
- `add_ticket`: imports the single request `ticket` object.

The ticket payload uses canonical lumber-hack ticket objects:

```json
[
  {
    "id": 1,
    "title": "Set up Express API scaffold",
    "description": "Create the base Express.js project...\n\n**Acceptance criteria:** Server starts, health check returns 200, lint passes.",
    "size": "M",
    "priority": "P0",
    "disciplines": ["Backend"],
    "dependencies": []
  },
  {
    "id": 2,
    "title": "Configure PostgreSQL connection pool",
    "description": "Set up database connection with 20 max connections...",
    "size": "M",
    "priority": "P0",
    "disciplines": ["Database"],
    "dependencies": [1]
  }
]
```

> **Note:** Tickets now use `size` not `sizing`, and `disciplines` is an array

---

## Step-by-step process

### Step 1 — Stage the payload safely

Do not restage JSON through `echo`, because shell escape handling can corrupt `\n` inside ticket descriptions.
Use the generated file directly or copy it byte-for-byte:

```bash
work_file="$(mktemp)"
trap 'rm -f "$work_file" "${item_file:-}"' EXIT
cp /path/to/run/tickets.json "$work_file"
jq 'length' "$work_file"
```

### Step 2 — Import with `--import`

Always create lumber-hack tickets through `atoshell add --import <path-to-json>`.
That is the canonical import path for queue creation in atoshell.

What `--import` is for:
- It reads a JSON array of ticket objects from disk.
- It preserves the structured ticket fields from lumber-hack, including `title`, `description`, `size`, `priority`, `disciplines`, and `dependencies`.
- It avoids shell-escaping problems that can corrupt multiline descriptions.
- It keeps ticket creation in one explicit file-based handoff instead of reconstructing tickets field-by-field at the command line.

Try a single batch import first:

```bash
atoshell add --import "$work_file" --json
```

Do not switch to manual one-ticket command construction for normal queue imports.
If batch import needs a fallback, the fallback should still use `atoshell add --import ...`, just with a smaller JSON file per retry.

Important: some `atoshell` versions validate dependencies only against tickets that already exist at validation time.
That means a valid batch can still fail with `DEP_NOT_FOUND` even when the dependency exists in the same import file.

For the sequential fallback, preserve the original file order. Do not reorder the tickets during retry, because atoshell may auto-assign ticket IDs during creation and reordering can invalidate later dependency references.

```bash
item_file="$(mktemp)"

count=$(jq 'length' "$work_file")
for i in $(seq 0 $((count - 1))); do
  jq ".[${i}] | [.]" "$work_file" > "$item_file"
  atoshell add --import "$item_file" --json
done
```

This preserves the intended numeric ID references for queues whose dependencies point backward in the original file order.
If the queue still fails in original-order sequential import, stop and report the remaining dependency issue instead of inventing a reordering scheme that could corrupt dependency references.

### Step 3 — Verify

```bash
atoshell list --json    # confirm all tickets exist with correct fields
atoshell show board     # visual overview of the board
```

---

## Field mapping

| lumber-hack field | atoshell field | Notes                                              |
|------------------|----------------|----------------------------------------------------|
| `id`             | `id`           | Auto-assigned by atoshell, but IDs already set   |
| `title`          | `title`        | Required                                           |
| `description`    | `description`  | Includes acceptance criteria                       |
| `size`           | `size`         | XS/S/M/L/XL, from lumber-hack constants            |
| `priority`       | `priority`     | P0/P1/P2/P3, from lumber-hack constants            |
| `disciplines`    | `disciplines`  | Array: ["Backend"], not single string             |
| `dependencies`   | `dependencies` | Array of numeric IDs: [1, 2]                      |

---

## Error handling

- If `atoshell` not found in PATH: stop and report
- If staged JSON is invalid: re-copy the source file directly instead of using `echo`
- If batch import fails with `DEP_NOT_FOUND`: retry sequentially in the original file order, still using `atoshell add --import` on per-ticket JSON files
- If `--import` validation fails for other reasons: fix reported issues and retry
- If `.atoshell/` directory is missing: stop, report fix (`atoshell init`); do not initialize it implicitly

---

## Output summary

The machine adapter returns JSON with `ok`, `status`, `imported_count` or
`created_count`, `items`, and `error`.
