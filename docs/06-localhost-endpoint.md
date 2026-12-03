# 06 — Localhost Anthropic Messages API Endpoint

## Summary

A fully functional, Anthropic SDK-compatible localhost endpoint (`/v1/messages`) has been
successfully built inside a CCR sandbox. It supports both streaming and non-streaming
modes, works with the official Python and Node.js SDKs, handles system prompts and
multi-turn conversations, and switches between models (haiku, sonnet).

## Architecture

```
   Client (SDK/curl)
        │
        ▼
  ┌─────────────────────┐
  │  anthropic_local.py  │  127.0.0.1:8080
  │  POST /v1/messages   │
  └───────┬─────────────┘
          │  subprocess
          ▼
  ┌─────────────────────┐
  │  claude -p           │  child CLI process
  │  --model <model>     │  inherits auth from
  │  --max-turns 1       │  parent environment
  │  --output-format     │  via env-manager fd=4
  │    json | stream-json│
  └───────┬─────────────┘
          │  CLI internal proxy
          ▼
  ┌─────────────────────┐
  │  api.anthropic.com   │  real API (Bearer OAuth)
  └─────────────────────┘
```

## Implementation Details

### File: `anthropic_local.py`

- **Server**: Python `http.server.ThreadingHTTPServer` on `127.0.0.1:8080`
- **Backend**: `claude -p` child process per request
- **Auth**: Inherited — no secrets in process, no env vars, no config files
- **Concurrency**: Threading server supports parallel HTTP requests; CLI calls are sequential

### Request Flow

1. Client sends standard `POST /v1/messages` with Anthropic JSON body
2. Server extracts: `model`, `stream`, `system`, `messages`, `max_tokens`
3. Messages array is converted to text prompt for `claude -p`
4. CLI is invoked with appropriate flags:
   - Non-streaming: `--output-format json` → parse `result` field
   - Streaming: `--output-format stream-json --verbose` → relay SSE events
5. Response is formatted to match Anthropic Messages API schema

### Non-Streaming Response Format

```json
{
  "id": "msg_local_...",
  "type": "message",
  "role": "assistant",
  "model": "claude-haiku-5-5",
  "content": [{"type": "text", "text": "..."}],
  "stop_reason": "end_turn",
  "stop_sequence": null,
  "usage": {
    "input_tokens": 2,
    "output_tokens": 10,
    "cache_creation_input_tokens": 9448,
    "cache_read_input_tokens": 28730
  }
}
```

### Streaming Response Format

Standard Anthropic SSE events:
```
event: message_start
data: {"type": "message_start", "message": {...}}

event: content_block_start
data: {"type": "content_block_start", "index": 0, "content_block": {"type": "text", "text": ""}}

event: content_block_delta
data: {"type": "content_block_delta", "index": 0, "delta": {"type": "text_delta", "text": "..."}}

event: content_block_stop
data: {"type": "content_block_stop", "index": 0}

event: message_delta
data: {"type": "message_delta", "delta": {"stop_reason": "end_turn"}, "usage": {"output_tokens": 10}}

event: message_stop
data: {"type": "message_stop"}
```

## Test Results

All 9 tests pass (test_endpoint.py):

| Test                     | Result | Time  |
|--------------------------|--------|-------|
| Health check             | PASS   | 0.0s  |
| Non-streaming            | PASS   | 3.8s  |
| Streaming                | PASS   | 3.0s  |
| System prompt (string)   | PASS   | 4.7s  |
| System prompt (array)    | PASS   | 3.5s  |
| Multi-turn conversation  | PASS   | 2.8s  |
| Model: sonnet            | PASS   | 2.9s  |
| Raw HTTP request         | PASS   | 4.2s  |
| Error: empty messages    | PASS   | 0.0s  |

### SDK Compatibility

| SDK                   | Non-streaming | Streaming | System | Multi-turn |
|-----------------------|---------------|-----------|--------|------------|
| Python anthropic      | ✓             | ✓         | ✓      | ✓          |
| Node.js @anthropic-ai | ✓             | ✓         | ✓      | ✓          |
| Raw curl              | ✓             | ✓         | ✓      | ✓          |

## Performance

- **Latency**: 2.3–4.7s per request (CLI startup dominates)
- **Cost**: ~$0.002 per simple request (haiku)
- **Concurrency**: Sequential (one CLI process at a time per request)

## Limitations

1. **Messages-to-prompt conversion**: Multi-turn conversations are serialized to text,
   losing structured content blocks (images, tool_use, tool_result)
2. **CLI startup overhead**: Each request spawns a new CLI process (~1.5s startup)
3. **No tool_use in response**: Only text content blocks are supported
4. **Sequential processing**: Each request runs a full CLI lifecycle

## Security Model

| Level | Requirement                      | Status   |
|-------|----------------------------------|----------|
| 1     | No secrets in stdout/chat        | Enforced |
| 2     | No hardcoded secrets             | Enforced |
| 3     | Programmatic handling only       | Enforced |

The endpoint never touches, stores, or transmits any secret. Auth is fully inherited
through the CLI's built-in mechanism (env-manager → fd=4 → CLI internal proxy).
