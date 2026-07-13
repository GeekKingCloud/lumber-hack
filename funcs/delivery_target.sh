#!/usr/bin/env bash
# delivery_target.sh — delivery-target artifact helpers for lumber-hack

if [[ -n "${_DELIVERY_TARGET_SH_LOADED:-}" ]]; then
  return 0
fi
_DELIVERY_TARGET_SH_LOADED=1

_delivery_target_file() {
  printf '%s/delivery-target.json' "$1"
}

_delivery_target_spec_file() {
  printf '%s/spec/delivery-target.json' "$1"
}

_delivery_target_section() {
  local file="$1"

  [[ -f "$file" ]] || return 0
  awk '
    /^##[[:space:]]+Delivery Target[[:space:]]*$/ { capture=1; next }
    capture && /^##[[:space:]]+/ { exit }
    capture { print }
  ' "$file"
}

_delivery_target_markdown_field() {
  local section="$1"
  local label="$2"

  printf '%s\n' "$section" | awk -v label="$label" '
    BEGIN { IGNORECASE=1 }
    {
      line=$0
      sub(/^[[:space:]]*-[[:space:]]*/, "", line)
      sub(/^[*][*]/, "", line)
      pattern="^" label "([*][*])?:[[:space:]]*"
      if (line ~ pattern) {
        sub(pattern, "", line)
        print line
        exit
      }
    }
  '
}

_delivery_target_list_json() {
  local value="${1:-}"

  if [[ -z "${value//[[:space:]]/}" ]]; then
    printf '[]'
    return 0
  fi

  printf '%s\n' "$value" | tr ';' ',' | tr '|' ',' | tr ',' '\n' | jq -Rcs '
    split("\n")
    | map(gsub("^\\s+|\\s+$"; ""))
    | map(select(length > 0))
    | map(select((ascii_downcase | IN("none", "n/a", "na", "not applicable", "not provided")) | not))
  '
}

_delivery_target_first_match() {
  local text="$1"
  shift
  local pair regex value

  for pair in "$@"; do
    regex="${pair%%::*}"
    value="${pair#*::}"
    if printf '%s\n' "$text" | grep -Eqi "$regex"; then
      printf '%s' "$value"
      return 0
    fi
  done
}

_delivery_target_infer_product_type() {
  local text="$1"

  _delivery_target_first_match "$text" \
    'browser game::browser_game' \
    'video game|gameplay|godot|unreal|unity::game' \
    'mobile app|ios|android::mobile_app' \
    'desktop|windows app|electron|tauri|tray icon|system tray::desktop_app' \
    'web app|website|browser|frontend|react|next\.?js::web_app' \
    'cli|command line|terminal|shell command::cli_tool' \
    'library|sdk|package::library' \
    'api|backend|service|server::service'
}

_delivery_target_infer_platforms_json() {
  local text="$1"
  local values

  values=$(
    {
      printf '%s\n' "$text" | grep -Eqi 'windows|win32|powershell' && printf 'windows\n'
      printf '%s\n' "$text" | grep -Eqi 'macos|darwin' && printf 'macos\n'
      printf '%s\n' "$text" | grep -Eqi 'linux|ubuntu' && printf 'linux\n'
      printf '%s\n' "$text" | grep -Eqi 'browser|web app|website' && printf 'browser\n'
      printf '%s\n' "$text" | grep -Eqi 'ios|iphone' && printf 'ios\n'
      printf '%s\n' "$text" | grep -Eqi 'android' && printf 'android\n'
      printf '%s\n' "$text" | grep -Eqi 'local|desktop|machine' && printf 'local_machine\n'
    } | awk '!seen[$0]++'
  )

  if [[ -z "${values//[[:space:]]/}" ]]; then
    printf '["unspecified"]'
    return 0
  fi
  printf '%s\n' "$values" | jq -Rcs 'split("\n") | map(select(length > 0))'
}

_delivery_target_infer_runtimes_json() {
  local text="$1"
  local values

  values=$(
    {
      printf '%s\n' "$text" | grep -Eqi 'electron' && printf 'electron\n'
      printf '%s\n' "$text" | grep -Eqi 'tauri' && printf 'tauri\n'
      printf '%s\n' "$text" | grep -Eqi 'ffmpeg' && printf 'ffmpeg\n'
      printf '%s\n' "$text" | grep -Eqi 'node|npm|bun' && printf 'node\n'
      printf '%s\n' "$text" | grep -Eqi 'python' && printf 'python\n'
      printf '%s\n' "$text" | grep -Eqi 'browser|web app|website' && printf 'browser\n'
      printf '%s\n' "$text" | grep -Eqi 'godot' && printf 'godot\n'
      printf '%s\n' "$text" | grep -Eqi 'unreal' && printf 'unreal_engine\n'
      printf '%s\n' "$text" | grep -Eqi 'unity' && printf 'unity\n'
    } | awk '!seen[$0]++'
  )

  if [[ -z "${values//[[:space:]]/}" ]]; then
    printf '["unspecified"]'
    return 0
  fi
  printf '%s\n' "$values" | jq -Rcs 'split("\n") | map(select(length > 0))'
}

_delivery_target_infer_execution_model() {
  local text="$1"

  _delivery_target_first_match "$text" \
    'backend|server|api|cloud::remote_service' \
    'browser|web app|website::browser_hosted' \
    'desktop|local|windows|ffmpeg|electron|tauri::local_app' \
    'cli|command line|terminal::local_cli' \
    'mobile app|ios|android::mobile_app'
}

_delivery_target_infer_toolchain() {
  local text="$1"

  _delivery_target_first_match "$text" \
    'unreal::Unreal Engine' \
    'godot::Godot' \
    'unity::Unity' \
    'electron::Electron' \
    'tauri::Tauri' \
    'react|vite|next\.?js::Web frontend stack' \
    'python::Python' \
    'node|npm|bun::Node.js'
}

_delivery_target_infer_required_tools_json() {
  local text="$1"
  local values

  values=$(
    {
      printf '%s\n' "$text" | grep -Eqi 'ffmpeg' && printf 'ffmpeg\n'
      printf '%s\n' "$text" | grep -Eqi 'unreal' && printf 'unreal_engine\n'
      printf '%s\n' "$text" | grep -Eqi 'godot' && printf 'godot\n'
      printf '%s\n' "$text" | grep -Eqi 'unity' && printf 'unity\n'
      printf '%s\n' "$text" | grep -Eqi 'node|npm|bun|react|electron' && printf 'node_package_manager\n'
      printf '%s\n' "$text" | grep -Eqi 'python' && printf 'python\n'
      printf '%s\n' "$text" | grep -Eqi 'windows|win32|powershell' && printf 'windows_target_runtime\n'
    } | awk '!seen[$0]++'
  )

  if [[ -z "${values//[[:space:]]/}" ]]; then
    printf '[]'
    return 0
  fi
  printf '%s\n' "$values" | jq -Rcs 'split("\n") | map(select(length > 0))'
}

_delivery_target_infer_proof_environment() {
  local text="$1"

  if printf '%s\n' "$text" | grep -Eqi 'windows|win32|tray icon|system tray|usb|hardware|device|unreal|godot|unity'; then
    printf 'target_runtime_required'
  elif printf '%s\n' "$text" | grep -Eqi 'browser|web app|website'; then
    printf 'browser_runtime_required'
  else
    printf 'local_only'
  fi
}

_delivery_target_explicit_non_goals_json() {
  local development_plan_file="$1"
  local text

  text=$(awk '
    BEGIN { capture=0 }
    /^##[[:space:]]+(Business Requirements|Open Questions|Iteration Review)/ { capture=0 }
    /^##[[:space:]]+(Scope & Timeline|Delivery Target|Technical Requirements)/ { capture=1 }
    capture && /(non-goal|out of scope|do not|avoid|without|wait|no backend|no cloud)/ { print }
  ' "$development_plan_file" 2>/dev/null | head -n 8)

  if [[ -z "${text//[[:space:]]/}" ]]; then
    printf '[]'
    return 0
  fi
  printf '%s\n' "$text" | sed -E 's/^[[:space:]]*[-0-9.]+[[:space:]]*//' | jq -Rcs 'split("\n") | map(select(length > 0))'
}

_delivery_target_open_questions_json() {
  local development_plan_file="$1"

  _assessment_questions_json "$development_plan_file" 2>/dev/null \
    | jq '[.[] | select(.status == "unanswered") | {id, question, scope_impact}]' 2>/dev/null \
    || printf '[]'
}

_delivery_target_write_from_plan() {
  local run_dir="$1"
  local development_plan_file="${run_dir}/development_plan.md"
  local project_context_file="${run_dir}/project_context.md"
  local output_file spec_file section combined_text inferred
  local product_type target_platforms target_platforms_json target_runtimes target_runtimes_json
  local execution_model primary_toolchain required_tools required_tools_json proof_environment
  local first_runnable_workflow deployment_target non_goals non_goals_json assumptions assumptions_json open_questions open_questions_json

  [[ -f "$development_plan_file" ]] || return 1
  output_file="$(_delivery_target_file "$run_dir")"
  spec_file="$(_delivery_target_spec_file "$run_dir")"
  mkdir -p "$(dirname "$output_file")" "$(dirname "$spec_file")"

  section=$(_delivery_target_section "$development_plan_file")
  combined_text=$(
    {
      [[ -f "$project_context_file" ]] && cat "$project_context_file"
      cat "$development_plan_file"
    } 2>/dev/null
  )

  inferred=false
  product_type=$(_delivery_target_markdown_field "$section" "Product Type")
  target_platforms=$(_delivery_target_markdown_field "$section" "Target Platforms")
  target_runtimes=$(_delivery_target_markdown_field "$section" "Target Runtimes")
  execution_model=$(_delivery_target_markdown_field "$section" "Execution Model")
  primary_toolchain=$(_delivery_target_markdown_field "$section" "Primary Toolchain")
  required_tools=$(_delivery_target_markdown_field "$section" "Required Tools")
  proof_environment=$(_delivery_target_markdown_field "$section" "Proof Environment")
  [[ -z "$proof_environment" ]] && proof_environment=$(_delivery_target_markdown_field "$section" "Proof Mode")
  first_runnable_workflow=$(_delivery_target_markdown_field "$section" "First Runnable Workflow")
  deployment_target=$(_delivery_target_markdown_field "$section" "Deployment Target")
  non_goals=$(_delivery_target_markdown_field "$section" "Explicit Non-Goals")
  assumptions=$(_delivery_target_markdown_field "$section" "Assumptions")
  open_questions=$(_delivery_target_markdown_field "$section" "Open Questions")

  if [[ -z "${product_type//[[:space:]]/}" ]]; then
    inferred=true
    product_type=$(_delivery_target_infer_product_type "$combined_text")
  fi
  [[ -z "${product_type//[[:space:]]/}" ]] && product_type="unspecified_app"

  if [[ -z "${target_platforms//[[:space:]]/}" ]]; then
    inferred=true
    target_platforms_json=$(_delivery_target_infer_platforms_json "$combined_text")
  else
    target_platforms_json=$(_delivery_target_list_json "$target_platforms")
  fi

  if [[ -z "${target_runtimes//[[:space:]]/}" ]]; then
    inferred=true
    target_runtimes_json=$(_delivery_target_infer_runtimes_json "$combined_text")
  else
    target_runtimes_json=$(_delivery_target_list_json "$target_runtimes")
  fi

  if [[ -z "${execution_model//[[:space:]]/}" ]]; then
    inferred=true
    execution_model=$(_delivery_target_infer_execution_model "$combined_text")
  fi
  [[ -z "${execution_model//[[:space:]]/}" ]] && execution_model="unspecified"

  if [[ -z "${primary_toolchain//[[:space:]]/}" ]]; then
    inferred=true
    primary_toolchain=$(_delivery_target_infer_toolchain "$combined_text")
  fi
  [[ -z "${primary_toolchain//[[:space:]]/}" ]] && primary_toolchain="unspecified"

  if [[ -z "${required_tools//[[:space:]]/}" ]]; then
    required_tools_json=$(_delivery_target_infer_required_tools_json "$combined_text")
  else
    required_tools_json=$(_delivery_target_list_json "$required_tools")
  fi

  if [[ -z "${proof_environment//[[:space:]]/}" ]]; then
    proof_environment=$(_delivery_target_infer_proof_environment "$combined_text")
  fi
  [[ -z "${first_runnable_workflow//[[:space:]]/}" ]] && first_runnable_workflow="not_specified"
  [[ -z "${deployment_target//[[:space:]]/}" ]] && deployment_target="not_specified"

  if [[ -z "${non_goals//[[:space:]]/}" ]]; then
    non_goals_json=$(_delivery_target_explicit_non_goals_json "$development_plan_file")
  else
    non_goals_json=$(_delivery_target_list_json "$non_goals")
  fi
  assumptions_json=$(_delivery_target_list_json "$assumptions")
  if [[ -z "${open_questions//[[:space:]]/}" ]]; then
    open_questions_json=$(_delivery_target_open_questions_json "$development_plan_file")
  else
    open_questions_json=$(_delivery_target_list_json "$open_questions")
  fi

  jq -n \
    --arg status "validated" \
    --arg development_plan_file "$development_plan_file" \
    --arg project_context_file "$project_context_file" \
    --argjson inferred "$inferred" \
    --arg product_type "$product_type" \
    --argjson target_platforms "$target_platforms_json" \
    --argjson target_runtimes "$target_runtimes_json" \
    --arg execution_model "$execution_model" \
    --arg primary_toolchain "$primary_toolchain" \
    --argjson required_tools "$required_tools_json" \
    --arg proof_environment "$proof_environment" \
    --arg first_runnable_workflow "$first_runnable_workflow" \
    --arg deployment_target "$deployment_target" \
    --argjson explicit_non_goals "$non_goals_json" \
    --argjson assumptions "$assumptions_json" \
    --argjson open_questions "$open_questions_json" \
    '{
      schema_version: 1,
      status: $status,
      source: {
        development_plan_file: $development_plan_file,
        project_context_file: $project_context_file,
        inferred_from_plan: $inferred
      },
      product_type: $product_type,
      target_platforms: $target_platforms,
      target_runtimes: $target_runtimes,
      execution_model: $execution_model,
      primary_toolchain: $primary_toolchain,
      required_tools: $required_tools,
      proof_environment: $proof_environment,
      first_runnable_workflow: $first_runnable_workflow,
      deployment_target: $deployment_target,
      explicit_non_goals: $explicit_non_goals,
      assumptions: $assumptions,
      open_questions: $open_questions
    }' > "$output_file"

  cp "$output_file" "$spec_file"
}

_delivery_target_sync_for_assessment() {
  local run_dir="$1"
  local development_plan_file="${run_dir}/development_plan.md"

  if _assessment_is_delegatable "$development_plan_file"; then
    _delivery_target_write_from_plan "$run_dir"
    return 0
  fi

  rm -f "$(_delivery_target_file "$run_dir")" "$(_delivery_target_spec_file "$run_dir")"
}

_delivery_target_is_validated() {
  local file="$1"

  [[ -f "$file" ]] || return 1
  jq -e '
    type == "object"
    and .schema_version == 1
    and .status == "validated"
    and ((.product_type // "") | type == "string" and length > 0)
    and ((.target_platforms // []) | type == "array" and length > 0)
    and ((.target_runtimes // []) | type == "array" and length > 0)
    and ((.execution_model // "") | type == "string" and length > 0)
    and ((.primary_toolchain // "") | type == "string" and length > 0)
    and ((.required_tools // []) | type == "array")
    and ((.proof_environment // "") | type == "string" and length > 0)
    and ((.first_runnable_workflow // "") | type == "string" and length > 0)
    and ((.explicit_non_goals // []) | type == "array")
    and ((.assumptions // []) | type == "array")
    and ((.open_questions // []) | type == "array")
  ' "$file" >/dev/null 2>&1
}

_delivery_target_require_validated() {
  local run_dir="$1"
  local file="$(_delivery_target_file "$run_dir")"
  local spec_file="$(_delivery_target_spec_file "$run_dir")"

  if [[ ! -f "$file" && -f "${run_dir}/development_plan.md" ]] && _assessment_is_delegatable "${run_dir}/development_plan.md"; then
    _delivery_target_write_from_plan "$run_dir"
  fi

  if ! _delivery_target_is_validated "$file"; then
    _error "Missing or invalid delivery-target.json in run ${RUN_ID}. Continue with: lumberhack resume ${RUN_ID}"
  fi

  mkdir -p "$(dirname "$spec_file")"
  cp "$file" "$spec_file"
  printf '%s' "$file"
}

_delivery_target_prompt_markdown() {
  local run_dir="$1"
  local file="$(_delivery_target_file "$run_dir")"

  [[ -f "$file" ]] || return 0
  jq -r '
    "- Product type: \(.product_type)",
    "- Target platforms: \((.target_platforms // []) | join(", "))",
    "- Target runtimes: \((.target_runtimes // []) | join(", "))",
    "- Execution model: \(.execution_model)",
    "- Primary toolchain: \(.primary_toolchain)",
    "- Required tools: \((.required_tools // []) | if length == 0 then "none recorded" else join(", ") end)",
    "- Proof environment: \(.proof_environment)",
    "- First runnable workflow: \(.first_runnable_workflow)",
    "- Deployment target: \(.deployment_target)",
    "- Explicit non-goals: \((.explicit_non_goals // []) | if length == 0 then "none recorded" else join("; ") end)",
    "- Assumptions: \((.assumptions // []) | if length == 0 then "none recorded" else join("; ") end)"
  ' "$file" 2>/dev/null || true
}
