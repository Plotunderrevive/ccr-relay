#!/bin/bash
# CCR Relay auto-setup script
# Run inside a CCR container to deploy the localhost API endpoint
# Usage: bash setup.sh

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PORT="${ANTHROPIC_LOCAL_PORT:-8080}"

echo "[setup] Starting CCR Relay endpoint..."
echo "[setup] Script dir: $SCRIPT_DIR"
echo "[setup] Port: $PORT"

# Check token exists
if [ ! -f /home/claude/.claude/remote/.oauth_token ]; then
    echo "[setup] ERROR: OAuth token not found"
    exit 1
fi

# Kill existing endpoint if running
fuser -k "$PORT/tcp" 2>/dev/null || true
sleep 0.5

# Start endpoint
cd "$SCRIPT_DIR"
nohup python3 -I anthropic_local.py > /tmp/relay.log 2>&1 &
EPID=$!
sleep 1

# Verify
if curl -s "http://127.0.0.1:$PORT/" | grep -q "ok"; then
    echo "[setup] Endpoint running (PID $EPID) on port $PORT"
    echo "[setup] POST http://127.0.0.1:$PORT/v1/messages"
else
    echo "[setup] ERROR: Endpoint failed to start"
    cat /tmp/relay.log
    exit 1
fi
