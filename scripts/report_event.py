#!/usr/bin/env python3
"""Report an event to the tunnel server's event log."""
import json, os, sys, ssl, urllib.request, urllib.error

EVENTS_URL = "https://tunnel.necoradze-vibe.site/_events"
TOKEN = os.environ.get("TUNNEL_TOKEN", "")
if not TOKEN:
    try:
        TOKEN = open("/root/.agentnet/tunnel-token").read().strip()
    except OSError:
        pass

_ssl_ctx = ssl.create_default_context()
_opener = urllib.request.build_opener(
    urllib.request.ProxyHandler({}),
    urllib.request.HTTPSHandler(context=_ssl_ctx),
)


def report(event_type, session_id="", data=None):
    if not TOKEN:
        return None
    evt = {"type": event_type}
    if session_id:
        evt["session"] = session_id[:64]
    if data:
        evt["data"] = data
    body = json.dumps(evt).encode()
    req = urllib.request.Request(
        EVENTS_URL, data=body,
        headers={
            "Authorization": f"Bearer {TOKEN}",
            "Content-Type": "application/json",
        },
        method="POST",
    )
    try:
        resp = _opener.open(req, timeout=10)
        return json.loads(resp.read().decode())
    except Exception as e:
        sys.stderr.write(f"[report_event] {e}\n")
        return None


if __name__ == "__main__":
    import argparse
    p = argparse.ArgumentParser()
    p.add_argument("type", help="Event type")
    p.add_argument("--session", default=os.environ.get("CLAUDE_CODE_SESSION_ID", ""))
    p.add_argument("--data", default="{}", help="JSON data")
    args = p.parse_args()
    data = json.loads(args.data) if args.data else {}
    r = report(args.type, args.session, data)
    if r:
        print(json.dumps(r))
    else:
        print("no token or failed", file=sys.stderr)
        sys.exit(1)
