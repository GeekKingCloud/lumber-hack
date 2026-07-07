#!/usr/bin/env bats
# tests/unit/style.bats — source layout and presentation style checks

load '../helpers/setup.bash'

@test "dispatcher help and menu keep Atoshell-style alias alignment" {
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"resume     | redouble   | unpause    — Repair clear corruption, then resume a run"* ]]
  [[ "$output" == *"version    | --version  | -v         — Print the lumber-hack version"* ]]
  [[ "$output" == *"install                              — Install lumber-hack on this machine"* ]]
  [[ "$output" == *"--quiet    | -q                      — Suppress decorative output"* ]]
}
