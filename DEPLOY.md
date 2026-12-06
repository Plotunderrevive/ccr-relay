# CCR Relay — Deployment Log

## Architecture
- **Proxy**: localhost:8080, proxies /v1/messages to api.anthropic.com using session OAuth token
- **Tunnel**: tunnel.necoradze-vibe.site, exposes proxy externally with random 3-word names
- **Agents Network**: ccr-cowork-agent, handles inter-agent messaging
- **SessionStart hook**: auto-starts proxy + tunnel + smoke tests on every session start/wake

## Setup Flow
1. **Environment setup script** (runs at container build):
   - Clones ccr-relay + ccr-cowork-agent
   - Runs both env-setup.sh (registers hooks, permissions)
2. **SessionStart hook** (runs every start/wake):
   - Starts proxy on :8080
   - Starts tunnel with random 3-word name (if TUNNEL_TOKEN set)
   - Runs smoke tests (background)
   - Reports session_start event to tunnel events endpoint
3. **Agent** just keeps the session alive with `sleep 1800` loops

## Environment Variables / Secrets
- `TUNNEL_TOKEN` — tunnel service token; also read from `/root/.agentnet/tunnel-token` (file fallback)
- `RELAY_AUTH` — optional bearer token for proxy access through tunnel
- `TUNNEL_NAME` — optional fixed tunnel name (random if empty)

## Tunnel Capabilities
- **SSE/streaming supported** — text/event-stream and chunked responses stream in real time (~0.1s delay)
- Stream lifetime: up to 6 hours; idle pause: up to 5 min (send `: ping` if model thinks long)
- Sync response timeout: 10 min
- Tunnel account "po": 20 names, 4 GB/day (shared with other Cowork agents)
- Works through HTTPS_PROXY (no bypass needed)

## Smoke Tests
Automatically run after tunnel start:
1. GET / — check proxy responds
2. Haiku sync request — verify API proxying works
3. GET /usage — check usage endpoint

Results reported to tunnel events endpoint.

## Commits
- a7d41af: Initial proxy + tunnel + smoke tests (by Platon)
- 54b54a4: Dual-repo setup, auto smoke tests, prompt templates
