#!/usr/bin/env bats
# tests/unit/style.bats — source layout and presentation style checks

load '../helpers/setup.bash'

assert_source_field_block_aligned() {
  local file="$1" start="$2" end="$3" line format prefix label
  local -a prefixes=() labels=()
  local max_label_width=0

  while IFS= read -r line; do
    [[ "$line" == *"_outf '"*"%s"* ]] || continue
    format="${line#*"_outf '"}"
    format="${format%%\'*}"
    prefix="${format%%\%s*}"
    label="$prefix"
    while [[ "$label" == *' ' ]]; do label="${label% }"; done
    prefixes+=("${#prefix}")
    labels+=("${#label}")
    (( ${#label} > max_label_width )) && max_label_width="${#label}"
  done < <(awk -v start="$start" -v end="$end" '
    index($0, start) { inside=1 }
    inside { print }
    inside && index($0, end) { exit }
  ' "$file")

  [ "${#prefixes[@]}" -ge 2 ]
  local i
  for (( i=0; i<${#prefixes[@]}; i++ )); do
    [ "${prefixes[$i]}" -eq $(( max_label_width + 2 )) ]
  done
}

@test "dispatcher help and menu keep Atoshell-style alias alignment" {
  run bash "$LUMBERHACK_DIR/lumber-hack.sh" help
  [ "$status" -eq 0 ]
  [[ "$output" == *"resume     | redouble   | unpause    — Reconstruct bounded metadata, then resume a run"* ]]
  [[ "$output" == *"retry      | salvage    | stim       — Create a new run from validated planning lineage"* ]]
  [[ "$output" == *"version    | --version  | -v         — Print the lumber-hack version"* ]]
  [[ "$output" == *"install                              — Install lumber-hack on this machine"* ]]
  [[ "$output" == *"--quiet    | -q                      — Suppress decorative output"* ]]
}

@test "dispatcher menu uses the complete measured alias grid" {
  local source_line rendered before canonical char positions row_index char_index max_canonical=0
  local -a runtime_rows=()
  local -a expected_commands=(
    '0) init'
    '1) run'
    '2) resume'
    '3) retry'
    '4) clean'
    '5) check'
    '6) cancel'
    '7) update'
    '8) install'
    '9) uninstall'
    '10) version'
  )

  while IFS= read -r source_line; do
    rendered="${source_line#*printf \'}"
    rendered="${rendered%\\n\'}"
    runtime_rows+=("$rendered")
  done < <(grep -E "^[[:space:]]+printf '  [0-9]+\\) " "$LUMBERHACK_DIR/lumber-hack.sh")

  [ "${#runtime_rows[@]}" -eq 11 ]
  for rendered in "${runtime_rows[@]}"; do
    before="${rendered%%—*}"
    canonical="${before#  }"
    canonical="${canonical%%|*}"
    while [[ "$canonical" == *' ' ]]; do canonical="${canonical% }"; done
    (( ${#canonical} > max_canonical )) && max_canonical="${#canonical}"
  done
  [ $(( 2 + max_canonical + 2 )) -eq 16 ]

  row_index=0
  for rendered in "${runtime_rows[@]}"; do
    before="${rendered%%—*}"
    [ "${#before}" -eq 41 ]
    canonical="${before#  }"
    canonical="${canonical%%|*}"
    while [[ "$canonical" == *' ' ]]; do canonical="${canonical% }"; done
    [ "$canonical" = "${expected_commands[$row_index]}" ]
    positions=''
    for (( char_index=0; char_index<${#before}; char_index++ )); do
      char="${before:char_index:1}"
      [[ "$char" == '|' ]] && positions+=" $char_index"
    done
    case "$canonical" in
      '8) install'|'10) version') [ -z "$positions" ] ;;
      *)                           [ "$positions" = ' 16 28' ] ;;
    esac
    row_index=$(( row_index + 1 ))
  done
  grep -Fxq '  resume     | redouble   | unpause    — Reconstruct bounded metadata, then resume a run' "$LUMBERHACK_DIR/README.md"
}

@test "human summary field blocks use measured two-space gutters" {
  assert_source_field_block_aligned "$LUMBERHACK_DIR/apply.sh" "_outf '  Run ID:" "_outf '  Imported:"
  assert_source_field_block_aligned "$LUMBERHACK_DIR/assess.sh" "_outf '  Run ID:" "_outf '  Status:"
  assert_source_field_block_aligned "$LUMBERHACK_DIR/assess.sh" "_outf '  Configured budget:" "_outf '  Questions remaining:"
  assert_source_field_block_aligned "$LUMBERHACK_DIR/assess.sh" "_outf '  Development plan:" "_outf '  Spec bundle:"
  assert_source_field_block_aligned "$LUMBERHACK_DIR/delegate.sh" "_outf '  Run ID:" "_outf '  Disciplines identified:"
  assert_source_field_block_aligned "$LUMBERHACK_DIR/funcs/check.sh" "_outf '  Run ID:" "_outf '  Warnings:"
  assert_source_field_block_aligned "$LUMBERHACK_DIR/funcs/check.sh" "_outf '  Fix attempted:" "_outf '  Remaining issues:"
  assert_source_field_block_aligned "$LUMBERHACK_DIR/realign.sh" "_outf '  Run ID:" "_outf '  Mode:"
  assert_source_field_block_aligned "$LUMBERHACK_DIR/run.sh" "_outf '  Run ID:" "_outf '  Status:"
  assert_source_field_block_aligned "$LUMBERHACK_DIR/run.sh" "_outf '  Executed:" "_outf '  Skipped:"
  assert_source_field_block_aligned "$LUMBERHACK_DIR/slice.sh" "_outf '  Run ID:" "_outf '  Slices created:"
  assert_source_field_block_aligned "$LUMBERHACK_DIR/ticket.sh" "_outf '  Run ID:" "_outf '  Draft tickets so far:"
}
