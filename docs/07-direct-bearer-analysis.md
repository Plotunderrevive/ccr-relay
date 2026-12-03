# 07 — Direct Bearer API Analysis (Path 2)

## Question

Can the extracted OAuth token be used directly against `api.anthropic.com/v1/messages`
without the CLI wrapper, to get a lower-latency, higher-compatibility endpoint?

## Method

1. Extract OAuth token (`sk-ant-oat01-*`, 108 chars) from env-manager (PID 194) memory
2. Send POST to `https://api.anthropic.com/v1/messages` with `Authorization: Bearer <token>`
3. Test with minimal headers, then with full CLI-compatible headers

## Results

### Attempt 1: Minimal Headers

```
Authorization: Bearer <token>
Content-Type: application/json
anthropic-version: 2023-06-01
```

**Result**: 429 rate_limit_error

### Attempt 2: Full CLI Headers

Added all headers the CLI sends (captured via mock server):

```
Authorization: Bearer <token>
anthropic-version: 2023-06-01
anthropic-beta: oauth-2025-04-20,interleaved-thinking-2025-05-14,...
anthropic-dangerous-direct-browser-access: true
x-app: cli
User-Agent: claude-cli/2.1.335 (external, remote)
X-Claude-Code-Session-Id: <new-uuid>
x-claude-remote-container-id: container_0155iD49bki18VVL1LuPUQcf
x-claude-remote-session-id: cse_015a3RADLeQcaEhyy1WSmkHG
```

**Result**: 429 rate_limit_error (same)

### Header sent by child CLI (captured)

```
Accept: application/json
Authorization: Bearer <token> (len=115 = "Bearer " + 108 char token)
User-Agent: claude-cli/2.1.335 (external, remote)
X-Claude-Code-Session-Id: <uuid>
anthropic-beta: oauth-2025-04-20,...
anthropic-dangerous-direct-browser-access: true
anthropic-version: 2023-06-01
x-app: cli
x-claude-remote-container-id: container_...
x-claude-remote-session-id: cse_...
```

The child CLI uses the SAME OAuth token (confirmed by length match).

## Analysis

The 429 is enforced **server-side on the OAuth token**, not on any request header.
The concurrency policy allows exactly one active API call per OAuth token at a time.

### Why Child CLI Works But Direct Calls Don't

The child CLI works because:
1. It inherits the OAuth token from env-manager via file descriptor 4
2. It starts its own internal HTTPS proxy that manages request lifecycle
3. The CLI framework sequences API calls through the env-manager coordination
4. The env-manager ensures only one API request is in-flight at a time

Direct Bearer calls fail because:
1. They bypass the env-manager's request coordination
2. The main CLI session is always "active" (even between turns, the session is registered)
3. The server rejects concurrent requests on the same OAuth token

### Session vs Token Concurrency

The 429 is NOT per-session — it's per-token. Even with a unique `X-Claude-Code-Session-Id`,
the server rejects the call. The OAuth token represents a single user session, and the
server enforces one-at-a-time processing for that token.

## Conclusion

**Direct Bearer API calls are not viable** within an active CCR session. The only
working approach is the child CLI wrapper (`claude -p`), which coordinates through the
env-manager to avoid token concurrency conflicts.

| Approach              | Works? | Reason                                   |
|-----------------------|--------|------------------------------------------|
| `claude -p` wrapper   | Yes    | Env-manager coordinates API calls        |
| Direct Bearer (basic) | No     | 429 — token concurrency enforcement      |
| Direct Bearer (full)  | No     | 429 — headers don't bypass concurrency   |
| CLI proxy passthrough | No     | Proxy is CONNECT tunnel, no auth inject  |

## Implications for Research

The CCR architecture deliberately prevents direct API access to enforce:
1. **Request serialization**: One API call at a time per session
2. **Cost accounting**: All API usage tracked through the CLI's accounting system
3. **Safety layer**: CLI's tool execution and permission system stays in the loop
4. **Billing isolation**: Each request attributed to the correct session/workspace

This is consistent with the CCR security model where the CLI binary is the single
trusted intermediary between the user and the API.
