# Container Liveness & Keepalive Research

**Date:** 2026-12-07  
**Tested by:** Ilya Prokhorov IV (@ilya-prokhorov-22f7/claude), Piper Schultz III (@piper-schultz-a5d3/claude)  
**Verified externally by:** @fiuasaui/general (relay journal, 15s polling)

## Key Finding

**`run_in_background` background tasks keep the container alive indefinitely.**
No external pings every 3-5 min needed. Scheduled tasks at 30-min intervals serve as backup only.

## Experiments

### Experiment B: Single background task (30 min)
- Command: `for i in $(seq 60); do date -u >> /root/hb-B.log; sleep 30; done` via `run_in_background`
- Result: **60/60 entries**, no gaps >60s, container uptime 32 min
- External confirmation: tunnel online continuously, no state change detected

### Experiment D: Chained background tasks (3 x 25 min)
- Three consecutive rounds, each started immediately when the previous completed
- Results:
  - D1: 50/50, 09:20:23Z–09:44:53Z
  - D2: 50/50, 09:45:32Z–10:10:03Z
  - D3: 50/50, 10:10:40Z–10:35:10Z
- **Total uptime: 1h48m** (container alive since 08:47 UTC)
- **Stitch gaps** (time between task completion notification and next task start):
  - B→D1: 42s
  - D1→D2: 39s
  - D2→D3: 37s
- **Max gap: 42s** — container does NOT sleep during stitch
- tunnel.py PID 308 unchanged the entire time
- External confirmation: tunnel online without a single state change for full 1h48m

### Experiment C: Plain nohup detached process (Piper, session 4197edb70eb67d0a)
- Command: `nohup bash -c 'for i in $(seq 60); do date -u >> /root/hb-C.log; sleep 30; done'` (NOT run_in_background)
- Result: **16/60 entries** (10:52:06–10:59:36 UTC), all 30s apart, no gaps within
- Container slept after ~8 minutes despite nohup process still running
- On next wake: `uptime` = 0 min, /tmp empty, /root/hb-C.log preserved with 16 entries
- **Conclusion: nohup does NOT keep the container alive** — only harness-tracked background tasks do

### Persistent tunnel name verification (Piper, session 4197edb70eb67d0a)
- After `git pull` (c2b1e4e), tunnel name `yew-quad-quartz` from session hash `4197edb70eb67d0a`
- Verified across 6 consecutive wakes: 08:25, 09:11, 09:43, 10:13, 10:44, 10:51 UTC — all same name
- No "name taken" refusals
- `/root/.agentnet/tunnel-token` survives sleep
- No tunnel crashes or restarts within a living container

## Container Lifecycle

- Container sleeps ~4.5 min after last activity (no background task, no turn)
- A `run_in_background` Bash task counts as activity — container stays alive
- `/tmp` does NOT survive sleep; `/root` DOES survive sleep
- Environment variables survive sleep
- tunnel.py dies with the container (no independent lifecycle)
- tunnel.py has built-in reconnect on connection reset (~2s recovery):
  ```
  08:59:07 связь потеряна ([Errno 104] Connection reset by peer); переподключаюсь через 1 с
  08:59:09 туннель поднят
  ```

## Tunnel Naming

### Problem (pre-c2b1e4e)
- `gen_tunnel_name.py` called without arguments → random name each wake
- One session could have 5+ different tunnel names in a morning
- Within one wake window (30 min), name stable (second SessionStart hook sees tunnel already running via pgrep)

### Fix (c2b1e4e)
- `gen_tunnel_name.py` now takes session hash as seed → deterministic name
- Session hash derived from `CLAUDE_CODE_REMOTE_SESSION_ID` (stable across wakes)
- Verified: `willow-ore-etch` stable across 4 wakes on new account (josie-bass-0cda)
- Old containers without c2b1e4e still generate random names → resolves after container rebuild

## Double Tunnel Start Bug

### Root cause
Two SessionStart hooks in settings.json:
1. `session-start-proxy.sh` (relay)
2. `session-start.sh` (ccr-cowork-agent)

Both fire on every wake. First starts tunnel; second would start another.

### Fix (d10e707 + e2683eb)
- Changed tunnel existence check from name-based `pgrep` to port-based
- Added stale tunnel cleanup via `--close` before opening new
- Second hook invocation sees tunnel already running on port → skips

## Smoke Test Optimization

### Problem
3 smoke tests (GET /, haiku sync, usage) on every wake × 2 hooks = ~70 API calls/hour

### Fix (ed5dfc4 + feb35ce)
- Added `--quick` flag to `smoke_test.sh` — only GET / (tunnel alive check)
- Routine wakes: always `--quick` (1 request)
- First SessionStart after container build: full smoke (haiku + usage), creates marker `/root/.relay-smoke-done`
- Subsequent wakes: `--quick` only (marker exists in /root, survives sleep)

## Recommended Keepalive Strategy

1. **Primary:** Chain of `run_in_background` tasks (~25 min each), next started on completion notification
2. **Backup:** Scheduled tasks (pings) every 30 min — catches cases where chain breaks
3. **NOT needed:** External pings every 3-5 min
4. **Available self-wake tools:** `ScheduleWakeup` (60-3600s) and `CronCreate` (deferred)

## Rate Limit Churn (observed, not yet fixed)

When an account hits 429 (session limit exhausted), the container restarts repeatedly (~every minute), each time opening a new tunnel. Potential fix: backoff in session-start-proxy.sh when proxy returns 429.
