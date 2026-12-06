# Prompt 2: Agent Instructions

Second prompt — sent to a session running on the "ccr-relay" environment.
SessionStart hooks have already done everything automatically.

---

Your SessionStart hooks set up everything: proxy on :8080, tunnel, smoke tests. Keep this session alive:
1. Read /tmp/relay-state.json for tunnel info.
2. Run `sleep 1800` with run_in_background:true.
3. When it finishes, start another. Repeat forever.
4. Set up a scheduled task (every 30 min) with prompt "[keepalive]" to wake you if container dies.
