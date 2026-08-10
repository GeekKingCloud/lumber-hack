# Source Hint Resolution

Resolve one free-form local source-material hint into concrete filesystem paths for lumber-hack.

This is not a planning task. Do not assess the product idea, rewrite the concept, modify project files, create files, or run adapter commands. Your only job is to map the user's hint to existing local files or folders.

## Inputs

Read the request JSON. It includes:

- `project_root`: the project directory where lumber-hack is running.
- `stage`: either `scan` for current-state context or `assess` for future-state/design/source material.
- `hint`: the user's free-form text.
- `candidate_paths`: relative paths discovered under the project root.

Inspect the working tree directly when useful. Prefer obvious matches from `candidate_paths`, especially filenames or folders whose words match the hint. If the user points outside the project in natural language, you may resolve that only when you can verify an existing local path confidently from the accessible filesystem.

## Output Contract

Write exactly one JSON object to the task output file:

```json
{
  "ok": true,
  "resolved_paths": ["relative/or/absolute/path"],
  "ignored_hints": [],
  "message": "Short explanation of the match."
}
```

Rules:

- `resolved_paths` must contain only existing local files or folders.
- Prefer one strong match over several weak matches.
- Use paths exactly as they exist on disk; relative paths should be relative to `project_root`.
- If the hint is too vague or no matching file/folder exists, return `ok: true`, an empty `resolved_paths` array, the original hint in `ignored_hints`, and a short `message`.
- On failure, return `{"ok": false, "error": "..."}`.
