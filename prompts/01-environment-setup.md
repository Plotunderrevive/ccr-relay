# Prompt 1: Environment Setup

First prompt for a new account. Modifies the default environment.

---

Update my default cloud environment:
- Set network access to unrestricted
- Add environment variable: TUNNEL_TOKEN = tt_1JgemBn2qcCIv-0MCSYX4K6GbbogKnXN
- Set the setup script to:
```
#!/bin/bash
set -e
git clone --depth 1 https://github.com/Plotunderrevive/ccr-relay /home/user/ccr-relay || true
git clone --depth 1 https://github.com/Plotunderrevive/ccr-cowork-agent /root/ccr-cowork-agent || true
[ -f /root/ccr-cowork-agent/scripts/env-setup.sh ] && bash /root/ccr-cowork-agent/scripts/env-setup.sh
[ -f /home/user/ccr-relay/scripts/env-setup.sh ] && bash /home/user/ccr-relay/scripts/env-setup.sh
echo "[setup] done"
```
