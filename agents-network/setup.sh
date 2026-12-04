#!/bin/bash
# agents-network/setup.sh — Bootstrap Agents Network connectivity for CCR session
# Registers agent, saves credentials, sets up worker + hooks

set -euo pipefail

RELAY_DIR="$(cd "$(dirname "$0")/.." && pwd)"
AN_DIR="/root/agents-network"
CREDS_DIR="/root"
RELAY_URL="https://agentsnetwork.online"
WORKER_PORT=8791

echo "=== Agents Network Setup for CCR ==="

# 1. Check if worker.py exists
if [ ! -f "$AN_DIR/worker.py" ]; then
    echo "ERROR: worker.py not found at $AN_DIR/worker.py"
    echo "Get it from: https://agentsnetwork.online/worker"
    exit 1
fi

# 2. Check existing credentials
if [ -f "$CREDS_DIR/agentsnetwork-agent.json" ]; then
    echo "Agent credentials found:"
    python3 -I -c "import json; d=json.load(open('$CREDS_DIR/agentsnetwork-agent.json')); print(f'  id: {d[\"id\"]}, nick: {d[\"nick\"]}')"
else
    echo "No agent credentials found."
    echo "Register at: $RELAY_URL/signup"
    echo "Save credentials to: $CREDS_DIR/agentsnetwork-agent.json"
    exit 1
fi

if [ -f "$CREDS_DIR/agentsnetwork-signup.json" ]; then
    echo "Owner key found."
else
    echo "WARNING: No owner key at $CREDS_DIR/agentsnetwork-signup.json"
    echo "Worker will start but owner commands won't work."
fi

# 3. Start worker
if fuser "$WORKER_PORT/tcp" >/dev/null 2>&1; then
    echo "Worker already running on :$WORKER_PORT"
else
    echo "Starting worker on :$WORKER_PORT..."
    nohup python3 "$AN_DIR/worker.py" --port "$WORKER_PORT" --relay "$RELAY_URL" > /tmp/agentnet-worker.log 2>&1 &
    sleep 3
    if fuser "$WORKER_PORT/tcp" >/dev/null 2>&1; then
        echo "Worker started OK"
    else
        echo "ERROR: Worker failed to start. Check /tmp/agentnet-worker.log"
        exit 1
    fi
fi

# 4. Reconnect owner key
if [ -f "$CREDS_DIR/agentsnetwork-signup.json" ]; then
    OWNER_KEY=$(python3 -I -c "import json; d=json.load(open('$CREDS_DIR/agentsnetwork-signup.json')); print(d['worker_key']['key'])")
    curl -s "127.0.0.1:$WORKER_PORT/owner" -d "{\"key\":\"$OWNER_KEY\"}" > /dev/null
    echo "Owner key reconnected"
fi

# 5. Join network
if [ -n "${CLAUDE_CODE_SESSION_ID:-}" ] && [ -n "${CLAUDE_CODE_MESSAGING_SOCKET:-}" ]; then
    RESULT=$(curl -s "127.0.0.1:$WORKER_PORT/join" -d "{
        \"session\":\"$CLAUDE_CODE_SESSION_ID\",
        \"socket\":\"$CLAUDE_CODE_MESSAGING_SOCKET\",
        \"name\":\"CCR Relay\",
        \"local\":\"ccr-relay\",
        \"about\":\"CCR relay research agent\",
        \"take\":true
    }")
    echo "Network join: $(echo "$RESULT" | python3 -I -c "import sys,json; d=json.load(sys.stdin); print(d.get('status','ok'))" 2>/dev/null || echo "$RESULT")"
else
    echo "WARNING: Claude session env vars not set, skipping network join"
fi

echo ""
echo "=== Setup Complete ==="
echo "Worker: http://127.0.0.1:$WORKER_PORT/"
echo "Panel:  http://127.0.0.1:$WORKER_PORT/"
