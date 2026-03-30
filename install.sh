#!/usr/bin/env bash
set -euo pipefail

# Opus Guard Installer
# Installs agent files + hook + settings.json matchers for Claude Code.
# Safe: backs up settings.json before modifying, never overwrites existing agents/hooks.

CLAUDE_DIR="$HOME/.claude"
AGENTS_DIR="$CLAUDE_DIR/agents"
HOOKS_DIR="$CLAUDE_DIR/hooks"
SETTINGS_FILE="$CLAUDE_DIR/settings.json"
BACKUP_FILE="$CLAUDE_DIR/settings.json.opus-guard-backup"

# Colors (skip if not a terminal)
if [ -t 1 ]; then
  GREEN='\033[0;32m'; YELLOW='\033[0;33m'; RED='\033[0;31m'; NC='\033[0m'
else
  GREEN=''; YELLOW=''; RED=''; NC=''
fi

info()  { echo -e "${GREEN}[+]${NC} $1"; }
warn()  { echo -e "${YELLOW}[!]${NC} $1"; }
error() { echo -e "${RED}[x]${NC} $1"; }

# --- Resolve script directory (works for both git clone and curl pipe) ---
if [ -f "${BASH_SOURCE[0]:-}" ]; then
  SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
else
  # Running via curl pipe — download files to temp dir
  SCRIPT_DIR="$(mktemp -d)"
  REMOTE_BASE="https://raw.githubusercontent.com/kastelldev/opus-guard/main"
  info "Downloading files..."
  curl -fsSL "$REMOTE_BASE/agents/Explore.md" -o "$SCRIPT_DIR/Explore.md"
  curl -fsSL "$REMOTE_BASE/agents/researcher.md" -o "$SCRIPT_DIR/researcher.md"
  curl -fsSL "$REMOTE_BASE/agents/general-purpose.md" -o "$SCRIPT_DIR/general-purpose.md"
  curl -fsSL "$REMOTE_BASE/agents/coder.md" -o "$SCRIPT_DIR/coder.md"
  curl -fsSL "$REMOTE_BASE/hooks/agent-model-guard.js" -o "$SCRIPT_DIR/agent-model-guard.js"
  CURL_MODE=true
fi

echo ""
echo "  Opus Guard Installer"
echo "  ====================="
echo "  Routes research agents to Sonnet, keeps code writing on Opus."
echo "  Saves ~2.7x tokens on research tasks."
echo ""

# --- Step 1: Create directories ---
mkdir -p "$AGENTS_DIR" "$HOOKS_DIR"
info "Directories ready: $AGENTS_DIR, $HOOKS_DIR"

# --- Step 2: Copy agent files (skip if exists) ---
AGENTS=("Explore.md" "researcher.md" "general-purpose.md" "coder.md")
if [ "${CURL_MODE:-false}" = true ]; then
  AGENT_SRC="$SCRIPT_DIR"
else
  AGENT_SRC="$SCRIPT_DIR/agents"
fi

SKIPPED=0
for agent in "${AGENTS[@]}"; do
  if [ -f "$AGENTS_DIR/$agent" ]; then
    warn "Agent already exists, skipping: $agent (your custom version is preserved)"
    SKIPPED=$((SKIPPED + 1))
  else
    cp "$AGENT_SRC/$agent" "$AGENTS_DIR/$agent"
    info "Installed agent: $agent"
  fi
done
if [ "$SKIPPED" -gt 0 ]; then
  echo "  Tip: Review skipped agents at $AGENTS_DIR/ to ensure model is set to sonnet."
fi

# --- Step 3: Copy hook file (skip if exists) ---
if [ "${CURL_MODE:-false}" = true ]; then
  HOOK_SRC="$SCRIPT_DIR/agent-model-guard.js"
else
  HOOK_SRC="$SCRIPT_DIR/hooks/agent-model-guard.js"
fi

if [ -f "$HOOKS_DIR/agent-model-guard.js" ]; then
  warn "Hook already exists, skipping: agent-model-guard.js"
else
  cp "$HOOK_SRC" "$HOOKS_DIR/agent-model-guard.js"
  info "Installed hook: agent-model-guard.js"
fi

# --- Step 4: Merge settings.json (safe — backup first, add only missing matchers) ---
HOOK_CMD="node ~/.claude/hooks/agent-model-guard.js"
MATCHERS=("Agent" "WebFetch" "WebSearch")

if [ ! -f "$SETTINGS_FILE" ]; then
  # No settings.json — create fresh
  cat > "$SETTINGS_FILE" << 'SETTINGS_EOF'
{
  "hooks": {
    "PreToolUse": [
      {
        "matcher": "Agent",
        "hooks": [{ "type": "command", "command": "node ~/.claude/hooks/agent-model-guard.js" }]
      },
      {
        "matcher": "WebFetch",
        "hooks": [{ "type": "command", "command": "node ~/.claude/hooks/agent-model-guard.js" }]
      },
      {
        "matcher": "WebSearch",
        "hooks": [{ "type": "command", "command": "node ~/.claude/hooks/agent-model-guard.js" }]
      }
    ]
  }
}
SETTINGS_EOF
  info "Created settings.json with hook matchers"
else
  # settings.json exists — backup and merge
  cp "$SETTINGS_FILE" "$BACKUP_FILE"
  info "Backed up settings.json to $BACKUP_FILE"

  # Check if node is available for JSON merge
  if command -v node &>/dev/null; then
    SETTINGS_PATH="$SETTINGS_FILE" node -e '
      const fs = require("fs");
      const settingsPath = process.env.SETTINGS_PATH;
      const settings = JSON.parse(fs.readFileSync(settingsPath, "utf8"));

      if (!settings.hooks) settings.hooks = {};
      if (!settings.hooks.PreToolUse) settings.hooks.PreToolUse = [];

      const matchers = ["Agent", "WebFetch", "WebSearch"];
      const hookCmd = "node ~/.claude/hooks/agent-model-guard.js";
      let added = 0;

      for (const matcher of matchers) {
        const exists = settings.hooks.PreToolUse.some(entry =>
          entry.matcher === matcher &&
          entry.hooks?.some(h => h.command?.includes("agent-model-guard"))
        );
        if (!exists) {
          settings.hooks.PreToolUse.push({
            matcher,
            hooks: [{ type: "command", command: hookCmd }]
          });
          added++;
        }
      }

      fs.writeFileSync(settingsPath, JSON.stringify(settings, null, 2) + "\n");
      console.log(added > 0 ? "added:" + added : "already_configured");
    ' 2>/dev/null
    MERGE_RESULT=$?
    if [ $MERGE_RESULT -eq 0 ]; then
      info "Settings.json matchers merged successfully"
    else
      error "Failed to merge settings.json — please add matchers manually"
    fi
  else
    error "Node.js not found — cannot merge settings.json automatically."
    echo "  Please add the following matchers manually to ~/.claude/settings.json"
    echo "  under hooks.PreToolUse: Agent, WebFetch, WebSearch"
    echo "  See README.md for the full JSON block."
  fi
fi

# --- Cleanup temp dir if curl mode ---
if [ "${CURL_MODE:-false}" = true ]; then
  rm -rf "$SCRIPT_DIR"
fi

# --- Done ---
echo ""
info "Opus Guard installed successfully!"
echo ""
echo "  Next steps:"
echo "    1. Restart Claude Code (close and reopen)"
echo "    2. Add delegation rules to your CLAUDE.md (optional but recommended):"
echo ""
echo "       ## Subagent Delegation Rules"
echo "       - Web research -> Agent(subagent_type: \"researcher\", model: \"sonnet\")"
echo "       - Large codebase scan (5+ files) -> Agent(subagent_type: \"Explore\", model: \"sonnet\")"
echo "       - Simple reads (2-3 files) -> do directly, no subagent needed"
echo ""
echo "  To uninstall: bash <(curl -fsSL https://raw.githubusercontent.com/kastelldev/opus-guard/main/uninstall.sh)"
echo ""
