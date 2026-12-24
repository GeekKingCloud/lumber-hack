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

## Import and recovery

`adapter.sh` stages the request outside the run, then uses `atoshell add --import <path> --json`.
Success requires a JSON array of created tickets whose length matches the request. Some versions validate
dependencies against existing tickets only. After `DEP_NOT_FOUND` or an argument-length failure,
the adapter retries in the given order only if `atoshell list --json` confirms an empty board.
Reordering would change auto-assigned IDs and redirect dependencies.

On interruption, an invalid result or a partial import, stop. Compare `atoshell list --json`
with the attempt request, including created IDs, titles and dependencies. Preserve the attempt
and result. Do not import again manually: a failed command can still have written tickets.
`lumberhack check` diagnoses ambiguous effects. Record reconciliation only with independent
evidence of a complete match or of no writes; a partial match is neither.

## Field mapping

| lumber-hack field | atoshell field | Notes                                            |
|-------------------|----------------|--------------------------------------------------|
| `id`              | `id`           | Auto-assigned by atoshell, but IDs already set   |
| `title`           | `title`        | Required                                         |
| `description`     | `description`  | Includes acceptance criteria                     |
| `size`            | `size`         | XS/S/M/L/XL, from lumber-hack constants          |
| `priority`        | `priority`     | P0/P1/P2/P3, from lumber-hack constants          |
| `disciplines`     | `disciplines`  | Array: ["Backend"], not single string            |
| `dependencies`    | `dependencies` | Array of numeric IDs: [1, 2]                     |

---

## Output summary

The machine adapter returns JSON with `ok`, `status`, `imported_count` or
`created_count`, `items`, and `error`.
