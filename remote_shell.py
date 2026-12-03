#!/usr/bin/env python3
"""
remote_shell.py — Remote command execution via ntfy.sh relay.

User sends commands:
  curl -d "ls -la" https://ntfy.sh/COMMAND_TOPIC

User reads results:
  Open https://ntfy.sh/RESULT_TOPIC in browser
  or: curl -s "https://ntfy.sh/RESULT_TOPIC/json?poll=1"

The script polls the command topic and executes commands as they arrive.
"""
import subprocess, json, time, sys, urllib.request, urllib.error, os

COMMAND_TOPIC = os.environ.get("CMD_TOPIC", "")
RESULT_TOPIC = os.environ.get("RES_TOPIC", "")
POLL_INTERVAL = 2
MAX_OUTPUT = 4000  # ntfy.sh message limit ~4KB
MAX_CHUNKS = 4     # split long output into up to 4 parts

if not COMMAND_TOPIC or not RESULT_TOPIC:
    print("Usage: CMD_TOPIC=xxx RES_TOPIC=yyy python3 -I remote_shell.py")
    sys.exit(1)

CMD_URL = f"https://ntfy.sh/{COMMAND_TOPIC}/json?poll=1&since="
RES_URL = f"https://ntfy.sh/{RESULT_TOPIC}"

last_id = "all"

seen_ids = set()

def send_result(text, title="result"):
    total = len(text)
    if total <= MAX_OUTPUT:
        _post(text, title)
    else:
        chunks = []
        for i in range(0, total, MAX_OUTPUT):
            chunks.append(text[i:i+MAX_OUTPUT])
            if len(chunks) >= MAX_CHUNKS:
                break
        for i, chunk in enumerate(chunks):
            part_title = f"{title} [{i+1}/{min(len(chunks), MAX_CHUNKS)}]"
            if i == len(chunks) - 1 and total > MAX_OUTPUT * MAX_CHUNKS:
                chunk += f"\n[TRUNCATED: {total} total chars, showing {MAX_OUTPUT*MAX_CHUNKS}]"
            _post(chunk, part_title)
            if i < len(chunks) - 1:
                time.sleep(0.3)

def _post(text, title):
    data = text.encode("utf-8")[:MAX_OUTPUT]
    req = urllib.request.Request(
        RES_URL,
        data=data,
        headers={"Title": title[:64]},
        method="POST",
    )
    try:
        urllib.request.urlopen(req, timeout=10)
    except Exception as e:
        print(f"[!] Failed to send result: {e}", file=sys.stderr)

def poll_commands(since):
    url = f"https://ntfy.sh/{COMMAND_TOPIC}/json?poll=1&since={since}"
    req = urllib.request.Request(url)
    try:
        resp = urllib.request.urlopen(req, timeout=10)
        lines = resp.read().decode("utf-8").strip().split("\n")
        messages = []
        for line in lines:
            if line.strip():
                msg = json.loads(line)
                if msg.get("event") == "message":
                    messages.append(msg)
        return messages
    except Exception:
        return []

def execute(cmd):
    try:
        result = subprocess.run(
            cmd, shell=True, capture_output=True, text=True, timeout=120, cwd="/home/user"
        )
        output = ""
        if result.stdout:
            output += result.stdout
        if result.stderr:
            output += "\n--- stderr ---\n" + result.stderr
        output += f"\n[exit: {result.returncode}]"
        return output.strip()
    except subprocess.TimeoutExpired:
        return "[ERROR: command timed out after 120s]"
    except Exception as e:
        return f"[ERROR: {e}]"

print(f"Remote shell active.")
print(f"  Commands: https://ntfy.sh/{COMMAND_TOPIC}")
print(f"  Results:  https://ntfy.sh/{RESULT_TOPIC}")
print(f"Polling every {POLL_INTERVAL}s...")

send_result("Remote shell started. Send commands to the command topic.", title="system")

since = str(int(time.time()))

while True:
    try:
        msgs = poll_commands(since)
        max_time = 0
        for msg in msgs:
            msg_id = msg.get("id", "")
            msg_time = msg.get("time", 0)
            if msg_time > max_time:
                max_time = msg_time
            if msg_id in seen_ids:
                continue
            seen_ids.add(msg_id)
            cmd = msg.get("message", "").strip()
            if not cmd:
                continue
            print(f"[>] {cmd}")
            output = execute(cmd)
            print(f"[<] {output[:200]}...")
            send_result(output, title=cmd[:64])
        if max_time > 0:
            since = str(max_time + 1)
        if len(seen_ids) > 200:
            seen_ids.clear()
        time.sleep(POLL_INTERVAL)
    except KeyboardInterrupt:
        send_result("Remote shell stopped.", title="system")
        break
    except Exception as e:
        print(f"[!] Error: {e}", file=sys.stderr)
        time.sleep(5)
