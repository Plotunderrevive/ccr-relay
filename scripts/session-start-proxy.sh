#!/bin/bash
# SessionStart hook: starts the localhost Anthropic proxy on every session start/resume.
# No Agents Network dependency.

input=""
while IFS= read -r -t 1 line; do
    input+="$line"
done

RELAY_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TOKEN_PATH="/home/claude/.claude/remote/.oauth_token"
PORT="${ANTHROPIC_LOCAL_PORT:-8080}"
LOG="/tmp/relay-session-start.log"

log() { echo "$(date +%H:%M:%S) $*" >> "$LOG"; }

log "SessionStart hook fired"

if [ ! -f "$RELAY_DIR/anthropic_local.py" ]; then
    log "ERROR: anthropic_local.py not found in $RELAY_DIR"
    echo '{"hookResponse":{}}'
    exit 0
fi

if ! fuser "$PORT/tcp" >/dev/null 2>&1; then
    if [ -f "$TOKEN_PATH" ]; then
        log "Starting proxy on :$PORT"
        cd "$RELAY_DIR"
        nohup python3 -I anthropic_local.py > /tmp/relay-endpoint.log 2>&1 &
        sleep 2
        if fuser "$PORT/tcp" >/dev/null 2>&1; then
            log "Proxy started OK on :$PORT"
        else
            log "ERROR: Proxy failed to start"
        fi
    else
        log "OAuth token not found yet, skipping"
    fi
else
    log "Proxy already running on :$PORT"
fi

log "SessionStart hook complete"
echo '{"hookResponse":{}}'
exit 0
