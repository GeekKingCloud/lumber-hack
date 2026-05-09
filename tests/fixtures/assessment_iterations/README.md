# Assessment Iteration Fixtures

This directory contains small synthetic fixtures used only by the unit test harness for the interactive assessment loop.

- `assessment/assessment-initial.md` is a handcrafted raw assessment response that still asks follow-up-style questions.
- `assessment/assessment-update-1.md` is a handcrafted validation response used to exercise iterative assessment behavior.
- `assessment/assessment-input-1.json` is the matching answer payload fed into `assess --answer` during tests.

These files are intentionally separate from `tests/fixtures/ai_responses/`, which holds captured full-run artifacts. They are not a duplicate run fixture set; they are tiny canned assessment-loop inputs and responses.
