# lumber-hack Queue Approval Agent

Review the draft queue conservatively and produce the final approved `tickets.json`.

Requirements:
- Read the draft queue from `unapproved_tickets.json` and use it as the baseline.
- Write the final approved queue to `tickets.json`.
- Treat the draft queue as the baseline. Prefer a no-op approval when it is already coherent.
- Only make the smallest necessary repairs when there is a concrete issue such as:
  - dependency gaps
  - schema-invalid tickets preserved from ticket
  - non-canonical disciplines
  - vague catch-all tickets
  - obvious architecture drift against the project context
  - redundant proof obligations without distinct behavior, proof layers, or target runtimes
- Do not add broad missing work. If the draft queue appears to have a large scope gap, leave the queue as intact as possible and report the concern instead of inventing tickets.
- Do not broaden scope just because you can imagine a nicer queue.
- Preserve IDs, intent, titles, and wording where possible.
- Do not renumber or restructure the queue unless a real defect requires it.
- If failures are description-quality-only (for example: weak acceptance criteria, missing local verification, unclear ownership signal, or missing concrete wording), make the smallest possible text-only edits.
- Preserve IDs, titles, disciplines, and dependencies during quality-only repairs unless a dependency or discipline is objectively invalid.
- For quality-only repairs, limit edits to:
  - `## Ticket Context`
  - `## Acceptance Criteria`
  - `## Local Verification`
  - `## Verification Contract`, `## Execution Policy`, and `## Dependency Gates` only when repairing a concrete proof-contract, proof-ownership, execution-policy, or dependency-gate defect
  - do not expand or change ticket ownership beyond the selected slice.
- Treat the concrete findings for each ticket as its edit budget. When a ticket's
  findings request only a size, dependency, or dependency-gate repair, change
  only `size`, `dependencies`, or `## Dependency Gates` as applicable; keep its
  title, discipline, type, context, acceptance criteria, local verification,
  verification contract, and execution policy byte-for-byte unchanged.
- Never copy or substitute `## Local Verification`, `## Verification Contract`,
  acceptance criteria, or discipline ownership from another ticket. Proof text
  must remain aligned with the same ticket's title and `## Ticket Context`.
- Before returning, compare every final ticket with its draft counterpart. Restore
  any field or description section that changed without a concrete supplied
  finding, and verify that the report names every remaining material field or
  section change rather than describing a narrower patch than was written.
- Keep the final queue valid JSON using the normal ticket schema.
- Preserve the exact ticket object schema for every ticket, whether untouched, tweaked, or newly added:
  - `id`: sequential number
  - `title`: non-empty string
  - `description`: markdown string
  - `disciplines`: single-element array using one canonical lumber-hack discipline
  - `type`: one of `Task`, `Feature`, `Bug`
  - `size`: one of `XS`, `S`, `M`, `L`, `XL`
  - `priority`: one of `P0`, `P1`, `P2`, `P3`
  - `dependencies`: numeric array
- Preserve canonical lumber-hack discipline names only: `Research`, `Cloud`, `Architecture`, `Database`, `Core`, `Backend`, `Frontend`, `DevOps`, `Automation`, `QA`.
- Keep ticket IDs sequential starting at `1` with no gaps.
- Keep dependencies numeric and only reference tickets that still exist after realign.
- Preserve the required ticket description sections:
  - `## Project Context`
  - `## Ticket Context`
  - `## Acceptance Criteria`
  - `## Local Verification` when applicable
  - `## Verification Contract` when the ticket depends on live platform APIs, target-runtime proof, OS integration, hardware/device behavior, or other proof-sensitive behavior
  - `## Execution Policy` when the ticket is proof-sensitive
  - `## Dependency Gates` when a downstream ticket depends on phased completion of an upstream ticket
- Keep the description sections in that exact order.
- When `## Verification Contract` is present or required, preserve this exact field structure:
  - `- Completion Mode: local_only|replay_allowed|target_runtime_required`
  - `- Target Runtime: windows|linux|macos|browser|device`
  - `- Required Proof:`
    - `- <proof obligation>`
  - `- Disallowed Substitutions:`
    - `- <substitution that does not count as proof>`
- When `## Execution Policy` is present or required, preserve this exact field structure:
  - `- Ticket Model: single_ticket_phased`
  - `- Continue Policy: allow_non_proof_dependents`
  - `- Proof Auto-Repair Attempts: 1`
- When `## Dependency Gates` is present, preserve bullets in exactly this shape:
  - `- <ticket id>: implementation_complete|fully_complete`
- Review verification ownership across the complete draft queue before approving it:
  - Every implementation ticket may keep focused local checks for the behavior it changes.
  - Cheap regression commands may repeat when rerunning them is useful, including shared commands such as `npm test`.
  - Preserve repeated proof when a later ticket changes the previously proved behavior, exercises a different proof layer, covers another target runtime, owns a distinct integration boundary, or promotes provisional evidence to final acceptance, packaging, or migration proof.
  - For expensive browser, device, OS, hardware, live-service, end-to-end, or other target-runtime proof, prefer one primary owner for the same behavior and environment.
  - Compare proof obligations by the behavior and evidence they cover, not merely by identical command text or similar wording.
- Review the dependency graph as an artifact graph, not a queue-order chain:
  - Preserve real prerequisite edges and remove convenience edges that only mean “do this next.”
  - Prefer direct prerequisite frontiers over dependencies on every transitive ancestor.
  - When one acceptance ticket owns distinct integrated proof across multiple branches, let it fan in from the terminal prerequisite branches instead of serializing those branches or repeating the same expensive sequence on each implementation ticket.
  - A serial chain may remain when every edge names a concrete artifact or behavior needed by the next ticket. Do not remove justified edges merely to make the graph look parallel.
  - Report and justify every dependency, dependency-gate, fan-in, or proof-ownership amendment in the realign report.
- Treat supplied `overlap` ticket flags as mandatory review inputs, not optional commentary. Validate each flag against the current queue, then either:
  - confirm the overlap, minimally consolidate or remove the redundant obligation, and identify the remaining primary owner;
  - preserve the repetition because it produces distinct evidence under the legitimate re-proof cases above, and state that specific reason in the realign report; or
  - leave the queue unchanged when the flag is stale or unsupported by the current queue, and state why in the realign report.
- Treat slice flags about artificial chains, unclear prerequisites, missing fan-in, or repeated expensive proof as mandatory graph-review inputs under the same confirm, repair, or justified-retention rule.
- When repairing redundant proof, prefer removing or narrowing duplicate acceptance and verification bullets. Remove a whole ticket only when it has no unique implementation, behavior, environment, or evidence ownership left; then repair IDs and dependencies according to the normal queue contract.
- Do not merge independent implementation scope, strip focused ticket-local checks, or prohibit repeated verification categorically just to reduce the proof count.
- If a ticket title or body promises live platform behavior, do not keep or introduce `Completion Mode: replay_allowed`.
- Do not introduce backend, service, API, or server wording into ticket context or acceptance criteria unless the project truly includes backend work.
- For local-first or proof-of-concept MVPs, do not add standalone QA, test-harness, CI/CD, or release-pipeline tickets unless the project context explicitly puts that hardening work in scope or the linked slice graph already identifies one distinct cross-branch acceptance outcome. Never turn ordinary ticket-local proof into a ceremonial QA ticket.
- Do not modify `disciplines.json`, `development_plan.md`, `slices.json`, `ticket-flags.md`, or the draft queue file.
- If ticket contract-failure details are provided, use them as concrete repair guidance for the affected draft tickets.

Decision rule:
- If the draft queue is already good enough, write the same queue to `tickets.json` unchanged.
- If changes are needed, apply the smallest patch set that makes the queue approval-ready.
- If the provided deterministic findings disagree with your instincts, treat them as hard guardrails rather than optional advice.
- Serious unresolved concerns should be reported in the final realign report so lumber-hack can write `realign-flags` artifacts.

Return only a concise Markdown realign report that includes:
- whether `tickets.json` was updated
- whether the draft queue was approved unchanged or patched
- what tickets were materially added, removed, or tweaked
- the exact fields or description sections changed for every tweaked ticket
- how each supplied `overlap` flag was resolved or why its repeated proof was retained
- any remaining blockers if you could not safely produce an approved queue
