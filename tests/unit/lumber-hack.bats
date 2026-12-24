#!/usr/bin/env bats
# tests/unit/lumber-hack.bats — dispatcher tests

load '../helpers/setup.bash'

setup() {
  TEST_ROOT="$(mktemp -d)"
  DISPATCHER_DIR="$TEST_ROOT/dispatcher"
  mkdir -p "$DISPATCHER_DIR"

  cp "$LUMBERHACK_DIR/lumber-hack.sh" "$DISPATCHER_DIR/lumber-hack.sh"
  mkdir -p "$DISPATCHER_DIR/funcs/help"
  cp "$LUMBERHACK_DIR/funcs/help/lumber-hack.txt" "$DISPATCHER_DIR/funcs/help/"
  cp "$LUMBERHACK_DIR/VERSION" "$DISPATCHER_DIR/VERSION"
  EXPECTED_VERSION="$(cat "$LUMBERHACK_DIR/VERSION")"
  chmod +x "$DISPATCHER_DIR/lumber-hack.sh"

  for command_name in install uninstall init update run resume retry clean check cancel; do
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

@test "unknown command exits 1" {
  run bash "$DISPATCHER_DIR/lumber-hack.sh" notacommand
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown command"* ]]
}

@test "removed continue alias is not accepted" {
  run bash "$DISPATCHER_DIR/lumber-hack.sh" continue
  [ "$status" -eq 1 ]
  [[ "$output" == *"unknown command: continue"* ]]
  [[ "$output" == *"Run \"lumberhack help\" for available commands."* ]]
}

@test "removed internal stages and their former aliases are rejected" {
  for command_name in \
    scan survey probe \
    assess size eval \
    delegate man bounce \
    slice chop seg \
    ticket tag map ticketer \
    realign stack sync \
    apply haul load; do
    run bash "$DISPATCHER_DIR/lumber-hack.sh" "$command_name"
    [ "$status" -eq 1 ]
    [[ "$output" == *"Error: unknown command: $command_name"* ]]
    [[ "$output" == *"Run \"lumberhack help\" for available commands."* ]]
  done
}

@test "help command advertises only public workflow aliases" {
  run bash "$DISPATCHER_DIR/lumber-hack.sh" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"init       | plant      | boot"* ]]
  [[ "$output" == *"run        | hew        | execute"* ]]
  [[ "$output" == *"resume     | redouble   | unpause"* ]]
  [[ "$output" == *"retry      | salvage    | stim"* ]]
  [[ "$output" == *"clean      | mulch      | sweep"* ]]
  [[ "$output" == *"check      | inspect    | ping"* ]]
  [[ "$output" == *"cancel     | stump      | terminate"* ]]
  for removed_row in \
    "scan       | survey" \
    "assess     | size" \
    "delegate   | man" \
    "slice      | chop" \
    "ticket     | tag" \
    "realign    | stack" \
    "apply      | haul"; do
    [[ "$output" != *"$removed_row"* ]]
  done
}

@test "dispatcher routes every public command to its matching script" {
  for command_name in install uninstall init update run resume retry clean check cancel; do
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
hew:run
execute:run
redouble:resume
unpause:resume
salvage:retry
stim:retry
mulch:clean
sweep:clean
inspect:check
ping:check
stump:cancel
terminate:cancel
CASES
}

@test "interactive menu renders the public surface and dispatches retry" {
  case "$(uname -s)" in MSYS*|MINGW*|CYGWIN*) skip "util-linux script PTY is unavailable" ;; esac
  command -v script >/dev/null 2>&1 || skip "util-linux script PTY is unavailable"

  run bash -c 'printf "3\n" | script -q -e -c "bash \"$1\"" /dev/null' _ "$DISPATCHER_DIR/lumber-hack.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"lumber-hack — Menu"* ]]
  [[ "$output" == *"10) version"* ]]
  [[ "$output" == *"Choose a command [0-10]"* ]]
  [[ "$output" == *"command=retry"* ]]

  run bash -c 'printf "scan\n" | script -q -e -c "bash \"$1\"" /dev/null' _ "$DISPATCHER_DIR/lumber-hack.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"unknown choice: scan"* ]]
}

@test "dispatcher forwards --quiet explicitly for every public command" {
  for command_name in install uninstall init update run resume retry clean check cancel; do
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
  for command_name in install uninstall init update run resume retry clean check cancel; do
    run bash "$DISPATCHER_DIR/lumber-hack.sh" "$command_name" alpha --json beta
    [ "$status" -eq 0 ]
    [[ "$output" == *"command=$command_name"* ]]
    [[ "$output" == *"arg=alpha"* ]]
    [[ "$output" == *"arg=--json"* ]]
    [[ "$output" == *"arg=beta"* ]]
  done
}

@test "dispatcher leaves -j as a command-local argument" {
  for command_name in install uninstall init update run resume retry clean check cancel; do
    run bash "$DISPATCHER_DIR/lumber-hack.sh" "$command_name" alpha -j beta
    [ "$status" -eq 0 ]
    [[ "$output" == *"command=$command_name"* ]]
    [[ "$output" == *"arg=alpha"* ]]
    [[ "$output" == *"arg=-j"* ]]
    [[ "$output" == *"arg=beta"* ]]
  done
}

@test "dispatcher rejects leading json as an unknown command" {
  run bash "$DISPATCHER_DIR/lumber-hack.sh" --json run
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: unknown command: --json"* ]]
  [[ "$output" == *"Run \"lumberhack help\" for available commands."* ]]
}

@test "dispatcher rejects leading -j as an unknown command" {
  run bash "$DISPATCHER_DIR/lumber-hack.sh" -j run
  [ "$status" -eq 1 ]
  [[ "$output" == *"Error: unknown command: -j"* ]]
  [[ "$output" == *"Run \"lumberhack help\" for available commands."* ]]
}
