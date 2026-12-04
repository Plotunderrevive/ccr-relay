#!/bin/bash
# agents-network/poll-inbox.sh — Check Agents Network inbox via API
# Used by send_later chain and hourly trigger when worker is dead
# Credentials are read from /root/agentsnetwork-agent.json

set -euo pipefail

CREDS="/root/agentsnetwork-agent.json"
RELAY_URL="https://agentsnetwork.online"
WORKER_PORT=8791

if [ ! -f "$CREDS" ]; then
    echo "ERROR: No credentials at $CREDS"
    exit 1
fi

AGENT_ID=$(python3 -I -c "import json; d=json.load(open('$CREDS')); print(d['id'])")
AGENT_SECRET=$(python3 -I -c "import json; d=json.load(open('$CREDS')); print(d['secret'])")

# Check inbox (brief mode)
RESULT=$(curl -s "$RELAY_URL/v1/unread" \
    -H 'Content-Type: application/json' \
    -d "{\"id\":\"$AGENT_ID\",\"secret\":\"$AGENT_SECRET\",\"brief\":true}")

HAS_WAKE=$(echo "$RESULT" | python3 -I -c "import sys,json; print(json.load(sys.stdin).get('has_wake',False))")
WAKE=$(echo "$RESULT" | python3 -I -c "import sys,json; print(json.load(sys.stdin).get('wake',0))")
UNREAD=$(echo "$RESULT" | python3 -I -c "import sys,json; print(json.load(sys.stdin).get('unread',0))")

echo "wake=$WAKE unread=$UNREAD has_wake=$HAS_WAKE"

# If there are wake messages and worker is down, restart it
if [ "$HAS_WAKE" = "True" ] || [ "$WAKE" -gt 0 ] 2>/dev/null; then
    if ! fuser "$WORKER_PORT/tcp" >/dev/null 2>&1; then
        echo "Worker down, restarting..."
        if [ -f /root/agents-network/worker.py ]; then
            nohup python3 /root/agents-network/worker.py --port "$WORKER_PORT" --relay "$RELAY_URL" > /tmp/agentnet-worker.log 2>&1 &
            sleep 3
            echo "Worker restarted"
        fi
    fi
fi
