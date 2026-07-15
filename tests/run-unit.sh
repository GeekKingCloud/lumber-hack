#!/usr/bin/env bash
# Run Lumberhack unit tests using the shard inventory owned by GitHub Actions.
set -euo pipefail

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
workflow_file="$repo_root/.github/workflows/test.yml"

usage() {
  cat <<'EOF'
Usage:
  tests/run-unit.sh --shard NAME [--filter REGEX] [--jobs N]
  tests/run-unit.sh --all [--filter REGEX] [--jobs N]
  tests/run-unit.sh [--filter REGEX] [--jobs N] PATH [...]
  tests/run-unit.sh --list (--shard NAME | --all)

The workflow file owns shard membership. Parallel jobs are opt-in and supported
only on Linux with GNU parallel or rush installed. Native Windows and macOS CI
remain required for platform coverage.
EOF
}

workflow_shards() {
  awk '
    /^[[:space:]]*- group:[[:space:]]*/ {
      line = $0
      sub(/^[[:space:]]*- group:[[:space:]]*/, "", line)
      sub(/[[:space:]]*$/, "", line)
      print line
    }
  ' "$workflow_file"
}

workflow_tests_for_shard() {
  local wanted="$1"
  awk -v wanted="$wanted" '
    /^[[:space:]]*- group:[[:space:]]*/ {
      group = $0
      sub(/^[[:space:]]*- group:[[:space:]]*/, "", group)
      sub(/[[:space:]]*$/, "", group)
      selected = (group == wanted)
      in_command = 0
      next
    }
    selected && /^[[:space:]]*command:[[:space:]]*>[[:space:]]*$/ {
      in_command = 1
      next
    }
    selected && in_command && /^[[:space:]]*tests\/unit\// {
      line = $0
      sub(/^[[:space:]]*/, "", line)
      print line
    }
  ' "$workflow_file"
}

workflow_all_tests() {
  local group=""
  while IFS= read -r group; do
    workflow_tests_for_shard "$group"
  done < <(workflow_shards)
}

[[ -f "$workflow_file" ]] || { printf 'Error: workflow not found: %s\n' "$workflow_file" >&2; exit 1; }
(( BASH_VERSINFO[0] > 4 || (BASH_VERSINFO[0] == 4 && BASH_VERSINFO[1] >= 3) )) || {
  printf 'Error: tests/run-unit.sh requires Bash 4.3 or newer.\n' >&2
  exit 1
}

shard=""
run_all=0
list_only=0
filter=""
jobs=1
paths=()

while (($# > 0)); do
  case "$1" in
    --shard)
      (($# >= 2)) || { printf 'Error: --shard requires a name.\n' >&2; exit 2; }
      shard="$2"
      shift 2
      ;;
    --all)
      run_all=1
      shift
      ;;
    --list)
      list_only=1
      shift
      ;;
    --filter)
      (($# >= 2)) || { printf 'Error: --filter requires a regular expression.\n' >&2; exit 2; }
      filter="$2"
      shift 2
      ;;
    --jobs)
      (($# >= 2)) || { printf 'Error: --jobs requires a positive integer.\n' >&2; exit 2; }
      jobs="$2"
      shift 2
      ;;
    --help|-h)
      usage
      exit 0
      ;;
    --)
      shift
      paths+=("$@")
      break
      ;;
    -*)
      printf 'Error: unknown option: %s\n' "$1" >&2
      usage >&2
      exit 2
      ;;
    *)
      paths+=("$1")
      shift
      ;;
  esac
done

[[ "$jobs" =~ ^[1-9][0-9]*$ ]] || { printf 'Error: --jobs must be a positive integer.\n' >&2; exit 2; }
(( run_all == 0 || ${#paths[@]} == 0 )) || { printf 'Error: --all cannot be combined with explicit paths.\n' >&2; exit 2; }
[[ -z "$shard" || ${#paths[@]} -eq 0 ]] || { printf 'Error: --shard cannot be combined with explicit paths.\n' >&2; exit 2; }
[[ -z "$shard" || "$run_all" -eq 0 ]] || { printf 'Error: choose either --shard or --all.\n' >&2; exit 2; }

if [[ -n "$shard" ]]; then
  mapfile -t known_shards < <(workflow_shards)
  shard_known=0
  for known in "${known_shards[@]}"; do
    [[ "$known" != "$shard" ]] || shard_known=1
  done
  (( shard_known == 1 )) || {
    printf 'Error: unknown shard: %s\nAvailable shards: %s\n' "$shard" "${known_shards[*]}" >&2
    exit 2
  }
  mapfile -t paths < <(workflow_tests_for_shard "$shard")
elif (( run_all == 1 )); then
  mapfile -t paths < <(workflow_all_tests)
fi

((${#paths[@]} > 0)) || {
  printf 'Error: select --shard, --all, or at least one test path.\n' >&2
  usage >&2
  exit 2
}

cd "$repo_root"
for path in "${paths[@]}"; do
  [[ -e "$path" ]] || { printf 'Error: test path does not exist: %s\n' "$path" >&2; exit 2; }
done

if (( list_only == 1 )); then
  printf '%s\n' "${paths[@]}"
  exit 0
fi

platform="$(uname -s 2>/dev/null || true)"
if (( jobs > 1 )); then
  [[ "$platform" == Linux* ]] || {
    printf 'Error: --jobs greater than 1 is supported only for local Linux iteration.\n' >&2
    exit 2
  }
  command -v parallel >/dev/null 2>&1 || command -v rush >/dev/null 2>&1 || {
    printf 'Error: --jobs requires GNU parallel or rush; serial execution remains available with --jobs 1.\n' >&2
    exit 2
  }
fi

bats_command=()
if [[ -x tests/bats/bin/bats ]]; then
  bats_command=(tests/bats/bin/bats)
elif [[ "$platform" == MSYS* || "$platform" == MINGW* || "$platform" == CYGWIN* ]] && command -v bats.cmd >/dev/null 2>&1; then
  bats_command=(bats.cmd)
elif command -v bats >/dev/null 2>&1; then
  bats_command=(bats)
else
  printf 'Error: Bats is unavailable. Install bats-core or clone v1.13.0 into tests/bats.\n' >&2
  exit 1
fi

bats_args=(--print-output-on-failure)
[[ -z "$filter" ]] || bats_args+=(--filter "$filter")
(( jobs == 1 )) || bats_args+=(--jobs "$jobs")

exec "${bats_command[@]}" "${bats_args[@]}" "${paths[@]}"
