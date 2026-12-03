#!/usr/bin/env python3
"""
http_relay_client.py — Client-side (runs on YOUR device).

Starts a local HTTP server that accepts Anthropic API requests,
relays them through ntfy.sh to the CCR container, and returns
the response.

v2: gzip compression + large chunk support (up to ~1MB responses)

Usage:
    REQ_TOPIC=xxx RES_TOPIC=yyy python3 http_relay_client.py

Then use:
    curl http://127.0.0.1:8080/v1/messages -d '{"model":"claude-sonnet-5-5",...}'

Or with the Python SDK:
    import anthropic
    client = anthropic.Anthropic(base_url="http://127.0.0.1:8080", api_key="dummy")
"""
import http.server, json, sys, os, time, uuid, threading, base64, gzip
import urllib.request, urllib.error

REQ_TOPIC = os.environ.get("REQ_TOPIC", "")
RES_TOPIC = os.environ.get("RES_TOPIC", "")
PORT = int(os.environ.get("PORT", "8080"))
TIMEOUT = int(os.environ.get("TIMEOUT", "300"))
CHUNK_SIZE = 3800

if not REQ_TOPIC or not RES_TOPIC:
    print("Usage: REQ_TOPIC=xxx RES_TOPIC=yyy python3 http_relay_client.py")
    sys.exit(1)

pending = {}
lock = threading.Lock()


def decode_response(raw):
    if raw.startswith("gz|"):
        return json.loads(gzip.decompress(base64.b64decode(raw[3:])))
    if raw.startswith("raw|"):
        return json.loads(raw[4:])
    return json.loads(raw)


def encode_request(payload_str):
    compressed = base64.b64encode(gzip.compress(payload_str.encode())).decode()
    if len(compressed) < len(payload_str):
        return "gz|" + compressed
    return "raw|" + payload_str


def response_poller():
    since = str(int(time.time()))
    seen = set()
    buffers = {}

    while True:
        try:
            url = f"https://ntfy.sh/{RES_TOPIC}/json?poll=1&since={since}"
            resp = urllib.request.urlopen(url, timeout=10)
            lines = resp.read().decode().strip().split("\n")
            max_time = 0

            for line in lines:
                if not line.strip():
                    continue
                msg = json.loads(line)
                if msg.get("event") != "message":
                    continue
                msg_id = msg.get("id", "")
                msg_time = msg.get("time", 0)
                if msg_time > max_time:
                    max_time = msg_time
                if msg_id in seen:
                    continue
                seen.add(msg_id)

                title = msg.get("title", "")
                parts = title.split("|")
                if len(parts) == 3:
                    req_id, chunk_idx, total = parts[0], int(parts[1]), int(parts[2])
                else:
                    continue

                if req_id not in buffers:
                    buffers[req_id] = [None] * total
                if chunk_idx < total:
                    buffers[req_id][chunk_idx] = msg.get("message", "")

                if all(c is not None for c in buffers[req_id]):
                    full = "".join(buffers[req_id])
                    del buffers[req_id]
                    try:
                        data = decode_response(full)
                        with lock:
                            if req_id in pending:
                                pending[req_id] = data
                    except Exception as e:
                        sys.stderr.write(f"[relay-client] decode error: {e}\n")

            if max_time > 0:
                since = str(max_time + 1)
            if len(seen) > 500:
                seen.clear()

        except Exception:
            pass
        time.sleep(0.5)


class ProxyHandler(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def do_GET(self):
        self._proxy("GET")

    def do_POST(self):
        self._proxy("POST")

    def _proxy(self, method):
        request_id = uuid.uuid4().hex[:8]
        body = ""
        cl = int(self.headers.get("Content-Length", 0))
        if cl > 0:
            body = self.rfile.read(cl).decode("utf-8", errors="replace")

        headers = {}
        for k in self.headers:
            if k.lower() not in ("host", "content-length", "transfer-encoding"):
                headers[k] = self.headers[k]

        payload = json.dumps({
            "request_id": request_id,
            "method": method,
            "path": self.path,
            "headers": headers,
            "body": body,
        })

        encoded = encode_request(payload)

        with lock:
            pending[request_id] = None

        try:
            if len(encoded) <= CHUNK_SIZE:
                req = urllib.request.Request(
                    f"https://ntfy.sh/{REQ_TOPIC}",
                    data=encoded.encode(),
                    headers={"Title": request_id},
                    method="POST",
                )
                urllib.request.urlopen(req, timeout=10)
            else:
                chunks = []
                for i in range(0, len(encoded), CHUNK_SIZE):
                    chunks.append(encoded[i:i+CHUNK_SIZE])
                for i, chunk in enumerate(chunks):
                    title = f"{request_id}|{i}|{len(chunks)}"
                    req = urllib.request.Request(
                        f"https://ntfy.sh/{REQ_TOPIC}",
                        data=chunk.encode(),
                        headers={"Title": title},
                        method="POST",
                    )
                    urllib.request.urlopen(req, timeout=10)
                    if i < len(chunks) - 1:
                        time.sleep(0.1)
        except Exception as e:
            self._error(502, f"Failed to relay: {e}")
            return

        deadline = time.time() + TIMEOUT
        while time.time() < deadline:
            with lock:
                result = pending.get(request_id)
            if result is not None:
                break
            time.sleep(0.3)

        with lock:
            result = pending.pop(request_id, None)

        if result is None:
            self._error(504, "Timeout waiting for container response")
            return

        status = result.get("status", 200)
        resp_body = result.get("body", "").encode()
        self.send_response(status)
        for k, v in result.get("headers", {}).items():
            if k.lower() not in ("transfer-encoding", "content-length", "connection"):
                self.send_header(k, v)
        self.send_header("Content-Length", str(len(resp_body)))
        self.end_headers()
        self.wfile.write(resp_body)

    def _error(self, code, msg):
        body = json.dumps({
            "type": "error",
            "error": {"type": "relay_error", "message": msg}
        }).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, fmt, *args):
        sys.stderr.write(f"[relay-client] {fmt % args}\n")


def main():
    print(f"HTTP Relay Client v2 (gzip + large chunks)")
    print(f"  Local:     http://127.0.0.1:{PORT}/v1/messages")
    print(f"  Requests:  ntfy.sh/{REQ_TOPIC}")
    print(f"  Responses: ntfy.sh/{RES_TOPIC}")
    print(f"  Timeout:   {TIMEOUT}s")
    print(f"  Max response: ~950KB compressed")
    print()
    print(f"Usage:")
    print(f'  curl http://127.0.0.1:{PORT}/v1/messages \\')
    print(f'    -H "Content-Type: application/json" \\')
    print(f'    -d \'{{"model":"claude-sonnet-5-5","max_tokens":1024,'
          f'"messages":[{{"role":"user","content":"Hello"}}]}}\'')

    t = threading.Thread(target=response_poller, daemon=True)
    t.start()

    server = http.server.ThreadingHTTPServer(("127.0.0.1", PORT), ProxyHandler)
    server.serve_forever()


if __name__ == "__main__":
    main()
