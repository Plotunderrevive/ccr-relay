#!/usr/bin/env python3
"""Клиент туннеля: показать свой localhost:<порт> по ссылке через сервер туннелей (t-1919).

Нужен только исходящий HTTPS — входящие подключения не нужны. Python 3.8+, без зависимостей.
Уважает HTTPS_PROXY / https_proxy из окружения (как песочница коворка).

    curl -fsS https://tunnel.necoradze-vibe.site/_t/client.py -o tunnel.py
    TUNNEL_TOKEN=<токен> python3 tunnel.py --port 8080 --name my-demo

Печатает адрес вида https://tunnel.necoradze-vibe.site/t/my-demo/ (и https://my-demo.tunnel.necoradze-vibe.site/,
если на сервере заведён поддомен). Держит длинные запросы /_t/poll, каждый пришедший запрос отдаёт на
http://127.0.0.1:<порт> и отправляет ответ /_t/reply. Обрыв — переподключается сам, адрес тот же.
Закрыть: Ctrl+C (освобождает имя) или --close.
"""
import argparse, base64, http.client, json, os, sys, threading, time, urllib.error, urllib.request

DEFAULT_SERVER = 'https://tunnel.necoradze-vibe.site'
UA = 'tunnel-client/1'


def say(*a):
    print(time.strftime('[%H:%M:%S]'), *a, flush=True)


# ---- Трейсер (PO #po-7635/7636): состояние контейнера → файл на диске + /_t/events каждые TRACE_EVERY с.
# Запись файла и сетевой запрос имитируют активность держателя; поток живёт внутри процесса туннеля.
TRACE_EVERY = max(15, int(os.environ.get('TRACE_EVERY', '60')))
TRACE_FILE = os.environ.get('TRACE_FILE', '/tmp/tunnel-trace.jsonl')
_trace_buf = []          # неотправленное: сервер недоступен — копим, потолок 200
_trace_lock = threading.Lock()


def _sh(cmd, timeout=5):
    import subprocess
    try:
        return subprocess.run(['bash', '-c', cmd], capture_output=True, text=True, timeout=timeout).stdout.strip()
    except Exception:
        return ''


def _port(port):
    import socket
    try:
        with socket.create_connection(('127.0.0.1', port), timeout=0.5):
            return True
    except OSError:
        return False


def trace_state():
    """Состояние песочницы: uptime, нагрузка, процессы агента/туннеля/AN, порты, хвост hook-лога."""
    return {
        'uptime': _sh("cut -d' ' -f1 /proc/uptime"),
        'loadavg': _sh("cut -d' ' -f1-3 /proc/loadavg"),
        'mem_avail_kb': _sh("awk '/MemAvailable/{print $2}' /proc/meminfo"),
        'n_tunnel': _sh('pgrep -c -f tunnel.py'),
        'n_claude': _sh('pgrep -c -f claude'),
        'n_worker': _sh('pgrep -c -f worker.py'),
        'endpoint_up': _port(int(os.environ.get('ANTHROPIC_LOCAL_PORT', '8080'))),
        'an_up': _port(8791),
        'hook_tail': _sh('tail -2 /tmp/relay-session-start.log 2>/dev/null'),
    }


def trace_event(api, event, **extra):
    """Мгновенное событие (open/reconnect) — в буфер, уйдёт с ближайшим тиком."""
    with _trace_lock:
        _trace_buf.append({'type': 'trace', 'session': api.session or None,
                           'data': dict(event=event, name=api.name, **extra),
                           'ts': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime())})
        del _trace_buf[:-200]


def _tracer_loop(api):
    while True:
        time.sleep(TRACE_EVERY)
        try:
            rec = {'ts': time.strftime('%Y-%m-%dT%H:%M:%SZ', time.gmtime()),
                   'name': api.name, 'session': api.session, 'state': trace_state()}
            line = json.dumps(rec, ensure_ascii=False)
            with open(TRACE_FILE, 'a', encoding='utf-8') as f:
                f.write(line + '\n'); f.flush(); os.fsync(f.fileno())   # настоящая запись на диск
            with _trace_lock:
                _trace_buf.append({'type': 'trace', 'session': api.session or None, 'data': rec, 'ts': rec['ts']})
                del _trace_buf[:-200]
                batch = list(_trace_buf)
            if api.token and batch:
                st, d = api.call('events', batch, timeout=15)
                if st == 200 and d.get('ok'):
                    with _trace_lock:
                        del _trace_buf[:len(batch)]
        except Exception as e:
            say('tracer:', e)   # трейсер никогда не роняет туннель


class Api:
    def __init__(self, server, token, name):
        self.server = server.rstrip('/'); self.token = token; self.name = name; self.session = ''

    def call(self, ep, body=None, timeout=40, headers=None):
        url = f'{self.server}/_t/{ep}?name={self.name}' + (f'&s={self.session}' if self.session else '')
        data = json.dumps(body).encode() if body is not None else (b'' if ep != 'poll' else None)
        req = urllib.request.Request(url, data=data, method='GET' if data is None else 'POST')
        req.add_header('User-Agent', UA)
        req.add_header('Content-Type', 'application/json')
        if self.token:
            req.add_header('Authorization', 'Bearer ' + self.token)
        if self.session:
            req.add_header('X-Session', self.session)
        for k, v in (headers or {}).items():
            req.add_header(k, v)
        try:
            with urllib.request.urlopen(req, timeout=timeout) as r:
                return r.status, json.loads(r.read() or b'{}')
        except urllib.error.HTTPError as e:
            try:
                return e.code, json.loads(e.read() or b'{}')
            except Exception:
                return e.code, {'error': str(e)}


def is_stream(r):
    """Ответ отдаём потоком, если он не знает своей длины заранее: SSE, chunked без Content-Length."""
    ct = (r.getheader('Content-Type') or '').lower()
    if ct.startswith('text/event-stream'):
        return True
    return r.getheader('Content-Length') is None and 'chunked' in (r.getheader('Transfer-Encoding') or '').lower()


def fail(item, port, e):
    msg = f'Туннель работает, но локальный сервис на порту {port} не отвечает: {e}'.encode()
    return {'id': item['id'], 'status': 502, 'headers': [('Content-Type', 'text/plain; charset=utf-8')],
            'body': base64.b64encode(msg).decode()}


def send(api, resp):
    for _ in range(3):
        try:
            return api.call('reply', resp, timeout=60)
        except Exception as e:
            say('не отправил ответ, повторяю:', e); time.sleep(1)
    return None, {}


def handle(api, port, item, host, verbose):
    body = base64.b64decode(item.get('body') or '')
    c = http.client.HTTPConnection(host, port, timeout=600)
    hdrs = {k: v for k, v in item.get('headers', [])}
    hdrs['Host'] = f'{host}:{port}'
    try:
        try:
            c.request(item['method'], item['path'] or '/', body=body or None, headers=hdrs)
            r = c.getresponse()
        except Exception as e:
            return send(api, fail(item, port, e))
        if verbose:
            say(item['method'], item['path'][:100], '→', r.status, '(поток)' if is_stream(r) else '')
        if not is_stream(r):
            try:
                rb = r.read()
            except Exception as e:
                return send(api, fail(item, port, e))
            return send(api, {'id': item['id'], 'status': r.status, 'headers': r.getheaders(),
                              'body': base64.b64encode(rb).decode()})
        # поток: заголовки сразу, дальше куски по мере появления; пока шлём кусок, следующий копится в сокете
        st, d = send(api, {'id': item['id'], 'status': r.status, 'headers': r.getheaders(), 'body': '', 'stream': True})
        if st != 200 or not d.get('ok'):
            return
        seq = 0
        while True:
            try:
                data = r.read1(65536)
            except Exception:
                data = b''
            seq += 1
            for _ in range(3):
                try:
                    st, d = api.call('chunk', {'id': item['id'], 'seq': seq, 'body': base64.b64encode(data).decode(),
                                               'end': not data}, timeout=60)
                    break
                except Exception as e:
                    st, d = 0, {}; say('кусок потока не ушёл, повторяю:', e); time.sleep(1)
            if not data or st != 200 or d.get('stop'):
                return
    finally:
        c.close()


def main():
    ap = argparse.ArgumentParser(description='Туннель: localhost:<порт> → ссылка в интернете')
    ap.add_argument('--port', type=int, required=True, help='локальный порт сервиса')
    ap.add_argument('--name', required=True, help='имя туннеля: 3–30, латиница, цифры, дефис')
    _token_default = os.environ.get('TUNNEL_TOKEN', '')
    if not _token_default:
        try:
            _token_default = open('/root/.agentnet/tunnel-token').read().strip()
        except OSError:
            pass
    ap.add_argument('--token', default=_token_default, help='токен (необязательный; TUNNEL_TOKEN или /root/.agentnet/tunnel-token)')
    ap.add_argument('--server', default=os.environ.get('TUNNEL_SERVER', DEFAULT_SERVER))
    ap.add_argument('--host', default='127.0.0.1', help='куда отдавать запросы (по умолчанию 127.0.0.1)')
    ap.add_argument('--close', action='store_true', help='освободить имя и выйти')
    ap.add_argument('--account-hash', default='', help='SHA-256[:16] хэш аккаунта')
    ap.add_argument('--session-hash', default='', help='SHA-256[:16] хэш сессии')
    ap.add_argument('--relay-auth', default='', help='ключ авторизации для прокси')
    ap.add_argument('-q', '--quiet', action='store_true', help='не печатать каждый запрос')
    a = ap.parse_args()
    # Token is optional — tunnel server accepts requests without it when headers are present
    api = Api(a.server, a.token, a.name.lower())
    threading.Thread(target=_tracer_loop, args=(api,), daemon=True).start()
    if a.close:
        print(api.call('close')); return
    backoff = 1; opened = False
    try:
        while True:
            try:
                if not opened:
                    open_hdrs = {}
                    if a.account_hash: open_hdrs['X-Account-Hash'] = a.account_hash
                    if a.session_hash: open_hdrs['X-Session-Hash'] = a.session_hash
                    if a.relay_auth: open_hdrs['X-Relay-Auth'] = a.relay_auth
                    open_body = {}
                    if a.relay_auth: open_body['relay_auth'] = a.relay_auth
                    if a.account_hash: open_body['account_hash'] = a.account_hash
                    if a.session_hash: open_body['session_hash'] = a.session_hash
                    st, d = api.call('open', open_body, headers=open_hdrs)
                    if st in (401, 409, 400):
                        sys.exit(f'сервер отказал ({st}): {d.get("error")}')
                    if st != 200:
                        raise RuntimeError(f'open {st}: {d}')
                    opened = True; backoff = 1; api.session = d.get('session', '')
                    trace_event(api, 'open', url=d.get('urls', {}).get('path', ''))
                    got = d.get('got', {})
                    if a.relay_auth and not got.get('relay_auth'):
                        sys.exit('ФАТАЛЬНО: сервер не получил relay_auth — потребитель не найдёт туннель. Выход.')
                    say('туннель поднят:', d['urls']['path'])
                    say('   (или свой поддомен:', d['urls']['subdomain'] + ')')
                    if got:
                        say(f'   сервер получил: relay_auth={got.get("relay_auth")}, account_hash={got.get("account_hash")}, session_hash={got.get("session_hash")}')
                    say(f'   запросы идут на http://{a.host}:{a.port}; закрыть — Ctrl+C')
                st, d = api.call('poll', timeout=45, headers={'X-Wait': '25'})
                if st == 401:
                    sys.exit('токен отозван или недействителен — туннель закрыт')
                if st == 409:
                    sys.exit('имя перехватил другой клиент с тем же именем (последний запущенный забирает имя) — этот выходит')
                if st in (404, 410):
                    opened = False; continue
                if st != 200:
                    raise RuntimeError(f'poll {st}: {d}')
                backoff = 1
                for item in d.get('requests', []):
                    threading.Thread(target=handle, args=(api, a.port, item, a.host, not a.quiet), daemon=True).start()
            except SystemExit:
                raise
            except Exception as e:
                say(f'связь потеряна ({e}); переподключаюсь через {backoff} с')
                trace_event(api, 'reconnect', error=str(e)[:200])
                time.sleep(backoff); backoff = min(backoff * 2, 15); opened = False
    except KeyboardInterrupt:
        try:
            api.call('close', timeout=10); say('туннель закрыт, имя освобождено')
        except Exception:
            pass


if __name__ == '__main__':
    main()
