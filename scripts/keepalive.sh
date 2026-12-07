#!/bin/bash
# Infinite keepalive loop for CCR containers.
# Run in background: nohup bash keepalive.sh &
# Sleeps 25 min, checks proxy+tunnel are alive, restarts if needed, loops.

RELAY_DIR="$(cd "$(dirname "$0")/.." && pwd)"
PORT="${ANTHROPIC_LOCAL_PORT:-8080}"
LOG="/tmp/relay-keepalive.log"

log() { echo "$(date +%H:%M:%S) $*" >> "$LOG"; }

log "Keepalive loop started (PID $$)"

# Load token from file if env var is empty
if [ -z "${TUNNEL_TOKEN:-}" ] && [ -f /root/.agentnet/tunnel-token ]; then
    TUNNEL_TOKEN="$(cat /root/.agentnet/tunnel-token)"
    export TUNNEL_TOKEN
fi

while true; do
    sleep 1500  # 25 min

    # Check proxy
    if ! fuser "$PORT/tcp" >/dev/null 2>&1; then
        log "Proxy dead, restarting"
        cd "$RELAY_DIR"
        nohup python3 -I anthropic_local.py > /tmp/relay-endpoint.log 2>&1 &
        sleep 2
    fi

    # Check tunnel
    if [ -n "$TUNNEL_TOKEN" ] && [ -f /tmp/relay-state.json ]; then
        TNAME=$(python3 -I -c "import json; print(json.load(open('/tmp/relay-state.json')).get('tunnel_name',''))")
        if [ -n "$TNAME" ] && ! pgrep -f "tunnel.py.*--name $TNAME" >/dev/null 2>&1; then
            log "Tunnel dead, restarting: $TNAME"
            RELAY_AUTH=$(python3 -I -c "import json; print(json.load(open('/tmp/relay-state.json')).get('auth',''))")
            ACCT_HASH=$(python3 -I -c "import json; print(json.load(open('/tmp/relay-state.json')).get('account_hash',''))")
            SESS_HASH=$(python3 -I -c "import json; print(json.load(open('/tmp/relay-state.json')).get('session_hash',''))")
            cd "$RELAY_DIR"
            TUNNEL_TOKEN="$TUNNEL_TOKEN" nohup python3 scripts/tunnel.py --port "$PORT" --name "$TNAME" \
                --account-hash "$ACCT_HASH" --session-hash "$SESS_HASH" --relay-auth "$RELAY_AUTH" \
                > /tmp/relay-tunnel.log 2>&1 &
            sleep 3
        fi
    fi

    log "Keepalive tick OK"
done
