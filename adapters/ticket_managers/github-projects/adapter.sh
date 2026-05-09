#!/usr/bin/env bash
# adapters/ticket_managers/github-projects/adapter.sh — guarded GitHub Projects adapter outline

set -euo pipefail
case "${1:-}" in
  --capabilities)
    jq -n '{ok:false,status:"scaffold",operations:[],error:"github-projects ticket-manager adapter is a scaffold and is not ready for apply."}'
    exit 1 ;;
esac


request_file="${1:-}"
[[ -n "$request_file" && -f "$request_file" ]] || {
  jq -n '{ok:false,status:"invalid_request",imported_count:0,created_count:0,items:[],error:"usage: adapter.sh <request.json>"}'
  exit 1
}

output_path="$(jq -r '.output_path // ""' "$request_file" 2>/dev/null || printf '')"

if ! jq -e '
  type == "object"
  and (.operation == "import_tickets" or .operation == "add_ticket")
  and (.project_root | type == "string")
  and (.run_id | type == "string")
  and (.run_dir | type == "string")
  and ((.operation == "import_tickets" and (.tickets | type == "array")) or (.operation == "add_ticket" and (.ticket | type == "object")))
' "$request_file" >/dev/null; then
  payload="$(jq -n '{ok:false,status:"invalid_request",imported_count:0,created_count:0,items:[],error:"GitHub Projects adapter request must include operation, project_root, run_id, run_dir, and ticket payload"}')"
else
  payload="$(jq -n '{ok:false,status:"not_implemented",imported_count:0,created_count:0,items:[],error:"GitHub Projects ticket import is not implemented yet. Configure adapters/ticket_managers/github-projects/config.env before adding gh/API behavior."}')"
fi

if [[ -n "$output_path" ]]; then
  mkdir -p "$(dirname "$output_path")"
  printf '%s\n' "$payload" > "$output_path"
fi
printf '%s\n' "$payload"
exit 1
