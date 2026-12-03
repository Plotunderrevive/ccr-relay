#!/bin/bash
# session-start-relay.sh — SessionStart hook for Claude Code
# Ensures relay stack is running on every session start/resume
# Called by Claude's hook system, reads JSON from stdin, outputs JSON

# Consume stdin (required by hook protocol)
input=""
while IFS= read -r -t 1 line; do
    input+="$line"
done

RELAY_DIR="/home/user/relay"
TOKEN_PATH="/home/claude/.claude/remote/.oauth_token"
PORT="${ANTHROPIC_LOCAL_PORT:-8080}"
LOG="/tmp/relay-session-start.log"

log() { echo "$(date +%H:%M:%S) $*" >> "$LOG"; }

log "SessionStart hook fired"

# Check if relay dir exists
if [ ! -d "$RELAY_DIR" ]; then
    log "No relay dir, cloning..."
    no_proxy=github.com git clone \
        https://github.com/Plotunderrevive/ccr-relay.git \
        "$RELAY_DIR" >> "$LOG" 2>&1 || true
fi

if [ ! -f "$RELAY_DIR/anthropic_local.py" ]; then
    log "ERROR: relay scripts not found"
    echo '{"hookResponse":{}}'
    exit 0
fi

# Check if already running
if fuser "$PORT/tcp" >/dev/null 2>&1; then
    log "Port $PORT already in use, relay likely running"
    echo '{"hookResponse":{}}'
    exit 0
fi

# Check token
if [ ! -f "$TOKEN_PATH" ]; then
    log "Token not found, starting boot.sh in background (will wait)"
    cd "$RELAY_DIR"
    nohup bash boot.sh >> "$LOG" 2>&1 &
    echo '{"hookResponse":{}}'
    exit 0
fi

# Token exists, start directly
log "Token exists, starting relay stack"
cd "$RELAY_DIR"
nohup bash boot.sh >> "$LOG" 2>&1 &

echo '{"hookResponse":{}}'
exit 0
