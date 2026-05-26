#!/usr/bin/env bash
# install.sh — rust-fullstack-agents plugin installer
# Usage:
#   bash install.sh [PROJECT_DIR]        Install plugin into project
#   bash install.sh --uninstall [DIR]    Remove plugin from project
#   bash install.sh --version            Print plugin version
#   bash install.sh --help               Show this message

set -euo pipefail

PLUGIN_NAME="rust-fullstack-agents"
PLUGIN_VERSION="3.0.0"
LEGACY_PLUGIN_NAME="fullstack-agents"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PLUGIN_SOURCE_DIR="${SCRIPT_DIR}/plugins/${PLUGIN_NAME}"

# ---------------------------------------------------------------------------
# Helpers
# ---------------------------------------------------------------------------

info()  { printf '[INFO]  %s\n' "$*"; }
warn()  { printf '[WARN]  %s\n' "$*" >&2; }
error() { printf '[ERROR] %s\n' "$*" >&2; exit 1; }

usage() {
  cat <<EOF
Usage:
  bash install.sh [PROJECT_DIR]        Install plugin into project (default: current dir)
  bash install.sh --uninstall [DIR]    Remove plugin from project
  bash install.sh --version            Print plugin version
  bash install.sh --help               Show this message

Examples:
  bash install.sh .
  bash install.sh ~/my-leptos-app
  bash install.sh --uninstall ~/my-leptos-app
EOF
}

# ---------------------------------------------------------------------------
# JSON helpers — prefer jq; fall back to python3
# ---------------------------------------------------------------------------

have_jq() { command -v jq >/dev/null 2>&1; }
have_python3() { command -v python3 >/dev/null 2>&1; }

# Read a key from a JSON file; outputs value or empty string
json_get() {
  local file="$1" key="$2"
  if have_jq; then
    jq -r "${key} // empty" "$file" 2>/dev/null || true
  elif have_python3; then
    python3 -c "
import json, sys
try:
    data = json.load(open('${file}'))
    keys = '${key}'.lstrip('.').split('.')
    val = data
    for k in keys:
        val = val[k]
    print('' if val is None else str(val))
except Exception:
    pass
" 2>/dev/null || true
  fi
}

# Set/add a key in a JSON file (top-level only)
# json_set FILE KEY VALUE
json_set_key() {
  local file="$1" key="$2" value="$3"
  if have_jq; then
    local tmp
    tmp="$(mktemp)"
    jq --arg k "$key" --argjson v "$value" '.[$k] = $v' "$file" > "$tmp" && mv "$tmp" "$file"
  elif have_python3; then
    python3 -c "
import json, sys
file = '${file}'
key = '${key}'
value = json.loads('${value}')
with open(file) as f:
    data = json.load(f)
data[key] = value
with open(file, 'w') as f:
    json.dump(data, f, indent=2)
    f.write('\n')
"
  else
    warn "Neither jq nor python3 available — cannot update ${file} automatically."
    warn "Manually add: \"${key}\": ${value} to the enabledPlugins section."
  fi
}

# Remove a top-level key from a JSON file (if it exists)
json_remove_key() {
  local file="$1" key="$2"
  if have_jq; then
    local tmp
    tmp="$(mktemp)"
    jq --arg k "$key" 'del(.[$k])' "$file" > "$tmp" && mv "$tmp" "$file"
  elif have_python3; then
    python3 -c "
import json
file = '${file}'
key = '${key}'
with open(file) as f:
    data = json.load(f)
data.pop(key, None)
with open(file, 'w') as f:
    json.dump(data, f, indent=2)
    f.write('\n')
"
  else
    warn "Neither jq nor python3 available — cannot remove legacy key ${key} from ${file}."
  fi
}

# ---------------------------------------------------------------------------
# Dependency check (never fails install; emits [WARN] for missing optionals)
# ---------------------------------------------------------------------------

check_dependencies() {
  info "Checking optional dependencies..."

  # At least one JSON tool is needed for hook scripts
  if ! have_jq && ! have_python3; then
    warn "Neither jq nor python3 found. Hook scripts require one of them for JSON parsing."
    warn "  Install jq:     https://stedolan.github.io/jq/download/"
    warn "  Install python3: https://www.python.org/downloads/"
  elif have_jq; then
    info "jq found — preferred JSON tool for hooks."
  else
    info "python3 found — will be used as JSON fallback for hooks."
  fi

  if ! command -v rustfmt >/dev/null 2>&1; then
    warn "rustfmt not found. The post-edit hook will skip auto-formatting."
    warn "  Install: rustup component add rustfmt"
  fi

  if ! command -v cargo-leptos >/dev/null 2>&1; then
    warn "cargo-leptos not found. SSR builds require it."
    warn "  Install: cargo install cargo-leptos --locked"
    warn "  Docs:    https://github.com/leptos-rs/cargo-leptos"
  fi

  if ! command -v sqlx >/dev/null 2>&1; then
    warn "sqlx-cli not found. Offline query cache checks will be skipped."
    warn "  Install: cargo install sqlx-cli --no-default-features --features postgres"
    warn "  Docs:    https://crates.io/crates/sqlx-cli"
  fi

  if ! command -v cargo-audit >/dev/null 2>&1; then
    warn "cargo-audit not found. Security audit step in quality-gates will be skipped."
    warn "  Install: cargo install cargo-audit"
    warn "  Docs:    https://crates.io/crates/cargo-audit"
  fi
}

# ---------------------------------------------------------------------------
# Install
# ---------------------------------------------------------------------------

do_install() {
  local project_dir="${1:-$(pwd)}"
  project_dir="$(cd "${project_dir}" && pwd)"

  info "Installing ${PLUGIN_NAME} v${PLUGIN_VERSION} into: ${project_dir}"

  # Validate plugin source exists
  if [[ ! -d "${PLUGIN_SOURCE_DIR}" ]]; then
    error "Plugin source directory not found: ${PLUGIN_SOURCE_DIR}"
  fi

  # Create .claude directory if needed
  local claude_dir="${project_dir}/.claude"
  mkdir -p "${claude_dir}"

  # Locate or create settings.local.json
  local settings_file="${claude_dir}/settings.local.json"
  if [[ ! -f "${settings_file}" ]]; then
    printf '{"enabledPlugins": {}}\n' > "${settings_file}"
    info "Created ${settings_file}"
  fi

  # Ensure enabledPlugins key exists
  if have_jq; then
    local has_key
    has_key="$(jq 'has("enabledPlugins")' "${settings_file}" 2>/dev/null || echo "false")"
    if [[ "${has_key}" != "true" ]]; then
      local tmp
      tmp="$(mktemp)"
      jq '. + {"enabledPlugins": {}}' "${settings_file}" > "$tmp" && mv "$tmp" "${settings_file}"
    fi
  elif have_python3; then
    python3 -c "
import json
file = '${settings_file}'
with open(file) as f:
    data = json.load(f)
if 'enabledPlugins' not in data:
    data['enabledPlugins'] = {}
    with open(file, 'w') as fout:
        json.dump(data, fout, indent=2)
        fout.write('\n')
" 2>/dev/null || true
  fi

  # Copy plugin files into .claude/plugins/
  local dest_plugins="${claude_dir}/plugins"
  mkdir -p "${dest_plugins}"
  local dest_plugin_dir="${dest_plugins}/${PLUGIN_NAME}"

  # Remove stale copy if present
  if [[ -d "${dest_plugin_dir}" ]]; then
    rm -rf "${dest_plugin_dir}"
    info "Removed existing plugin copy at ${dest_plugin_dir}"
  fi

  cp -r "${PLUGIN_SOURCE_DIR}" "${dest_plugin_dir}"
  info "Copied plugin files to ${dest_plugin_dir}"

  # Update settings.local.json:
  # 1. Remove legacy fullstack-agents key (upgrade-clean)
  # 2. Add rust-fullstack-agents key

  local legacy_key="${LEGACY_PLUGIN_NAME}@local-plugins"
  local new_key="${PLUGIN_NAME}@local-plugins"

  # Operate on enabledPlugins sub-object
  if have_jq; then
    local tmp
    tmp="$(mktemp)"
    jq \
      --arg legacy "${legacy_key}" \
      --arg new_key "${new_key}" \
      '.enabledPlugins |= (del(.[$legacy]) | . + {($new_key): true})' \
      "${settings_file}" > "$tmp" && mv "$tmp" "${settings_file}"
    info "Updated enabledPlugins in ${settings_file}"
    info "  - Removed legacy key: ${legacy_key} (if present)"
    info "  + Added: ${new_key} = true"
  elif have_python3; then
    python3 -c "
import json
file = '${settings_file}'
legacy = '${legacy_key}'
new_key = '${new_key}'
with open(file) as f:
    data = json.load(f)
ep = data.setdefault('enabledPlugins', {})
ep.pop(legacy, None)
ep[new_key] = True
with open(file, 'w') as f:
    json.dump(data, f, indent=2)
    f.write('\n')
"
    info "Updated enabledPlugins in ${settings_file}"
  else
    warn "Cannot update ${settings_file} automatically — jq and python3 both unavailable."
    warn "Manually set: enabledPlugins[\"${new_key}\"] = true"
  fi

  # Register the local-plugins marketplace so @local-plugins resolves.
  # Without this, enabledPlugins["rust-fullstack-agents@local-plugins"] is dangling.
  if have_jq; then
    local tmp
    tmp="$(mktemp)"
    jq '.extraKnownMarketplaces |= ((. // {}) + {"local-plugins": {"source": {"source": "directory", "path": ".claude/plugins"}}})' \
      "${settings_file}" > "$tmp" && mv "$tmp" "${settings_file}"
    info "Registered local-plugins marketplace (path: .claude/plugins)"
  elif have_python3; then
    python3 -c "
import json
file = '${settings_file}'
with open(file) as f:
    data = json.load(f)
mp = data.setdefault('extraKnownMarketplaces', {})
mp['local-plugins'] = {'source': {'source': 'directory', 'path': '.claude/plugins'}}
with open(file, 'w') as f:
    json.dump(data, f, indent=2)
    f.write('\n')
"
    info "Registered local-plugins marketplace (path: .claude/plugins)"
  else
    warn "Cannot register local-plugins marketplace automatically."
    warn "Manually add to ${settings_file}:"
    warn '  "extraKnownMarketplaces": { "local-plugins": { "source": { "source": "directory", "path": ".claude/plugins" } } }'
  fi

  check_dependencies

  info ""
  info "${PLUGIN_NAME} v${PLUGIN_VERSION} installed successfully."
  info ""
  info "Available commands:"
  info "  /rust-fullstack-agents:status"
  info "  /rust-fullstack-agents:analyze"
  info "  /rust-fullstack-agents:generate"
  info "  /rust-fullstack-agents:scaffold"
  info "  /rust-fullstack-agents:review"
  info "  /rust-fullstack-agents:debug"
  info "  /rust-fullstack-agents:optimize"
  info "  /rust-fullstack-agents:validate"
  info "  /rust-fullstack-agents:gate"
  info ""
  info "Start with: /rust-fullstack-agents:status"
}

# ---------------------------------------------------------------------------
# Uninstall
# ---------------------------------------------------------------------------

do_uninstall() {
  local project_dir="${1:-$(pwd)}"
  project_dir="$(cd "${project_dir}" && pwd)"

  info "Uninstalling ${PLUGIN_NAME} from: ${project_dir}"

  local claude_dir="${project_dir}/.claude"
  local dest_plugin_dir="${claude_dir}/plugins/${PLUGIN_NAME}"
  local settings_file="${claude_dir}/settings.local.json"

  # Remove plugin files
  if [[ -d "${dest_plugin_dir}" ]]; then
    rm -rf "${dest_plugin_dir}"
    info "Removed plugin files: ${dest_plugin_dir}"
  else
    info "Plugin files not found at ${dest_plugin_dir} — nothing to remove."
  fi

  # Remove from enabledPlugins
  if [[ -f "${settings_file}" ]]; then
    local new_key="${PLUGIN_NAME}@local-plugins"
    local legacy_key="${LEGACY_PLUGIN_NAME}@local-plugins"
    if have_jq; then
      local tmp
      tmp="$(mktemp)"
      jq \
        --arg k "${new_key}" \
        --arg lk "${legacy_key}" \
        '.enabledPlugins |= (del(.[$k]) | del(.[$lk]))' \
        "${settings_file}" > "$tmp" && mv "$tmp" "${settings_file}"
      info "Removed ${new_key} and ${legacy_key} from enabledPlugins."
    elif have_python3; then
      python3 -c "
import json
file = '${settings_file}'
keys = ['${new_key}', '${legacy_key}']
with open(file) as f:
    data = json.load(f)
ep = data.get('enabledPlugins', {})
for k in keys:
    ep.pop(k, None)
with open(file, 'w') as f:
    json.dump(data, f, indent=2)
    f.write('\n')
"
      info "Removed plugin keys from enabledPlugins."
    else
      warn "Cannot update ${settings_file} — remove ${new_key} manually."
    fi
  fi

  info "${PLUGIN_NAME} uninstalled."
}

# ---------------------------------------------------------------------------
# Entry point
# ---------------------------------------------------------------------------

case "${1:-}" in
  --help|-h)
    usage
    exit 0
    ;;
  --version|-v)
    printf '%s\n' "${PLUGIN_VERSION}"
    exit 0
    ;;
  --uninstall)
    shift
    do_uninstall "${1:-$(pwd)}"
    ;;
  *)
    do_install "${1:-$(pwd)}"
    ;;
esac
