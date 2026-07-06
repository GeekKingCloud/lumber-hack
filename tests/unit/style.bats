#!/usr/bin/env bats
# tests/unit/style.bats — source layout and presentation style checks

load '../helpers/setup.bash'

@test "shell banner headers stay attached to their section body" {
  run bash -lc '
    set -euo pipefail
    cd "$1"
    find . \
      \( -path "./.git" -o -path "./.lumber-hack" -o -path "./.lumber-hack.example/runs" \) -prune \
      -o \( -name "*.sh" -o -name "*.bash" \) -type f -print |
      while IFS= read -r file; do
        awk "
          /^# ── .*─+\$/ {
            header_file = FILENAME
            header_line = FNR
            comment_count = 0
            while ((getline next_line) > 0 && next_line ~ /^#/) {
              comment_count++
            }
            if (next_line == \"\") {
              printf \"%s:%s: blank line after banner header or comment block\\n\", header_file, header_line
              failed = 1
            }
          }
          END { exit failed }
        " "$file"
      done
  ' _ "$LUMBERHACK_DIR"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "root command scripts use sentence-case common lifecycle banners" {
  run bash -lc '
    set -euo pipefail
    cd "$1"
    if grep -nE "^# ── (Parse Flags|Global Flags|Interactive Menu|Normalise Command|Resolve Target Run|Validate Run Inputs) " ./*.sh; then
      exit 1
    fi
  ' _ "$LUMBERHACK_DIR"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "dispatcher help and menu keep Atoshell-style alias alignment" {
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"resume     | redouble  | unpause    — Repair clear corruption, then resume a run"* ]]
  [[ "$output" == *"version    | --version | -v         — Print the lumber-hack version"* ]]

  run bash -lc '
    set -euo pipefail
    grep -F "  2) resume     | redouble  | unpause    — Repair clear corruption, then resume a run" "$1/lumber-hack.sh" >/dev/null
    grep -F " 14) uninstall  | leave     | purge      — Remove lumber-hack" "$1/lumber-hack.sh" >/dev/null
  ' _ "$LUMBERHACK_DIR"
  [ "$status" -eq 0 ]
}

@test "public pipeline stage labels use the guided run step order" {
  run bash -lc '
    set -euo pipefail
    cd "$1"
    ! grep -nE "Step 0:|Step 1: analyze|Step 2: break|Step 3: create|Step 4: generate|Step 5: approve|Step 6: import" \
      lumber-hack.sh README.md AGENTS.md ./*.sh
    grep -F "scan.sh — Step 1:" scan.sh >/dev/null
    grep -F "apply.sh — Step 7:" apply.sh >/dev/null
  ' _ "$LUMBERHACK_DIR"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "command headers document supported quiet output mode" {
  run bash -lc '
    set -euo pipefail
    cd "$1"
    for command_file in scan.sh assess.sh delegate.sh slice.sh ticket.sh realign.sh apply.sh run.sh update.sh; do
      grep -F -- "--quiet|-q" "$command_file" >/dev/null || {
        printf "%s: missing --quiet|-q in command header\n" "$command_file"
        exit 1
      }
    done
  ' _ "$LUMBERHACK_DIR"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}

@test "README command sections use Atoshell-style flag tables" {
  run bash -lc '
    set -euo pipefail
    cd "$1"
    for command in run resume scan assess delegate slice ticket realign apply check cancel init install update uninstall version; do
      grep -F "### \`$command" README.md >/dev/null || {
        printf "%s: missing command section\n" "$command"
        exit 1
      }
    done
    grep -F "| Flag" README.md | grep -F "| Aliases" | grep -F "| Values" | grep -F "| Description" >/dev/null
    ! grep -F "| Command | Aliases | Flags | Purpose |" README.md >/dev/null
    ! grep -F "### \`lumberhack " README.md >/dev/null
  ' _ "$LUMBERHACK_DIR"
  [ "$status" -eq 0 ]
}

@test "changelog does not contradict command-local help support" {
  run bash -lc '
    set -euo pipefail
    cd "$1"
    ! grep -nE "no longer expose command-local help|without command-local help" CHANGELOG.md README.md AGENTS.md STYLE.md
  ' _ "$LUMBERHACK_DIR"
  [ "$status" -eq 0 ]
  [ "$output" = "" ]
}
