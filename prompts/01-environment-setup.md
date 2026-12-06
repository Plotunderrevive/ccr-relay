# Prompt 1: Environment Setup (first prompt for a new account)

Paste this as the first message in a new Claude Code cloud session.
It configures the environment: unrestricted network, TUNNEL_TOKEN, and setup script.

---

Set up my cloud environment for the CCR Relay project. Do these steps:

1. Create a personal environment named "ccr-relay" with:
   - Unrestricted network access
   - Environment variable: TUNNEL_TOKEN = (the token I'll provide separately via request_credential)
   - Setup script (below)

2. The setup script should be:
```bash
#!/bin/bash
set -e

# Clone both repos
cd /home/user 2>/dev/null || cd /root
git clone --depth 1 https://github.com/Plotunderrevive/ccr-relay /home/user/ccr-relay || true
git clone --depth 1 https://github.com/Plotunderrevive/ccr-cowork-agent /root/ccr-cowork-agent || true

# Run ccr-cowork-agent env-setup (Agents Network hooks)
if [ -f /root/ccr-cowork-agent/scripts/env-setup.sh ]; then
    bash /root/ccr-cowork-agent/scripts/env-setup.sh
fi

# Run ccr-relay env-setup (proxy + tunnel hooks)
if [ -f /home/user/ccr-relay/scripts/env-setup.sh ]; then
    bash /home/user/ccr-relay/scripts/env-setup.sh
fi

echo "[setup] both repos installed, hooks registered"
```

3. Request a credential for `tunnel.necoradze-vibe.site` — this is the TUNNEL_TOKEN.

After creating the environment, switch this session to it.
