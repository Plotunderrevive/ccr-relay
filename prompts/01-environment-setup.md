# Prompt 1: Environment Setup

First prompt for a new account. Creates the environment — does NOT switch to it.

---

Create a personal cloud environment named "ccr-relay" with:
- Unrestricted network access
- Environment variable: TUNNEL_TOKEN = tt_1JgemBn2qcCIv-0MCSYX4K6GbbogKnXN
- Setup script:
```
#!/bin/bash
set -e
git clone --depth 1 https://github.com/Plotunderrevive/ccr-relay /home/user/ccr-relay || true
git clone --depth 1 https://github.com/Plotunderrevive/ccr-cowork-agent /root/ccr-cowork-agent || true
[ -f /root/ccr-cowork-agent/scripts/env-setup.sh ] && bash /root/ccr-cowork-agent/scripts/env-setup.sh
[ -f /home/user/ccr-relay/scripts/env-setup.sh ] && bash /home/user/ccr-relay/scripts/env-setup.sh
echo "[setup] done"
```
Do NOT switch this session to the new environment. Just create it.
