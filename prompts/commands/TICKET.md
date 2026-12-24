Turn exactly one linked slice into one execution-ready ticket for a coding agent.

## Coding-Agent File Contract

Read the request JSON, its `project_context_file`, `development_plan_file`, `delivery_target_file` (if present), `execution_memory_file` and complete `slices_file`. Use `discipline_context`, the selected `slice`, `slice_flags` and any `retry_feedback`. `existing_tickets` retain prior scope and proof but omit repeated Project Context.

Return one raw JSON object as in the example. Write only `output_file` if permitted; otherwise return the object directly. Do not edit run artifacts.
- `ticket`: use `starting_id` as `id`, the exact slice discipline as the only `disciplines` entry and type `Task` (default), `Feature` or `Bug`. Copy `required_dependency_ids` exactly into `dependencies`; do not infer prerequisites.
- `flags`: required array, empty unless there is a genuine concern. Each needs `summary`, `details`, and `kind`: `missing_counterpart`, `weak_ticket`, `overlap`, `scope_risk` or `timing_risk`. Cite earlier numeric `ticket_ids` when relevant. Flag unsafe omissions rather than absorbing new scope.

**Description Format:**
- The description must be Markdown with sections in this exact order:
  1. `## Project Context`
  2. `## Ticket Context`
  3. `## Acceptance Criteria`
  4. `## Local Verification`
  5. `## Verification Contract` when the slice depends on live platform APIs, target-runtime proof, OS integration, hardware/device behavior, or other proof-sensitive behavior
  6. `## Execution Policy` when the slice is proof-sensitive
  7. `## Dependency Gates` when this ticket should be allowed to continue after an upstream dependency reaches `implementation_complete` instead of waiting for `fully_complete`

**Ticket Writing Rules:**
- Stay within the slice. Use the project to resolve implied details; match local checks and proof to the delivery target, tools and environment.
- Inspect `slice_role` before writing scope:
  - For `implementation`, own the selected product or enabling change and retain focused local proof for the behavior changed here.
  - For `acceptance`, do not add product implementation scope. Own only the distinct integrated outcome named by the slice across its declared `acceptance_for` implementation slices. Explain why those upstream local proofs are insufficient for this cross-branch, multi-runtime, device, packaging, migration, or release-level outcome.
  - An acceptance ticket may add only the minimal harness, fixture, or durable evidence record needed to execute its declared integrated proof. It must not reimplement upstream behavior or independently repeat every upstream local check.
- Treat `acceptance_for` as proof-ownership context, not as extra numeric dependencies.
- Respect upstream scope and overlap flags. Use deterministic criteria for UI or visual work.
- **Verification Ownership Pass:**
  - Before writing the ticket or choosing its size, read the complete slice plan from `slices_file` and compare the current slice's verification needs with both `existing_tickets` and later slices.
  - Classify each verification need as ticket-local verification, a cheap regression rerun, target-runtime proof, or queue-level acceptance proof.
  - Every implementation ticket owns narrow local verification of its own change. Repeating a cheap existing regression command is allowed and is not by itself a duplication concern.
  - Give expensive target-runtime or queue-level proof one primary owner for the same unchanged behavior and environment. Do not make multiple tickets independently recreate the same browser, OS, device, hardware, or external-integration evidence by default.
  - A later QA or acceptance slice may own a broader compatibility matrix or cross-ticket workflow. Keep the current implementation ticket's proof focused when that later slice clearly owns the broader evidence, but do not defer proof required to complete the current ticket honestly.
  - Integrated acceptance evidence is distinct downstream proof. Upstream implementation tickets reach completion with their owned local or component evidence; do not repeat the unchanged integrated sequence on every implementation ticket.
  - Repeating target-runtime or queue-level proof is legitimate when the current ticket materially changes the proven behavior, proves a different layer, covers a distinct runtime/device/integration boundary, promotes provisional evidence to final acceptance or packaging, or verifies a cross-ticket workflow that no implementation ticket can establish alone.
  - When expensive proof is intentionally repeated, state in `## Ticket Context`, `## Local Verification`, or `## Verification Contract` why the earlier evidence is insufficient.
  - If a verification-only slice has no distinct proof outcome after this comparison, do not invent new scope. Return the required ticket, and add an `overlap` flag so realign can resolve it. The flag must name the duplicated proof surface, recommend its canonical owner or identify unique proof already present in the selected slice, and distinguish expensive evidence duplication from acceptable regression reruns.
  - For redundant proof already owned by `existing_tickets`, the `overlap` flag must include their IDs in `ticket_ids`. When the conflict is only with a later slice whose ticket ID is not yet available, explain that slice conflict in `details` without inventing an ID.

**Priority Standards:** Compare queue order, not abstract importance. `P0` only for the few unavoidable first unblockers; `P1` for the next essential MVP path; default to `P2` for useful follow-through, hardening and polish; `P3` for optional work. Respect explicit priorities. Do not default every ticket to `M / P1`.

**Size Standards:** Choose `size` only after the Verification Ownership Pass. Budget uniquely owned work including reruns, not proof assigned elsewhere. Choose the smallest honest tier using `timeout_guidance` in seconds (default to `M` if uncertain). Compare with earlier tickets without forcing variation.
- `XS` or `S`: narrow assets, configuration, cleanup or glue on existing foundations.
- `M` is the normal starting point for one focused browser-component behavior with automated checks.
- `L`: coupled implementation, async lifecycle, or substantial owned runtime proof.
- `XL` is exceptional: extensive but coherent integration or evidence work. Flag work beyond budget or spanning multiple workflow endpoints rather than hiding it by upsizing.
- Having UI, browser APIs, a test command or a Verification Contract does not by itself justify `L` or `XL`.

**Input/Response Example:**
- Slice: `{"discipline":"Core","slice":"Validate submitted records","context":"Implement the domain validation path that checks required fields, returns typed errors, and hands valid records to the next workflow step."}`
- Existing tickets: `[]`
- Starting Ticket ID: `1`
- Good response:
```json
{
  "ticket": {
    "id": 1,
    "title": "Validate Submitted Records",
    "description": "## Project Context\nThe project needs a reliable first workflow before broader features are added.\n\n## Ticket Context\nImplement the core validation path for submitted records and return clear typed errors for invalid input.\n\n## Acceptance Criteria\n- Valid records pass through with normalized fields ready for the next workflow step.\n- Missing or invalid required fields return structured errors without crashing the caller.\n\n## Local Verification\n- Run the validation checks against valid and invalid fixture records and confirm the expected pass/error outcomes.",
    "disciplines": ["Core"],
    "type": "Task",
    "size": "M",
    "priority": "P0",
    "dependencies": []
  },
  "flags": []
}
```

### Description Quality Gates (Required)
- Use a concrete and measurable `## Acceptance Criteria`:
  - Use bullet form (`- ...`) with at least 2 items.
  - Each item should be an observable outcome, output, behavior, or file/state change.
  - Avoid vague wording like `implement as needed`, `improve`, `enhance`, or `should be done`.
- `## Local Verification` is required for every ticket.
  - Include at least one concrete command, artifact check, or explicit behavioral check.
  - If truly not applicable, provide one explicit fallback sentence:
    `- Not applicable for this ticket: <brief rationale>`.
- When the slice is proof-sensitive, include `## Verification Contract` after `## Local Verification` using this exact field structure:
  - `- Completion Mode: local_only|replay_allowed|target_runtime_required`
  - `- Target Runtime: windows|linux|macos|browser|device`
  - `- Required Proof:`
    - `- <proof obligation>`
  - `- Disallowed Substitutions:`
    - `- <substitution that does not count as proof>`
- If the ticket promises live platform behavior, do not use `replay_allowed`.
- When the slice is proof-sensitive, include `## Execution Policy` after `## Verification Contract` using this exact field structure:
  - `- Ticket Model: single_ticket_phased`
  - `- Continue Policy: allow_non_proof_dependents`
  - `- Proof Auto-Repair Attempts: 1`
- Use one canonical ticket to own implementation, verification, proof, cleanup, and handoff. Do not split out a separate proof ticket by default unless the slice is truly verification-only work.
- When this ticket depends on a proof-sensitive upstream ticket and can safely continue after that upstream reaches `implementation_complete`, include `## Dependency Gates` after `## Execution Policy` with bullets shaped exactly like:
  - `- <ticket id>: implementation_complete`
- When this ticket must wait for the upstream to be fully proven or packaged, use:
  - `- <ticket id>: fully_complete`
- If `## Dependency Gates` is omitted, downstream execution tools will treat every dependency as `fully_complete`.
- Avoid placeholder and generic phrasing in any description section:
  - `TBD`, `todo`, `details pending`, `to be decided`, `as needed`, `implement this`.

Do not include markdown fences, comments, or explanation text outside the JSON object.
