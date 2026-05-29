#!/usr/bin/env bash
# llm.sh — LLM call utilities for lumber-hack
#
# Sourced automatically by helpers.sh — do not source directly.
#

# Guard: Do not re-source if already loaded
if [[ -n "${_LLM_SH_LOADED:-}" ]]; then
  return 0
fi
_LLM_SH_LOADED=1
# Required config vars (set in .lumber-hack/config.env):
#   LLM_URL       — OpenAI-compatible API base URL (e.g. https://api.openai.com/v1)
#   LLM_MODEL     — Model identifier supported by the configured endpoint
#   LLM_API_KEY   — Bearer token

# -- Configuration -------------------------------------------------------------
# LLM call timeout in seconds. `_load_config` applies project config values.
LUMBERHACK_LLM_TIMEOUT="${LUMBERHACK_LLM_TIMEOUT:-180}"

# Rate limiting delay between calls (in seconds)
LUMBERHACK_LLM_DELAY="${LUMBERHACK_LLM_DELAY:-0}"

# Retry count and base delay for transient API failures (429 / 5xx). These are
# fixed implementation policy, not ambient configuration knobs.
_LH_LLM_RETRIES=2
_LH_LLM_RETRY_DELAY=5

# -- Validation ----------------------------------------------------------------
_is_local_url() {
  [[ "${LLM_URL:-}" =~ ^https?://(localhost|127\.0\.0\.1)(:[0-9]+)?(/|$) ]]
}

_llm_preflight_check() {
  if ! _is_local_url; then
    return 0
  fi

  if ! curl -sS --max-time 5 "${LLM_URL%/}/models" > /dev/null 2>&1; then
    printf 'Error: Local LLM server is not running at %s\n' "${LLM_URL}" >&2
    printf '\n' >&2
    printf 'To start Ollama:\n' >&2
    printf '  ollama serve\n' >&2
    printf '\n' >&2
    printf 'To start LM Studio:\n' >&2
    printf '  Open the app -> Load a model -> Click "Start Server"\n' >&2
    printf '\n' >&2
    exit 1
  fi
}

_validate_llm_config() {
  local missing=()
  [[ -z "${LLM_URL:-}"   ]] && missing+=("LLM_URL")
  [[ -z "${LLM_MODEL:-}" ]] && missing+=("LLM_MODEL")

  if [[ "${#missing[@]}" -gt 0 ]]; then
    printf 'Error: missing LLM config: %s\n' "${missing[*]}" >&2
    printf 'Run "lumberhack init" or edit .lumber-hack/config.env\n' >&2
    exit 1
  fi

  if [[ -z "${LLM_API_KEY:-}" ]] && ! _is_local_url; then
    printf 'Error: LLM_API_KEY is required for non-local endpoints.\n' >&2
    printf 'For local models (Ollama, LM Studio), leave it empty or use http://localhost:...\n' >&2
    exit 1
  fi

  _llm_preflight_check
}

_llm_call_network() {
  local system_prompt="$1"
  local user_prompt="$2"

  _validate_llm_config

  local payload
  payload=$(jq -n \
    --arg model  "$LLM_MODEL" \
    --arg system "$system_prompt" \
    --arg user   "$user_prompt" \
    '{
      model: $model,
      messages: [
        {role: "system", content: $system},
        {role: "user",   content: $user}
      ]
    }')
  
  # Rate limiting delay if configured
  if [[ "$LUMBERHACK_LLM_DELAY" -gt 0 ]]; then
    sleep "$LUMBERHACK_LLM_DELAY"
  fi

  local -a curl_args=(
    -X POST "${LLM_URL%/}/chat/completions"
    -H "Content-Type: application/json"
    -d "$payload"
  )
  
  if [[ -n "${LLM_API_KEY:-}" ]]; then
    curl_args+=(-H "Authorization: Bearer $LLM_API_KEY")
  fi

  local response http_code body attempt retry_sleep
  attempt=1

  while true; do
    response=$(curl -sS --max-time "$LUMBERHACK_LLM_TIMEOUT" -w '\n%{http_code}' \
      "${curl_args[@]}" 2>&1) || {
        if (( attempt <= _LH_LLM_RETRIES )); then
          retry_sleep=$((_LH_LLM_RETRY_DELAY * attempt))
          sleep "$retry_sleep"
          attempt=$((attempt + 1))
          continue
        fi

        printf 'Error: LLM request failed (curl error).\n' >&2
        printf '  Timeout may have occurred after %s seconds.\n' "$LUMBERHACK_LLM_TIMEOUT" >&2
        printf '  Edit LUMBERHACK_LLM_TIMEOUT in .lumber-hack/config.env to increase.\n' >&2
        exit 1
      }

    http_code=$(printf '%s' "$response" | tail -n1)
    body=$(printf '%s\n' "$response" | sed '$d')

    if [[ "$http_code" == "429" || "$http_code" =~ ^5[0-9][0-9]$ ]]; then
      if (( attempt <= _LH_LLM_RETRIES )); then
        retry_sleep=$((_LH_LLM_RETRY_DELAY * attempt))
        sleep "$retry_sleep"
        attempt=$((attempt + 1))
        continue
      fi
    fi

    break
  done

  if [[ "$http_code" != "200" ]]; then
    printf 'Error: LLM API returned HTTP %s\n' "$http_code" >&2
    printf '%s\n' "$body" | jq -r '.error.message // .' 2>/dev/null \
      || printf '%s\n' "$body" >&2
    exit 1
  fi

  local content
  content=$(printf '%s\n' "$body" | jq -r '.choices[0].message.content // empty')
  if [[ -z "$content" ]]; then
    printf 'Error: LLM returned an empty response.\n' >&2
    printf '%s\n' "$body" >&2
    exit 1
  fi
  printf '%s' "$content"
}

_llm_stream_network() {
  local system_prompt="$1"
  local user_prompt="$2"

  _validate_llm_config

  local payload
  payload=$(jq -n \
    --arg model  "$LLM_MODEL" \
    --arg system "$system_prompt" \
    --arg user   "$user_prompt" \
    '{
      model: $model,
      stream: true,
      messages: [
        {role: "system", content: $system},
        {role: "user",   content: $user}
      ]
    }')

  local -a curl_args=(
    -X POST "${LLM_URL%/}/chat/completions"
    -H "Content-Type: application/json"
    -d "$payload"
  )
  
  if [[ -n "${LLM_API_KEY:-}" ]]; then
    curl_args+=(-H "Authorization: Bearer $LLM_API_KEY")
  fi

  curl -sS --no-buffer --max-time "$LUMBERHACK_LLM_TIMEOUT" \
    "${curl_args[@]}" \
  | while IFS= read -r line; do
      [[ "$line" == "data: [DONE]" ]] && break
      [[ "$line" != data:* ]]         && continue
      local json="${line#data: }"
      local token
      token=$(printf '%s\n' "$json" | jq -r '.choices[0].delta.content // empty' 2>/dev/null)
      [[ -n "$token" ]] && printf '%s' "$token"
    done
}

_llm_json_candidate_ranges() {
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

_llm_extract_embedded_json() {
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
  done < <(_llm_json_candidate_ranges "$text")

  [[ -n "$best" ]] || return 1
  printf '%s\n' "$best"
}

_llm_extract_json() {
  local text="$1"

  if [[ -z "$text" ]]; then
    printf '[]'
    return 0
  fi

  local extracted
  extracted=$(printf '%s' "$text" | awk '/^```json/{found=1; next} /^```/{if(found) exit} found{print}')
  if [[ -n "$extracted" ]] && printf '%s\n' "$extracted" | jq -e '.' > /dev/null 2>&1; then
    printf '%s\n' "$extracted"
    return 0
  fi

  # Try without language tag
  extracted=$(printf '%s' "$text" | awk '/^```/{if(found) exit; found=1; next} found{print}')
  if [[ -n "$extracted" ]] && printf '%s\n' "$extracted" | jq -e '.' > /dev/null 2>&1; then
    printf '%s\n' "$extracted"
    return 0
  fi

  # Try parsing the whole response as JSON
  if printf '%s\n' "$text" | jq -e '.' > /dev/null 2>&1; then
    printf '%s\n' "$text"
    return 0
  fi

  extracted="$(_llm_extract_embedded_json "$text" 2>/dev/null || true)"
  if [[ -n "$extracted" ]]; then
    printf '%s\n' "$extracted"
    return 0
  fi

  printf 'Error: could not extract valid JSON from LLM response.\n' >&2
  printf '%s\n' "$text" >&2
  return 1
}

_llm_call() {
  local system_prompt="$1"
  local user_prompt="$2"
  if declare -f depsCall >/dev/null && depsCall "llm.call" "$system_prompt" "$user_prompt"; then
    return 0
  fi
  _llm_call_network "$system_prompt" "$user_prompt"
}

_llm_stream() {
  local system_prompt="$1"
  local user_prompt="$2"
  if declare -f depsCall >/dev/null && depsCall "llm.stream" "$system_prompt" "$user_prompt"; then
    return 0
  fi
  _llm_stream_network "$system_prompt" "$user_prompt"
}
