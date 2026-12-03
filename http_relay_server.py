#!/usr/bin/env python3
"""
http_relay_server.py — Server-side (runs INSIDE CCR container).

Polls ntfy.sh for HTTP request payloads, forwards them to the local
Anthropic API endpoint, and sends responses back via ntfy.sh.

v2: gzip compression + large chunk support (up to ~1MB responses)

Usage:
    REQ_TOPIC=xxx RES_TOPIC=yyy python3 -I http_relay_server.py
"""
import json, sys, os, time, threading, uuid, base64, gzip
import urllib.request, urllib.error

REQ_TOPIC = os.environ.get("REQ_TOPIC", "")
RES_TOPIC = os.environ.get("RES_TOPIC", "")
LOCAL_ENDPOINT = os.environ.get("LOCAL_ENDPOINT", "http://127.0.0.1:8080")
POLL_INTERVAL = 1
CHUNK_SIZE = 3800
MAX_CHUNKS = 256

if not REQ_TOPIC or not RES_TOPIC:
    print("Usage: REQ_TOPIC=xxx RES_TOPIC=yyy python3 -I http_relay_server.py")
    sys.exit(1)

seen_ids = set()


def poll_requests(since):
    url = f"https://ntfy.sh/{REQ_TOPIC}/json?poll=1&since={since}"
    try:
        resp = urllib.request.urlopen(url, timeout=10)
        lines = resp.read().decode().strip().split("\n")
        msgs = []
        for line in lines:
            if line.strip():
                msg = json.loads(line)
                if msg.get("event") == "message":
                    msgs.append(msg)
        return msgs
    except Exception:
        return []


def reassemble_chunked(title, body, buffers):
    parts = title.split("|")
    if len(parts) == 3:
        req_id, idx, total = parts[0], int(parts[1]), int(parts[2])
        if req_id not in buffers:
            buffers[req_id] = [None] * total
        if idx < total:
            buffers[req_id][idx] = body
        if all(c is not None for c in buffers[req_id]):
            full = "".join(buffers[req_id])
            del buffers[req_id]
            return req_id, full
    return None, None


def send_response(request_id, status, headers, body):
    payload = json.dumps({
        "request_id": request_id,
        "status": status,
        "headers": headers,
        "body": body,
    })
    compressed = base64.b64encode(gzip.compress(payload.encode())).decode()
    is_compressed = len(compressed) < len(payload)
    data_to_send = compressed if is_compressed else payload
    prefix = "gz|" if is_compressed else "raw|"
    data_to_send = prefix + data_to_send

    chunks = []
    for i in range(0, len(data_to_send), CHUNK_SIZE):
        chunks.append(data_to_send[i:i+CHUNK_SIZE])
        if len(chunks) >= MAX_CHUNKS:
            break

    for i, chunk in enumerate(chunks):
        title = f"{request_id}|{i}|{len(chunks)}"
        req = urllib.request.Request(
            f"https://ntfy.sh/{RES_TOPIC}",
            data=chunk.encode("utf-8"),
            headers={"Title": title},
            method="POST",
        )
        try:
            urllib.request.urlopen(req, timeout=10)
        except Exception as e:
            print(f"[!] chunk {i}/{len(chunks)} send error: {e}", file=sys.stderr)
        if i < len(chunks) - 1:
            time.sleep(0.1)

    sz = len(payload)
    csz = len(data_to_send)
    ratio = f"{sz/csz:.1f}x" if is_compressed else "none"
    print(f"[>] {request_id} sent {len(chunks)} chunks ({csz}b, compress={ratio})")


def decode_request_payload(raw):
    if raw.startswith("gz|"):
        return json.loads(gzip.decompress(base64.b64decode(raw[3:])))
    if raw.startswith("raw|"):
        return json.loads(raw[4:])
    return json.loads(raw)


def handle_request(msg):
    try:
        payload = decode_request_payload(msg["message"])
    except Exception:
        try:
            payload = json.loads(msg["message"])
        except Exception:
            return

    request_id = payload.get("request_id", uuid.uuid4().hex[:8])
    method = payload.get("method", "POST")
    path = payload.get("path", "/v1/messages")
    body = payload.get("body", "")
    req_headers = payload.get("headers", {})

    url = f"{LOCAL_ENDPOINT}{path}"

    try:
        data = body.encode("utf-8") if body else None
        req = urllib.request.Request(url, data=data, method=method)
        for k, v in req_headers.items():
            if k.lower() not in ("host", "content-length"):
                req.add_header(k, v)
        if "Content-Type" not in req_headers:
            req.add_header("Content-Type", "application/json")

        resp = urllib.request.urlopen(req, timeout=300)
        resp_body = resp.read().decode("utf-8", errors="replace")
        resp_headers = dict(resp.headers)
        send_response(request_id, resp.status, resp_headers, resp_body)
        print(f"[>] {request_id} {method} {path} -> {resp.status} ({len(resp_body)}b)")

    except urllib.error.HTTPError as e:
        err_body = e.read().decode("utf-8", errors="replace")
        send_response(request_id, e.code, dict(e.headers), err_body)
        print(f"[>] {request_id} {method} {path} -> {e.code}")

    except Exception as e:
        send_response(request_id, 502, {}, json.dumps({
            "type": "error",
            "error": {"type": "proxy_error", "message": str(e)}
        }))
        print(f"[!] {request_id} error: {e}", file=sys.stderr)


req_buffers = {}


def main():
    print(f"HTTP Relay Server v2 (gzip + large chunks)")
    print(f"  Requests:  ntfy.sh/{REQ_TOPIC}")
    print(f"  Responses: ntfy.sh/{RES_TOPIC}")
    print(f"  Backend:   {LOCAL_ENDPOINT}")
    print(f"  Max response: ~{CHUNK_SIZE * MAX_CHUNKS // 1024}KB compressed")

    since = str(int(time.time()))
    while True:
        try:
            msgs = poll_requests(since)
            max_time = 0
            for msg in msgs:
                msg_id = msg.get("id", "")
                msg_time = msg.get("time", 0)
                if msg_time > max_time:
                    max_time = msg_time
                if msg_id in seen_ids:
                    continue
                seen_ids.add(msg_id)

                title = msg.get("title", "")
                if "|" in title:
                    _, full = reassemble_chunked(title, msg.get("message", ""), req_buffers)
                    if full:
                        fake_msg = {"message": full}
                        threading.Thread(target=handle_request, args=(fake_msg,), daemon=True).start()
                else:
                    threading.Thread(target=handle_request, args=(msg,), daemon=True).start()

            if max_time > 0:
                since = str(max_time + 1)
            if len(seen_ids) > 500:
                seen_ids.clear()
            time.sleep(POLL_INTERVAL)

        except KeyboardInterrupt:
            break
        except Exception as e:
            print(f"[!] {e}", file=sys.stderr)
            time.sleep(3)


if __name__ == "__main__":
    main()
