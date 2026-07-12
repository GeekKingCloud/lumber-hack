#!/usr/bin/env bats
# tests/unit/lumber-hack.bats — dispatcher tests

load '../helpers/setup.bash'

setup() {
  TEST_ROOT="$(mktemp -d)"
  DISPATCHER_DIR="$TEST_ROOT/dispatcher"
  mkdir -p "$DISPATCHER_DIR"

  cp "$LUMBERHACK_DIR/lumber-hack.sh" "$DISPATCHER_DIR/lumber-hack.sh"
  cp "$LUMBERHACK_DIR/VERSION" "$DISPATCHER_DIR/VERSION"
  EXPECTED_VERSION="$(cat "$LUMBERHACK_DIR/VERSION")"
  chmod +x "$DISPATCHER_DIR/lumber-hack.sh"

  for command_name in install uninstall init update scan assess delegate slice ticket realign apply run resume check cancel clean; do
    cat > "$DISPATCHER_DIR/${command_name}.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
printf 'command=%s\n' '${command_name}'
for arg in "\$@"; do
  printf 'arg=%s\n' "\$arg"
done
EOF
    chmod +x "$DISPATCHER_DIR/${command_name}.sh"
  done
}

teardown() {
  [[ -n "${TEST_ROOT:-}" ]] && rm -rf "$TEST_ROOT"
}

@test "help flag prints usage" {
  run bash "$DISPATCHER_DIR/lumber-hack.sh" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
}

@test "--help flag prints usage" {
  run bash "$DISPATCHER_DIR/lumber-hack.sh" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
}

@test "version command prints repo version" {
  run bash "$DISPATCHER_DIR/lumber-hack.sh" version
  [ "$status" -eq 0 ]
  [ "$output" = "lumber-hack $EXPECTED_VERSION" ]
}

@test "--version flag prints repo version" {
  run bash "$DISPATCHER_DIR/lumber-hack.sh" --version
  [ "$status" -eq 0 ]
  [ "$output" = "lumber-hack $EXPECTED_VERSION" ]
}

@test "-v flag prints repo version" {
  run bash "$DISPATCHER_DIR/lumber-hack.sh" -v
  [ "$status" -eq 0 ]
  [ "$output" = "lumber-hack $EXPECTED_VERSION" ]
}

@test "repo bin/lumberhack wrapper routes to dispatcher" {
  run bash "$LUMBERHACK_DIR/bin/lumberhack" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
}

@test "repo bin/lumber wrapper routes to dispatcher" {
  run bash "$LUMBERHACK_DIR/bin/lumber" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
}

@test "repo bin/lh wrapper routes to dispatcher" {
  run bash "$LUMBERHACK_DIR/bin/lh" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
}

@test "repo bin/lumber-hack wrapper routes to dispatcher" {
  run bash "$LUMBERHACK_DIR/bin/lumber-hack" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage:"* ]]
}

@test "repo ticket script exposes canonical help" {
  run bash "$LUMBERHACK_DIR/ticket.sh" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"lumberhack ticket"* ]]
}

@test "unknown command exits 1" {
  run bash "$DISPATCHER_DIR/lumber-hack.sh" notacommand
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown command"* ]]
}

@test "removed ticket-generation names are not accepted" {
  run bash "$DISPATCHER_DIR/lumber-hack.sh" ticketer
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown command"* ]]
}

@test "removed retry command is not accepted" {
  run bash "$DISPATCHER_DIR/lumber-hack.sh" retry
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown command: retry"* ]]
  [[ "$output" == *"Run \"lumberhack help\" for available commands."* ]]
}

@test "removed continue alias is not accepted" {
  run bash "$DISPATCHER_DIR/lumber-hack.sh" continue
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown command: continue"* ]]
  [[ "$output" == *"Run \"lumberhack help\" for available commands."* ]]
}

@test "help command advertises thematic and cyberpunk aliases" {
  run bash "$DISPATCHER_DIR/lumber-hack.sh" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"init       | plant      | boot"* ]]
  [[ "$output" == *"ticket     | tag        | map"* ]]
  [[ "$output" == *"resume     | redouble   | unpause"* ]]
  [[ "$output" == *"cancel     | stump      | terminate"* ]]
  [[ "$output" == *"clean      | mulch      | sweep"* ]]
}

@test "dispatcher routes every public command to its matching script" {
  for command_name in install uninstall init update scan assess delegate slice ticket realign apply run resume check cancel clean; do
    run bash "$DISPATCHER_DIR/lumber-hack.sh" "$command_name" alpha beta
    [ "$status" -eq 0 ]
    [[ "$output" == *"command=$command_name"* ]]
    [[ "$output" == *"arg=alpha"* ]]
    [[ "$output" == *"arg=beta"* ]]
  done
}

@test "dispatcher normalizes thematic and cyberpunk aliases" {
  while IFS=: read -r alias_name canonical_name; do
    run bash "$DISPATCHER_DIR/lumber-hack.sh" "$alias_name" alpha
    [ "$status" -eq 0 ]
    [[ "$output" == *"command=$canonical_name"* ]]
    [[ "$output" == *"arg=alpha"* ]]
  done <<'CASES'
plant:init
boot:init
whet:update
patch:update
leave:uninstall
purge:uninstall
survey:scan
probe:scan
size:assess
eval:assess
man:delegate
bounce:delegate
chop:slice
seg:slice
tag:ticket
map:ticket
stack:realign
sync:realign
haul:apply
load:apply
hew:run
execute:run
redouble:resume
unpause:resume
inspect:check
ping:check
stump:cancel
terminate:cancel
mulch:clean
sweep:clean
CASES
}

@test "dispatcher forwards --quiet explicitly for every public command" {
  for command_name in install uninstall init update scan assess delegate slice ticket realign apply run resume check cancel clean; do
    run bash "$DISPATCHER_DIR/lumber-hack.sh" --quiet "$command_name" alpha -q beta
    [ "$status" -eq 0 ]
    [[ "$output" == *"command=$command_name"* ]]
    [[ "$output" == *"arg=--quiet"* ]]
    [[ "$output" == *"arg=alpha"* ]]
    [[ "$output" == *"arg=beta"* ]]
    [[ "$output" != *"arg=-q"* ]]
  done
}

@test "dispatcher leaves json as a command-local argument" {
  for command_name in install uninstall init update scan assess delegate slice ticket realign apply run resume check cancel clean; do
    run bash "$DISPATCHER_DIR/lumber-hack.sh" "$command_name" alpha --json beta
    [ "$status" -eq 0 ]
    [[ "$output" == *"command=$command_name"* ]]
    [[ "$output" == *"arg=alpha"* ]]
    [[ "$output" == *"arg=--json"* ]]
    [[ "$output" == *"arg=beta"* ]]
  done
}

@test "dispatcher leaves -j as a command-local argument" {
  for command_name in install uninstall init update scan assess delegate slice ticket realign apply run resume check cancel clean; do
    run bash "$DISPATCHER_DIR/lumber-hack.sh" "$command_name" alpha -j beta
    [ "$status" -eq 0 ]
    [[ "$output" == *"command=$command_name"* ]]
    [[ "$output" == *"arg=alpha"* ]]
    [[ "$output" == *"arg=-j"* ]]
    [[ "$output" == *"arg=beta"* ]]
  done
}

@test "dispatcher rejects leading json as an unknown command" {
  run bash "$DISPATCHER_DIR/lumber-hack.sh" --json scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: unknown command: --json"* ]]
  [[ "$output" == *"Run \"lumberhack help\" for available commands."* ]]
}

@test "dispatcher rejects leading -j as an unknown command" {
  run bash "$DISPATCHER_DIR/lumber-hack.sh" -j scan
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: unknown command: -j"* ]]
  [[ "$output" == *"Run \"lumberhack help\" for available commands."* ]]
}
