# NetworkSentinel TODO Plan

Последнее обновление: 2026-02-19

## Статусы

- [ ] `TODO` — не начато
- [~] `IN PROGRESS` — в работе
- [x] `DONE` — завершено
- [!] `BLOCKED` — заблокировано внешними условиями

## Как ведем этот файл

- Каждая итерация обновляет только этот файл + связанные изменения в коде.
- У каждой задачи есть проверка завершения (DoD).
- Все рискованные функции остаются opt-in.
- Никаких private API, без отключения SIP.

---

## P1. Точность данных по сети

Цель: повысить полноту и достоверность телеметрии, особенно без `sudo`.

### Задачи

- [x] Добавить fallback-коллектор при деградации `nettop` (`lsof` + частичные метрики).
- [x] Ввести quality flag на каждое событие (`full`, `partial`, `limited_permissions`).
- [x] Нормализовать process identity при рестартах PID (name+path+parent fingerprint).
- [x] Добавить unit-тесты на parser/normalizer с реальными sample dump.
- [x] Добавить интеграционный smoke на scenario: `nettop` unavailable/empty.

### DoD

- При проблемах с `nettop` сбор не падает, пишет ограниченный, но валидный поток событий.
- В отчете виден уровень полноты данных.

---

## P2. Реальная аномалистика

Цель: перейти от простого scoring к baseline-aware детектированию.

### Задачи

- [x] Перестроить baseline в разрезе `process x hour-of-day x weekday`.
- [x] Добавить EWMA/rolling stats для upload/talk rates.
- [x] Ввести отдельные детекторы:
- [x] `new process`
- [x] `rare endpoint`
- [x] `sustained upload`
- [x] `off-hours activity`
- [x] Добавить explainable output для каждого триггера (числа + пороги + отклонение).
- [x] Настроить объединение сигналов в итоговый risk score (веса + cap + confidence).

### DoD

- Для каждого risk-флага можно объяснить, почему он сработал (цифры и порог).
- Количество ложных алертов в watch заметно ниже текущего baseline.

---

## P3. Форензика уровня расследования

Цель: сделать отчет пригодным для расследования и передачи.

### Задачи

- [x] Добавить enrichment endpoint: ASN/geo/provider (внешние базы как opt-in).
- [ ] Добавить persistence scan:
- [x] `~/Library/LaunchAgents`
- [x] `/Library/LaunchAgents`
- [x] `/Library/LaunchDaemons`
- [x] login items (доступным публичным способом)
- [x] Добавить correlation-секцию в report: process -> bundle -> endpoint -> bytes -> timeline.
- [x] Добавить `sentinel case export --last 10m` (zip/tar.gz с md/json/raw).
- [x] Добавить integrity manifest для case bundle (hashes файлов).

### DoD

- Один командный запуск создает полноценный case bundle для расследования.
- В отчете есть цепочка атрибуции процесса и сетевой активности.

---

## P4. Надежность и эксплуатация

Цель: стабильная работа в долгих сессиях и после падений.

### Задачи

- [x] Crash-safe journal для capture/watch (append-only + fsync policy).
- [x] Recovery startup: восстановление незакрытых сессий и корректная маркировка.
- [x] Ограничение ресурсов процесса Sentinel (sampling budget, backpressure).
- [x] Метрики здоровья Sentinel (`dropped_events`, `collector_errors`, `latency_ms`).
- [x] Версионирование схемы событий/отчетов (`schema_version`).

### DoD

- После kill -9/force quit данные остаются читаемыми, сессия восстанавливается корректно.
- Долгий watch (>=2h) не деградирует по памяти/CPU сверх допустимого порога.

---

## P5. Практичный watch/alerting

Цель: уменьшить шум и сделать алерты пригодными в реальном игровом режиме.

### Задачи

- [x] Добавить дедуп алертов и cooldown per process/rule.
- [x] Добавить suppression windows (например, обновления macOS в разрешенное окно).
- [x] Ввести rule engine:
- [x] rule levels: `allow`, `warn`, `critical`
- [x] priority + override
- [x] persisted rules file
- [x] Добавить каналы уведомлений (terminal + optional Notification Center).
- [x] Добавить `sentinel watch --profile gaming` с безопасными дефолтами.

### DoD

- Один и тот же всплеск не спамит десятками одинаковых алертов.
- Профиль `gaming` работает из коробки без ручной магии.

---

## P6. Безопасность и trust chain

Цель: повысить качество trust-оценки исполняемых файлов.

### Задачи

- [x] Расширить проверку подписей:
- [x] `codesign --verify --deep --strict`
- [x] certificate chain summary
- [x] team id extraction
- [x] Добавить расширенный `spctl` analysis (accepted/rejected + reason).
- [x] Добавить notarization/gatekeeper индикаторы (если доступны публичными средствами).
- [x] В отчете явным образом помечать, где вывод неполный из-за прав доступа.

### DoD

- Для каждого подозрительного процесса есть прозрачная trust-сводка и уровень уверенности.

---

## P7. UX и workflow

Цель: ускорить путь от алерта к решению.

### Задачи

- [x] Добавить `sentinel explain <pid|process>`:
- [x] причины risk score
- [x] последние endpoint/метрики
- [x] trust/persistence контекст
- [ ] Добавить lightweight TUI/live view:
- [x] top talkers
- [x] top uploaders
- [x] active alerts
- [x] drill-down по процессу
- [x] Добавить готовые профили:
- [x] `gaming`
- [x] `investigation`
- [x] `balanced`
- [x] Обновить README с сценариями "быстрый старт за 60 секунд".
- [x] Улучшить GUI для новичков:
- [x] first-run onboarding поверх приложения
- [x] чекбокс «Больше не показывать»
- [x] упрощенный блок «Быстрый старт» с автодиагностикой
- [x] сохранить подсказки под кнопкой `?`
- [x] UX-полировка:
- [x] onboarding с повышенной читаемостью (меньше прозрачности)
- [x] визуальные уведомления о старте/завершении действий
- [x] индикатор текущей операции и таймер активности
- [x] упрощенное пояснение процесса + кнопка «Подробнее»

### DoD

- Пользователь может за 1-2 команды понять, почему поднят риск и что делать дальше.

---

## Предлагаемый порядок итераций

- [x] Iteration 1: P5 (anti-noise alerting) + часть P7 (`explain`)
- [x] Iteration 2: P1 (accuracy/fallback) + P4 (journal/recovery)
- [x] Iteration 3: P2 (baseline/anomaly) + P6 (trust chain)
- [x] Iteration 4: P3 (case export + persistence scan) + P7 (TUI/profiles)

---

## Глобальные критерии готовности (MVP+)

- [x] Документация не содержит user-specific путей.
- [x] Все новые команды покрыты smoke-тестами.
- [x] Форматы отчетов/событий обратно совместимы (версионированы).
- [x] Все рискованные действия остаются opt-in.
