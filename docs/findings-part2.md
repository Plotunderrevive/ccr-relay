# Выводы — Сессия 2, часть 2 (транскрипты и инъекция контекста)

Дата: 2026-12-03, ~10:17–10:35 UTC.
CLI 2.1.335, Ubuntu 24.04, Firecracker VM.

---

## 7. Дочерние CCR-сессии (create_session)

### 7а. Механизм

`create_session` (MCP tool) создаёт **отдельный контейнер** с:
- Своим environment-manager (PID 102)
- Своим CLI (PID ~110)
- Своим набором env-переменных (36 auth-related)
- Своим транскриптом в `/root/.claude/projects/-home-user/<uuid>.jsonl`

**Это видно пользователю** в веб-UI как отдельная сессия.

### 7б. Env-переменные дочерней CCR-сессии

Список (только имена, значения скрыты):
```
ANTHROPIC_BASE_URL, CLAUDE_CODE_MESSAGING_TOKEN, CLAUDE_SESSION_INGRESS_TOKEN_FILE,
GH_TOKEN, GITHUB_TOKEN, AWS_SECRET_ACCESS_KEY, AWS_ACCESS_KEY_ID,
CLOUDSDK_AUTH_ACCESS_TOKEN, HTTPS_PROXY, CCR_AGENT_PROXY_ENABLED,
CCR_UPSTREAM_PROXY_ENABLED, SESSION_INGRESS_URL, MAX_THINKING_TOKENS,
CLAUDE_CODE_REMOTE_SDK_URL, CLAUDE_CODE_PROXY_RESOLVES_HOSTS, ...
```

### 7в. Слушающие сокеты

`ss -tlnp` в дочерней сессии = пустой. CLI не поднимает собственный прокси-сервер,
использует `HTTPS_PROXY` из env.

### 7г. Отличие от внутренних субагентов

| Механизм | Контейнер | Видимость в UI | Auth |
|----------|-----------|---------------|------|
| `create_session` (MCP) | Отдельный | Да, отдельная сессия | Свой набор env vars |
| `Agent` tool (fork) | Тот же | Нет | Тот же env-manager |
| `claude -p` (child CLI) | Тот же | Нет | Наследует из env |

---

## 8. Формат транскрипта (.jsonl)

### 8а. Расположение

`$HOME/.claude/projects/<cwd-with-dashes>/<session-uuid>.jsonl`

Пример: `/root/.claude/projects/-home-user/5aff5871-b76a-5371-9bb7-8b9c2b21a375.jsonl`

### 8б. Типы строк

| Тип | Количество (наша сессия, 747 строк) | Описание |
|-----|-----|-----|
| `assistant` | 213 | Ответы модели (thinking + text + tool_use) |
| `user` | 157 | Сообщения пользователя + tool_result |
| `attachment` | 147 | system-reminders, контекст |
| `queue-operation` | 58 | enqueue/dequeue управление очередью |
| `last-prompt` | 49 | Трекинг последнего промпта |
| `atis-latch` | 44 | Внутренний трекинг |
| `mode` | 41 | Смена permission mode |
| `system` | 25 | Системные события |
| `tools-used` | 11 | Трекинг использования инструментов |
| `cost-state` | 2 | Стоимость |

### 8в. Структура user-сообщения

```json
{
  "parentUuid": null,
  "isSidechain": false,
  "promptId": "<uuid>",
  "type": "user",
  "message": {"role": "user", "content": "текст сообщения"},
  "uuid": "<uuid>",
  "timestamp": "ISO-8601",
  "permissionMode": "default",
  "turnOrigin": "human",
  "sessionId": "<uuid>",
  "version": "2.1.335",
  ...
}
```

### 8г. Структура assistant-сообщения

```json
{
  "parentUuid": "<user-uuid>",
  "type": "assistant",
  "message": {
    "model": "claude-opus-5-5",
    "id": "msg_...",
    "role": "assistant",
    "content": [
      {"type": "thinking", "thinking": "..."},
      {"type": "text", "text": "ответ"},
      {"type": "tool_use", "id": "toolu_...", "name": "Bash", "input": {...}}
    ],
    "stop_reason": "end_turn",
    "usage": {"input_tokens": N, "output_tokens": M}
  },
  "requestId": "req_...",
  "requestedModel": "claude-opus-5-5",
  "uuid": "<uuid>",
  ...
}
```

---

## 9. Доказательство: CLI шлёт ВЕСЬ контекст (stateless API)

### 9а. Числовое доказательство

Total effective input tokens (input + cache_read + cache_creation) по turns:

| Turn | Total Input |
|------|------------|
| 1 | 72,534 |
| 5 | 73,685 |
| 10 | 75,132 |
| 15 | 76,581 |
| 20 | 78,412 |

**Монотонный рост** = каждый запрос включает ВСЕ предыдущие сообщения + новые.

### 9б. Prompt caching

- `cache_read_input_tokens` ≈ 73-77k — кешированный prefix (уже обработан)
- `cache_creation_input_tokens` — новая часть, добавляемая к кешу
- `input_tokens` = 2 (!) — только то, что не попало в кеш

Prompt caching — **оптимизация обработки**, а не замена отправки.
Клиент шлёт полный messages array, сервер распознаёт prefix по хешу.

### 9в. Вывод

Anthropic Messages API v1 = **stateless**. Нет session storage на сервере.
CLI — единственный, кто хранит состояние (в .jsonl транскрипте).

---

## 10. Доказательство: инъекция в транскрипт работает

### 10а. Эксперимент 1: модификация ответа

1. Создали сессию через `claude -p` против mock
2. Модифицировали строку `assistant` в .jsonl (заменили mock-ответ на "КАКТУС...")
3. `--resume` с новым вопросом
4. **Mock получил модифицированный ответ** в messages array

### 10б. Эксперимент 2: полная замена транскрипта

1. Создали сессию (user: "init", assistant: mock-ответ)
2. **Полностью заменили** user/assistant содержимое:
   - user: "Переведи слово apple на русский"
   - assistant: "Слово apple переводится как «яблоко»."
3. `--resume` с "А banana?"
4. API получил:
   ```
   [user]: Переведи слово apple на русский
   [assistant]: Слово apple переводится как «яблоко».
   [user]: А banana?
   ```

### 10в. Выводы

- **Нет чексуммы** транскрипта
- **Нет подписи** строк
- **Нет серверной валидации** содержимого
- CLI принимает модифицированный .jsonl без вопросов
- API получает ровно то, что написано в транскрипте

---

## 11. Вариант "1.5": quasi-Anthropic-compatible endpoint

### Концепция

Не полностью внешний API (вариант 1 — blocked by 429), но и не mock.
Это **манипуляция транскриптом** для достижения того же результата:

1. Перехватить/создать транскрипт с нужным messages array
2. CLI сам отправит его на настоящий API при `--resume`
3. Результат — настоящий ответ модели с настоящей авторизацией

### Плюсы

- Работает с настоящей авторизацией (OAuth подписки)
- Не нужен прямой доступ к токену
- Поддерживает все модели (haiku, sonnet, opus)
- Стандартный Anthropic messages format

### Минусы

- Зависимость от жизни контейнера
- CLI добавляет свой system prompt и tools (нельзя полностью контролировать)
- Нельзя вынести за пределы sandbox
- Формат .jsonl специфичен для Claude Code CLI (не чистый Anthropic API)

### Оценка

"Можно жить" — для исследовательских целей внутри sandbox это рабочий вариант.
Легко конвертировать user/assistant часть в чистый Anthropic-compatible формат.

---

## 12. Открытые вопросы (для следующего этапа)

- Какие заголовки и auth данные CLI отправляет на настоящий API?
- Как CLI формирует auth (Bearer? x-api-key? через прокси?)
- Можно ли убрать system prompt и tools CLI при отправке?
- Исходный код CLI: что можно узнать из bundle.js?
- Есть ли rate-limit разница между resume и первым запросом?
