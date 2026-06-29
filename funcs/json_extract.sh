#!/usr/bin/env bash
# json_extract.sh — neutral JSON extraction helpers for agent output

if [[ -n "${_JSON_EXTRACT_SH_LOADED:-}" ]]; then
  return 0
fi
_JSON_EXTRACT_SH_LOADED=1

_json_candidate_ranges() {
  local text="$1"

  TEXT="$text" awk '
    BEGIN {
      text = ENVIRON["TEXT"]
      depth = 0
      in_string = 0
      escape = 0
      start = 0
      length_text = length(text)
      for (i = 1; i <= length_text; i++) {
        ch = substr(text, i, 1)
        if (depth == 0) {
          if (ch == "{" || ch == "[") {
            depth = 1
            start = i
            in_string = 0
            escape = 0
          }
          continue
        }

        if (in_string) {
          if (escape) {
            escape = 0
          } else if (ch == "\\") {
            escape = 1
          } else if (ch == "\"") {
            in_string = 0
          }
          continue
        }

        if (ch == "\"") {
          in_string = 1
          continue
        }

        if (ch == "{" || ch == "[") {
          depth++
          continue
        }

        if (ch == "}" || ch == "]") {
          depth--
          if (depth == 0) {
            printf "%d %d\n", start, i - start + 1
          }
        }
      }
    }
  '
}

_extract_embedded_json() {
  local text="$1"
  local best=""
  local best_score=-1
  local candidate=""
  local start=""
  local length=""
  local type_bias=0
  local score=0

  while IFS=' ' read -r start length; do
    [[ -n "$start" && -n "$length" ]] || continue
    candidate="${text:$((start - 1)):$length}"
    if ! printf '%s\n' "$candidate" | jq -e '.' > /dev/null 2>&1; then
      continue
    fi
    type_bias=$(printf '%s\n' "$candidate" | jq -r '
      if type == "object" then 2
      elif type == "array" then 1
      else 0
      end
    ' 2>/dev/null || printf '0')
    score=$(( ${#candidate} * 10 + type_bias ))
    if (( score > best_score )); then
      best="$candidate"
      best_score=$score
    fi
  done < <(_json_candidate_ranges "$text")

  [[ -n "$best" ]] || return 1
  printf '%s\n' "$best"
}

_extract_json() {
  local text="$1"
  local extracted=""

  if [[ -z "$text" ]]; then
    printf '[]'
    return 0
  fi

  extracted=$(printf '%s' "$text" | awk '/^```json/{found=1; next} /^```/{if(found) exit} found{print}')
  if [[ -n "$extracted" ]] && printf '%s\n' "$extracted" | jq -e '.' > /dev/null 2>&1; then
    printf '%s\n' "$extracted"
    return 0
  fi

  extracted=$(printf '%s' "$text" | awk '/^```/{if(found) exit; found=1; next} found{print}')
  if [[ -n "$extracted" ]] && printf '%s\n' "$extracted" | jq -e '.' > /dev/null 2>&1; then
    printf '%s\n' "$extracted"
    return 0
  fi

  if printf '%s\n' "$text" | jq -e '.' > /dev/null 2>&1; then
    printf '%s\n' "$text"
    return 0
  fi

  extracted="$(_extract_embedded_json "$text" 2>/dev/null || true)"
  if [[ -n "$extracted" ]]; then
    printf '%s\n' "$extracted"
    return 0
  fi

  printf 'Error: could not extract valid JSON from agent output.\n' >&2
  printf '%s\n' "$text" >&2
  return 1
}
