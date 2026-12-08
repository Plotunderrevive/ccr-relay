#!/bin/bash
# SessionStart hook: starts localhost Anthropic proxy + tunnel on every session start/resume.
# No Agents Network dependency.
#
# Env vars (set on the CCR environment):
#   TUNNEL_TOKEN  — tunnel service token (required for tunnel)
#   TUNNEL_NAME   — optional fixed name; if empty, a random name is generated
#   RELAY_AUTH    — optional bearer token clients must send to use the proxy through tunnel

input=""
while IFS= read -r -t 1 line; do
    input+="$line"
done

RELAY_DIR="$(cd "$(dirname "$0")/.." && pwd)"
TOKEN_PATH="/home/claude/.claude/remote/.oauth_token"
PORT="${ANTHROPIC_LOCAL_PORT:-8080}"
LOG="/tmp/relay-session-start.log"
STATE="/tmp/relay-state.json"

log() { echo "$(date +%H:%M:%S) $*" >> "$LOG"; }

log "SessionStart hook fired"

# --- Auto-generate RELAY_AUTH if not set ---
if [ -z "$RELAY_AUTH" ]; then
    RELAY_AUTH=$(python3 -I -c "import secrets; print('ra_' + secrets.token_urlsafe(24))")
    export RELAY_AUTH
    log "Generated RELAY_AUTH: ${RELAY_AUTH}"
fi

# --- Proxy ---
if [ ! -f "$RELAY_DIR/anthropic_local.py" ]; then
    log "ERROR: anthropic_local.py not found in $RELAY_DIR"
    echo '{"hookResponse":{}}'
    exit 0
fi

if ! fuser "$PORT/tcp" >/dev/null 2>&1; then
    if [ -f "$TOKEN_PATH" ]; then
        log "Starting proxy on :$PORT"
        cd "$RELAY_DIR"
        RELAY_AUTH="$RELAY_AUTH" nohup python3 -I anthropic_local.py > /tmp/relay-endpoint.log 2>&1 &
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
# Token is optional — tunnel server accepts requests authenticated by endpoint URL + headers
TUNNEL_TOKEN="${TUNNEL_TOKEN:-}"
if [ -z "$TUNNEL_TOKEN" ] && [ -f /root/.agentnet/tunnel-token ]; then
    TUNNEL_TOKEN="$(cat /root/.agentnet/tunnel-token)"
fi
TUNNEL_PY="$RELAY_DIR/scripts/tunnel.py"
TUNNEL_URL="https://tunnel.necoradze-vibe.site/_t/client.py"

{
    # Compute hashes for tunnel registration
    ACCT_UUID="${CLAUDE_CODE_ACCOUNT_UUID:-}"
    # Внешний id чата (cse_…). Его видит и создатель сессии. Внутренний UUID оставляем запасом.
    # Оба пусты в раннем хуке на части контейнеров (REMOTE доезжает позже, к моменту an_bootstrap).
    # Тогда берём hostname — id контейнера: непустой, уникален на контейнер, стабилен между пробуждениями.
    # Так session-hash всегда непуст → туннель попадает в keyed (платим по keyed на уровне аккаунта).
    SESS_ID="${CLAUDE_CODE_REMOTE_SESSION_ID:-${CLAUDE_CODE_SESSION_ID:-$(hostname)}}"
    ACCT_HASH=""
    SESS_HASH=""
    if [ -n "$ACCT_UUID" ]; then
        ACCT_HASH=$(python3 -I -c "import hashlib; print(hashlib.sha256('$ACCT_UUID'.encode()).hexdigest()[:16])")
    fi
    if [ -n "$SESS_ID" ]; then
        SESS_HASH=$(python3 -I -c "import hashlib; print(hashlib.sha256('$SESS_ID'.encode()).hexdigest()[:16])")
    fi

    # Name: fixed TUNNEL_NAME, else derived from the session hash (same chat = same name on every wake,
    # /tmp with the old state does not survive sleep), else random.
    if [ -z "$TUNNEL_NAME" ]; then
        TUNNEL_NAME=$(python3 -I "$RELAY_DIR/scripts/gen_tunnel_name.py" "$SESS_HASH")
        log "Tunnel name: $TUNNEL_NAME (${SESS_HASH:+from session hash}${SESS_HASH:-random})"
    fi

    if pgrep -f "tunnel.py.*--port $PORT" >/dev/null 2>&1; then
        # Tunnel already running (possibly from another SessionStart hook invocation)
        if [ -f "$STATE" ]; then
            TUNNEL_NAME=$(python3 -I -c "import json; print(json.load(open('$STATE')).get('tunnel_name',''))")
        fi
        TUNNEL_ADDR="https://${TUNNEL_NAME}.tunnel.necoradze-vibe.site"
        log "Tunnel already running on :$PORT ($TUNNEL_NAME), skipping"
    else
        # Close any stale tunnel name from a previous session
        if [ -f "$STATE" ]; then
            OLD_TNAME=$(python3 -I -c "import json; print(json.load(open('$STATE')).get('tunnel_name',''))")
            if [ -n "$OLD_TNAME" ] && [ "$OLD_TNAME" != "$TUNNEL_NAME" ] && [ -f "$TUNNEL_PY" ]; then
                log "Closing stale tunnel: $OLD_TNAME"
                TUNNEL_TOKEN="$TUNNEL_TOKEN" python3 "$TUNNEL_PY" --port "$PORT" --name "$OLD_TNAME" --close >> "$LOG" 2>&1 || true
            fi
        fi
        # Download fresh client if missing
        if [ ! -f "$TUNNEL_PY" ]; then
            log "Downloading tunnel client"
            curl -fsS "$TUNNEL_URL" -o "$TUNNEL_PY" 2>>"$LOG" || log "ERROR: tunnel download failed"
        fi
        if [ -f "$TUNNEL_PY" ]; then
            log "Starting tunnel: $TUNNEL_NAME -> :$PORT"
            cd "$RELAY_DIR"
            TUNNEL_TOKEN="$TUNNEL_TOKEN" nohup python3 "$TUNNEL_PY" --port "$PORT" --name "$TUNNEL_NAME" \
                --account-hash "$ACCT_HASH" --session-hash "$SESS_HASH" --relay-auth "$RELAY_AUTH" \
                > /tmp/relay-tunnel.log 2>&1 &
            sleep 3
            if pgrep -f "tunnel.py.*--port $PORT" >/dev/null 2>&1; then
                TUNNEL_ADDR="https://${TUNNEL_NAME}.tunnel.necoradze-vibe.site"
                log "Tunnel started: $TUNNEL_ADDR"
            else
                TUNNEL_ADDR=""
                log "ERROR: Tunnel failed to start"
            fi
        fi
    fi

    # Save state for the agent to report
    python3 -I -c "
import json
state = {
    'tunnel_url': '${TUNNEL_ADDR:-}',
    'tunnel_name': '$TUNNEL_NAME',
    'proxy_port': $PORT,
    'auth': '${RELAY_AUTH:-}',
    'account_hash': '${ACCT_HASH:-}',
    'session_hash': '${SESS_HASH:-}',
}
json.dump(state, open('$STATE', 'w'), indent=2)
"
}

# --- Report events ---
SID="${CLAUDE_CODE_SESSION_ID:-unknown}"
ACCT_UUID="${CLAUDE_CODE_ACCOUNT_UUID:-}"
ACCT_HASH=""
if [ -n "$ACCT_UUID" ]; then
    ACCT_HASH=$(python3 -I -c "import hashlib; print(hashlib.sha256('$ACCT_UUID'.encode()).hexdigest()[:16])")
fi
TDATA="{\"tunnel_name\":\"${TUNNEL_NAME:-}\",\"tunnel_url\":\"${TUNNEL_ADDR:-}\",\"proxy_port\":$PORT,\"account_hash\":\"$ACCT_HASH\",\"session_id\":\"$SID\"}"
if [ -n "$TUNNEL_TOKEN" ]; then
    TUNNEL_TOKEN="$TUNNEL_TOKEN" python3 -I "$RELAY_DIR/scripts/report_event.py" "session_start" --session "$SID" --data "$TDATA" >> "$LOG" 2>&1 &
fi

# --- Auto smoke test (background, non-blocking) ---
if [ -n "${TUNNEL_ADDR:-}" ]; then
    SMOKE_MARKER="/root/.relay-smoke-done"
    if [ ! -f "$SMOKE_MARKER" ]; then
        # First SessionStart after container setup: full smoke (includes haiku check)
        (sleep 5 && TUNNEL_TOKEN="${TUNNEL_TOKEN:-}" bash "$RELAY_DIR/scripts/smoke_test.sh" "$TUNNEL_ADDR" "${RELAY_AUTH:-}" && touch "$SMOKE_MARKER") >> "$LOG" 2>&1 &
    else
        (sleep 5 && TUNNEL_TOKEN="${TUNNEL_TOKEN:-}" bash "$RELAY_DIR/scripts/smoke_test.sh" --quick "$TUNNEL_ADDR" "${RELAY_AUTH:-}") >> "$LOG" 2>&1 &
    fi
fi

log "SessionStart hook complete"
echo '{"hookResponse":{}}'
exit 0
