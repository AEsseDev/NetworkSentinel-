# macOS Network Sentinel

CLI-first инструмент сетевого мониторинга и форензики для macOS (без private API и без требований отключать SIP).

## MVP команды

```bash
swift run sentinel capture --duration 10m
swift run sentinel report --last 10m
swift run sentinel watch --profile gaming
swift run sentinel explain nsurlsessiond --last 10m
swift run sentinel case export --last 10m
swift run sentinel live --duration 30s --refresh 1 --process codex
```

Полезные параметры:

```bash
swift run sentinel watch --upload-threshold-mbps 5 --sustain-seconds 3
swift run sentinel watch --profile investigation --notify
swift run sentinel watch --duration 20s
```

## Что делает MVP

- `capture`: собирает per-process network telemetry (`nettop`) и endpoint snapshot (`lsof`) за период.
- `report`: строит markdown/json отчёт с:
  - top talkers,
  - top uploaders,
  - new/rare processes,
  - endpoint summary,
  - preliminary risk score.
- `watch`: в live-режиме поднимает alert по persistent rules (`watch-rules.json`) с профилями, dedup и cooldown.
- `watch`: rule priority/override поддерживаются (`allow/warn/critical`).
- `explain`: объясняет риск/активность процесса за окно времени (трафик, endpoint'ы, алерты, подпись).
- `case export`: собирает case bundle (`.tar.gz`) для расследования с manifest/hash.
- `live`: lightweight live-view (top talkers, top uploaders, active alerts, drill-down по процессу).
- GUI полностью на русском, с подсказками под кнопкой `?` в каждом разделе.
- Есть menu bar режим (иконка Sentinel в строке меню) с быстрыми действиями.
- В GUI есть чекбокс `Автостарт` (создаёт/удаляет LaunchAgent в профиле пользователя).
- `capture/report`: показывают качество данных (`full/partial/limitedPermissions`).
- Aggregation нормализует identity (`name+exec+parent`) для устойчивости при рестартах PID.
- Baseline учитывает `process x weekday x hour` и EWMA для отклонений.
- Trust chain включает `codesign --verify --deep --strict`, Team ID, authority/source и пометки `permissions-limited`.
- Persistence scan включает LaunchAgents/LaunchDaemons + login items (через public `System Events`).

## Финальная структура репозитория

```text
NetworkSentinel/
  Package.swift
  README.md
  Sources/
    sentinel/
      main.swift                 # CLI entrypoint
    SentinelCore/
      Models.swift               # domain models/events
      DurationParser.swift       # parser + shared errors
      Shell.swift                # safe command execution wrapper
      Collectors.swift           # nettop/lsof collectors
      Enricher.swift             # process->bundle/signing enrichment
      Detector.swift             # rules + baseline + risk scoring
      Reporter.swift             # report aggregation + markdown renderer
      Engine.swift               # capture/report/watch runtime orchestration
      Storage.swift              # paths, jsonl, rotation, persistence
      WatchRules.swift           # rule engine models + profiles + suppression windows
      Explain.swift              # explain logic for process-centric drill-down
  Tests/
    SentinelCoreTests/
      DurationParserTests.swift
      DetectorTests.swift
      ReporterTests.swift
      WatchRulesTests.swift
      ExplainTests.swift
```

## Логи и данные

- App data: `~/Library/Application Support/NetworkSentinel`
  - `data/events.jsonl`
  - `data/baseline.json`
  - `data/watch-rules.json`
  - `data/sessions.jsonl` (crash-safe session journal + recovery markers)
  - `reports/report-*.json`
  - `reports/report-*.md`
- Alerts/logs: `~/Library/Logs/NetworkSentinel/alerts.log`
- Health metrics: `~/Library/Logs/NetworkSentinel/health.jsonl`

Ротация включена для логов JSONL/alerts.
Форматы событий и отчетов имеют `schemaVersion`.

## Безопасность и ограничения

- Не используются private API.
- Не требуется отключение SIP.
- Никаких kill/pause действий по умолчанию.
- Процессы Riot/League/Vanguard не трогаются (в MVP нет механики завершения процессов вообще).
- Для некоторых деталей сокетов/endpoint может понадобиться `sudo` или Full Disk Access (CLI продолжит работу и без этого, но с частичной видимостью).

## Сборка и тесты

```bash
swift build
swift test
```

## Release упаковка

```bash
./packaging/build_release.sh
```

После выполнения артефакты в `dist/`:
- `dist/sentinel` (release CLI)
- `dist/NetworkSentinel.app`
- `dist/NetworkSentinel.app.zip`
- `dist/NetworkSentinel.pkg`

Примечание: пакет и app сейчас unsigned/not notarized (для локального теста ок).
При клике на `NetworkSentinel.app` запускается Terminal с live-view (`sentinel live --duration 12h --refresh 1`).

## Быстрый старт (60 секунд)

```bash
swift run sentinel capture --duration 20s
swift run sentinel report --last 20m
swift run sentinel watch --profile gaming --duration 15s
swift run sentinel explain nsurlsessiond --last 20m
```

Что проверить:
- В `report-*.md` есть top talkers/uploaders и risk score.
- В `watch` алерты не дублируются каждый тик благодаря cooldown/dedup.
- `explain` показывает метрики процесса, trust (`Signature`/`SPCTL`) и persistence hints.

## Отладка деградации nettop

```bash
SENTINEL_FORCE_NETTOP_FAILURE=1 swift run sentinel capture --duration 10s
```

Ограничение ресурсов (backpressure/sampling budget):

```bash
SENTINEL_MAX_PROCESSES_PER_TICK=300 SENTINEL_MAX_ENDPOINTS_PER_SCAN=800 swift run sentinel watch --profile balanced
```

Endpoint enrichment (opt-in WHOIS, capped):

```bash
SENTINEL_ENABLE_ENDPOINT_ENRICHMENT=1 swift run sentinel report --last 20m
```
