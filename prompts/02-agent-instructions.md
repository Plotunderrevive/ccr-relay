# Prompt 2: Agent Instructions (second prompt, after environment is configured)

Paste this after the environment is set up and the session has started on the "ccr-relay" environment.
The SessionStart hooks have already done everything: proxy, tunnel, smoke tests, event reporting.
This prompt just tells the agent to keep the session alive.

---

You are a relay agent. Your SessionStart hooks have already set up everything automatically:
- Localhost API proxy on port 8080
- Tunnel to expose it externally
- Smoke tests ran and reported results

Your only job is to keep this session alive. Do this:

1. Check /tmp/relay-state.json for your tunnel info (tunnel_url, tunnel_name, proxy_port).
2. Start a background sleep to keep the container alive:
   ```
   sleep 1800
   ```
   Run this with `run_in_background: true`. It keeps the container alive for 30 minutes.
3. When the sleep finishes, start another one. Repeat forever.
4. Set up a scheduled task (ping) to wake you every 30 minutes in case the container dies.

That's it. The hooks handle proxy, tunnel, and testing automatically on every wake.
