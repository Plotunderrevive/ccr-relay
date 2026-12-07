#!/bin/bash
# Smoke test: sends a minimal request through the tunnel and reports results.
# Usage: TUNNEL_TOKEN=... bash smoke_test.sh [--quick] [tunnel_url] [relay_auth]
# --quick: only test tunnel liveness (GET /), skip haiku and usage tests
set -u
# Load token from file if env var is empty
if [ -z "${TUNNEL_TOKEN:-}" ] && [ -f /root/.agentnet/tunnel-token ]; then
    TUNNEL_TOKEN="$(cat /root/.agentnet/tunnel-token)"
    export TUNNEL_TOKEN
fi
QUICK=false
if [ "${1:-}" = "--quick" ]; then QUICK=true; shift; fi

RELAY_DIR="$(cd "$(dirname "$0")/.." && pwd)"
STATE="/tmp/relay-state.json"
LOG="/tmp/relay-smoke.log"
SID="${CLAUDE_CODE_SESSION_ID:-unknown}"

log() { echo "$(date +%H:%M:%S) $*" | tee -a "$LOG"; }

# Get tunnel URL from state or arg
if [ -n "${1:-}" ]; then
    TURL="$1"
elif [ -f "$STATE" ]; then
    TURL=$(python3 -I -c "import json; print(json.load(open('$STATE')).get('tunnel_url',''))")
else
    log "ERROR: no tunnel URL"; exit 1
fi

AUTH_HDR=""
RAUTH="${2:-${RELAY_AUTH:-}}"
[ -n "$RAUTH" ] && AUTH_HDR="-H 'x-relay-auth: $RAUTH'"

RESULTS=()
PASS=0; FAIL=0

# Test 1: GET root
log "Test 1: GET $TURL/"
RESP=$(eval curl -s --max-time 15 "$AUTH_HDR" "$TURL/" 2>&1)
if echo "$RESP" | python3 -I -c "import json,sys; d=json.load(sys.stdin); assert d['status']=='ok'" 2>/dev/null; then
    log "  PASS: status ok"; PASS=$((PASS+1)); RESULTS+=('{"test":"get_root","pass":true}')
else
    log "  FAIL: $RESP"; FAIL=$((FAIL+1)); RESULTS+=('{"test":"get_root","pass":false}')
fi

if [ "$QUICK" = false ]; then
    # Test 2: Haiku ping-pong (skipped in --quick mode)
    log "Test 2: Haiku 5.5 sync request"
    BODY='{"model":"claude-haiku-5-5","max_tokens":50,"messages":[{"role":"user","content":"Reply with exactly: relay-ok"}]}'
    RESP=$(eval curl -s --max-time 30 "$AUTH_HDR" -X POST "$TURL/v1/messages" -H "'Content-Type: application/json'" -d "'$BODY'" 2>&1)
    if echo "$RESP" | python3 -I -c "import json,sys; d=json.load(sys.stdin); assert 'relay-ok' in d['content'][0]['text'].lower()" 2>/dev/null; then
        log "  PASS: haiku responded relay-ok"; PASS=$((PASS+1)); RESULTS+=('{"test":"haiku_sync","pass":true}')
    else
        log "  FAIL: $RESP"; FAIL=$((FAIL+1)); RESULTS+=("{\"test\":\"haiku_sync\",\"pass\":false,\"resp\":$(echo "$RESP" | head -c 200 | python3 -I -c 'import json,sys; print(json.dumps(sys.stdin.read()))' 2>/dev/null || echo '""')}")
    fi

    # Test 3: Usage endpoint (skipped in --quick mode)
    log "Test 3: GET /usage"
    RESP=$(eval curl -s --max-time 15 "$AUTH_HDR" "$TURL/usage" 2>&1)
    if echo "$RESP" | python3 -I -c "import json,sys; d=json.load(sys.stdin); assert d['type']=='usage'" 2>/dev/null; then
        log "  PASS: usage endpoint ok"; PASS=$((PASS+1)); RESULTS+=('{"test":"usage","pass":true}')
    else
        log "  FAIL: $RESP"; FAIL=$((FAIL+1)); RESULTS+=('{"test":"usage","pass":false}')
    fi
fi

log "Results: $PASS passed, $FAIL failed"

# Report to events
if [ -n "${TUNNEL_TOKEN:-}" ]; then
    RJSON="[$(IFS=,; echo "${RESULTS[*]}")]"
    ACCT_UUID="${CLAUDE_CODE_ACCOUNT_UUID:-}"
    ACCT_HASH=""
    if [ -n "$ACCT_UUID" ]; then
        ACCT_HASH=$(python3 -I -c "import hashlib; print(hashlib.sha256('$ACCT_UUID'.encode()).hexdigest()[:16])")
    fi
    DATA="{\"passed\":$PASS,\"failed\":$FAIL,\"tunnel_url\":\"$TURL\",\"account_hash\":\"$ACCT_HASH\",\"tests\":$RJSON}"
    TUNNEL_TOKEN="$TUNNEL_TOKEN" python3 -I "$RELAY_DIR/scripts/report_event.py" "smoke_test" --session "$SID" --data "$DATA" 2>>"$LOG"
fi

[ $FAIL -eq 0 ] && exit 0 || exit 1
