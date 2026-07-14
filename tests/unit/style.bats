#!/usr/bin/env bats
# tests/unit/style.bats — source layout and presentation style checks

load '../helpers/setup.bash'

@test "dispatcher help and menu keep Atoshell-style alias alignment" {
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"resume     | redouble   | unpause    — Reconstruct bounded metadata, then resume a run"* ]]
  [[ "$output" == *"retry      | salvage    | stim       — Create a new run from validated planning lineage"* ]]
  [[ "$output" == *"version    | --version  | -v         — Print the lumber-hack version"* ]]
  [[ "$output" == *"install                              — Install lumber-hack on this machine"* ]]
  [[ "$output" == *"--quiet    | -q                      — Suppress decorative output"* ]]
}
