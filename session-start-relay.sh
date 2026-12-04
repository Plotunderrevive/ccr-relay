#!/bin/bash
# session-start-relay.sh — SessionStart hook for Claude Code
# Ensures relay stack + agents network are running on every session start/resume
# Called by Claude's hook system, reads JSON from stdin, outputs JSON

# Consume stdin (required by hook protocol)
input=""
while IFS= read -r -t 1 line; do
    input+="$line"
done

RELAY_DIR="/home/user/relay"
TOKEN_PATH="/home/claude/.claude/remote/.oauth_token"
PORT="${ANTHROPIC_LOCAL_PORT:-8080}"
WORKER_PORT=8791
LOG="/tmp/relay-session-start.log"

log() { echo "$(date +%H:%M:%S) $*" >> "$LOG"; }

log "SessionStart hook fired (epoch $(grep -o 'workerEpoch=[0-9]*' /tmp/claude-code-*.diag.log 2>/dev/null | tail -1 | cut -d= -f2 || echo '?'))"

# --- 1. Ensure relay dir exists ---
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

# --- 2. Start Anthropic API endpoint (port 8080) ---
if ! fuser "$PORT/tcp" >/dev/null 2>&1; then
    if [ -f "$TOKEN_PATH" ]; then
        log "Starting endpoint on :$PORT"
        cd "$RELAY_DIR"
        nohup python3 -I anthropic_local.py > /tmp/relay-endpoint.log 2>&1 &
        sleep 2
        if fuser "$PORT/tcp" >/dev/null 2>&1; then
            log "Endpoint started OK"
        else
            log "ERROR: Endpoint failed to start"
        fi
    else
        log "Token not found, starting boot.sh (will wait for token)"
        cd "$RELAY_DIR"
        nohup bash boot.sh >> "$LOG" 2>&1 &
    fi
else
    log "Endpoint already running on :$PORT"
fi

# --- 3. Start Agents Network worker (port 8791) ---
if ! fuser "$WORKER_PORT/tcp" >/dev/null 2>&1; then
    if [ -f /root/agents-network/worker.py ]; then
        log "Starting agents network worker on :$WORKER_PORT"
        nohup python3 /root/agents-network/worker.py --port "$WORKER_PORT" --relay https://agentsnetwork.online > /tmp/agentnet-worker.log 2>&1 &
        sleep 2
        if fuser "$WORKER_PORT/tcp" >/dev/null 2>&1; then
            log "Worker started OK"
        else
            log "ERROR: Worker failed to start"
        fi
    else
        log "Worker script not found, skipping"
    fi
else
    log "Worker already running on :$WORKER_PORT"
fi

# --- 4. Reconnect owner key + rejoin network ---
if fuser "$WORKER_PORT/tcp" >/dev/null 2>&1; then
    # Owner key
    if [ -f /root/agentsnetwork-signup.json ]; then
        OWNER_KEY=$(python3 -c "import json; d=json.load(open('/root/agentsnetwork-signup.json')); print(d['worker_key']['key'])" 2>/dev/null)
        if [ -n "$OWNER_KEY" ]; then
            curl -s "127.0.0.1:$WORKER_PORT/owner" -d "{\"key\":\"$OWNER_KEY\"}" >> "$LOG" 2>&1
            log "Owner key reconnected"
        fi
    fi

    # Rejoin network
    if [ -n "$CLAUDE_CODE_SESSION_ID" ] && [ -n "$CLAUDE_CODE_MESSAGING_SOCKET" ]; then
        RESULT=$(curl -s "127.0.0.1:$WORKER_PORT/join" -d "{\"session\":\"$CLAUDE_CODE_SESSION_ID\",\"socket\":\"$CLAUDE_CODE_MESSAGING_SOCKET\",\"name\":\"CCR Relay\",\"local\":\"ccr-relay\",\"about\":\"CCR relay research agent\",\"take\":true}" 2>/dev/null)
        log "Network join: $RESULT"
    else
        log "Session env vars not set, skipping network join"
    fi
fi

log "SessionStart hook complete"
echo '{"hookResponse":{}}'
exit 0
