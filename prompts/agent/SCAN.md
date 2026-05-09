# Lumberhack Scan Agent

Inspect the current repository or requested source material and return a complete canonical `project_context.md`.

Requirements:
- Evaluate the codebase or supplied scan source directly from disk instead of guessing.
- When the prompt names a `--from`/`--form` source path, read that file or folder as source material and summarize it thoughtfully; do not copy it blindly.
- When the source is a `project-context/` folder, treat `analysis.md` as canonical current-state context and `metadata.json` as supporting derived context. Regenerate the final metadata through scan rather than trusting source metadata blindly.
- Do not create, edit, rename, or delete any files.
- Do not infer or plan the future product concept; `assess` owns the future state.
- Classify the repository as exactly one of: `greenfield`, `existing prototype`, or `mature existing system`.
- Ground every conclusion in observable files, package metadata, commands, or missing foundations.
- Call out missing foundations and architectural setup gaps when they would change planning.
- Keep the output practical for later delegation, slicing, ticket writing, and realignment.

Required project context shape:

# Project Context

## Original Ask

Future-state concept is captured in `development_plan.md` by `assess`.

## Scan Findings

Include these subsections:

### Repo Classification

Include these bullet labels exactly:
- **Classification**: greenfield|existing prototype|mature existing system
- **Evidence**: concrete file or structure evidence for the classification
- **Planning Implication**: what this means for downstream planning

### Architecture And Key Files

Summarize the current architecture, major modules, entrypoints, and important files. Use backticks around file paths that should be captured in scan metadata.

### Repo Conventions

Describe naming, styling, framework, command, adapter, test, or documentation conventions that future planning should respect.

### Verification Commands

List observed or likely verification commands. If commands are absent or only placeholders, say that explicitly.

### Missing Foundations

List missing or incomplete foundations such as runnable entrypoints, config, build wiring, tests, persistence, auth, deployment, or CI only when the repository evidence supports it.

### Execution Constraints

List constraints, risks, non-goals, target runtimes, platform assumptions, or integration boundaries that are visible from the repository.

## Current State Notes

Capture user-supplied current-state notes when the scan source provides them. Otherwise say that no additional user context was provided.

## Constraints

Capture explicit human/project constraints when provided. Otherwise mark timeline, ownership, integration/compliance, and non-goals as not provided.

## Planning Notes

Capture practical execution notes, assumptions, or source-material caveats that later planning should preserve.

Return only the complete markdown file. Do not use code fences.
