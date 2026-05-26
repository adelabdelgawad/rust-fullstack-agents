#!/usr/bin/env bash
# lib.sh — shared helpers for rust-fullstack-agents hooks.
# Sourced by other hook scripts; do not execute directly.
set -euo pipefail

# ---------------------------------------------------------------------------
# json_get_field FIELD JSON_STRING
#   Extract a (possibly dotted) field from a JSON string.
#   - $1: field path in jq dot-notation, e.g. "tool_input.file_path"
#   - $2: the JSON string (pass HOOK_INPUT or any JSON string)
#   Outputs the value or empty string if missing.
# ---------------------------------------------------------------------------
json_get_field() {
    local field="${1:-}"
    local json_str="${2:-}"

    if [ -z "$json_str" ]; then
        echo ""
        return 0
    fi

    # Build a jq path expression: "foo.bar" -> ".foo.bar // empty"
    local jq_path=".${field} // \"\""

    if command -v jq >/dev/null 2>&1; then
        printf '%s' "$json_str" | jq -r "$jq_path" 2>/dev/null || echo ""
    else
        # python3 fallback: walk the path step by step
        python3 - "$field" "$json_str" <<'PYEOF'
import sys, json

field_path = sys.argv[1]
json_str   = sys.argv[2]

try:
    obj = json.loads(json_str)
    for key in field_path.split("."):
        if isinstance(obj, dict) and key in obj:
            obj = obj[key]
        else:
            obj = None
            break
    if obj is None:
        print("", end="")
    else:
        print(str(obj) if not isinstance(obj, (dict, list)) else json.dumps(obj), end="")
except Exception:
    print("", end="")
PYEOF
    fi
}

# ---------------------------------------------------------------------------
# read_hook_stdin
#   Slurp all of stdin into the global variable HOOK_INPUT.
# ---------------------------------------------------------------------------
read_hook_stdin() {
    HOOK_INPUT="$(cat)"
}

# ---------------------------------------------------------------------------
# is_rust_path PATH
#   Return 0 if PATH matches a Rust/Leptos/SQLx project file pattern.
#   Return 1 otherwise.
# ---------------------------------------------------------------------------
is_rust_path() {
    local path="${1:-}"
    if [ -z "$path" ]; then
        return 1
    fi

    case "$path" in
        *.rs)                    return 0 ;;
        */Cargo.toml)            return 0 ;;
        Cargo.toml)              return 0 ;;
        */Cargo.lock)            return 0 ;;
        Cargo.lock)              return 0 ;;
        */migrations/*.sql)      return 0 ;;
        migrations/*.sql)        return 0 ;;
        */.sqlx/*)               return 0 ;;
        .sqlx/*)                 return 0 ;;
        */leptos.toml)           return 0 ;;
        leptos.toml)             return 0 ;;
        */cargo-leptos.toml)     return 0 ;;
        cargo-leptos.toml)       return 0 ;;
        rust-toolchain)          return 0 ;;
        rust-toolchain.toml)     return 0 ;;
        */rust-toolchain)        return 0 ;;
        */rust-toolchain.toml)   return 0 ;;
        *)                       return 1 ;;
    esac
}

# ---------------------------------------------------------------------------
# transcript_has_skill TRANSCRIPT_PATH SKILL_NAME
#   Search the JSONL transcript for Skill tool calls naming SKILL_NAME.
#   Transcript JSONL structure (verified against real transcripts):
#     message.content[].name = "Skill"
#     message.content[].input.skill = "plugin:skill-name"
#   Return 0 if found, 1 if not found or transcript unavailable.
# ---------------------------------------------------------------------------
transcript_has_skill() {
    local transcript="${1:-}"
    local skill_name="${2:-}"

    if [ -z "$transcript" ] || [ ! -f "$transcript" ]; then
        return 1
    fi

    # Lines containing "Skill" tool invocations also contain the skill name
    # in the "input":{"skill":"..."} field. A single grep for both substrings
    # on the same line is sufficient and false-positives are negligible given
    # the specificity of Rust skill names.
    if grep -F "\"Skill\"" "$transcript" 2>/dev/null | grep -qF "$skill_name"; then
        return 0
    fi
    return 1
}

# ---------------------------------------------------------------------------
# state_dir
#   Echo the per-plugin state directory path and ensure it exists.
# ---------------------------------------------------------------------------
state_dir() {
    local dir="${CLAUDE_PLUGIN_DATA:-/tmp/claude-plugin-data}/rust-fullstack-agents"
    mkdir -p "$dir"
    echo "$dir"
}
