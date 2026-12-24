# Recorded Atoshell output

Verbatim stdout of `atoshell add --import FILE --json` from a real Atoshell
checkout (`dev` at d230bc4, version 2.3.2), captured while the bundled adapter
imported the synthetic tickets from `create_test_tickets` in
`tests/unit/adapters/ticket_managers/atoshell/atoshell.bats`:

- `import-two-tickets.json`: the two-ticket `import_tickets` batch.
- `add-one-ticket.json`: `add_ticket` with the first ticket.

The adapter tests replay these, so CI fails if the adapter and the real CLI's
output drift apart, whatever the hand-written stub prints. To check a newer
Atoshell directly, run the adapter suite with
`ATOSHELL_CHECKOUT=/path/to/atoshell`; re-record these files if its output
shape changes.
