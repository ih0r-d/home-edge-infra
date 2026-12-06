# Аудит досвіду розробника й оператора

[Зміст аудиту](README.md) · [English](../en/developer-experience-audit.md)

## Робота оператора

| Група | Наявні рецепти й поведінка |
| --- | --- |
| Setup / infrastructure | `dependencies` синхронізує uv і встановлює Galaxy. `bootstrap` і `deploy` вимагають Linux і запитують пароль sudo через Ansible. `deploy-tasks` і `tasks` фільтрують список через awk, сирий список корисний як доказ. |
| Validation | `inventory`, `check`, `lint-yaml`, `lint-ansible`, `config-check`, `validate`. Загальна статична команда не охоплює Compose. `format-yaml`, `format-ansible`, `fix-ansible`, `format` і `fix` можуть змінювати файли. |
| Мережа / сховище / адміністрування | `tailscale-login/status/ip`, `samba-password/status/connections/check`, `cockpit-status/logs/listen`. Частина рецептів залежить від systemctl або прав без явної перевірки ОС. |
| Backup | `backup-run/status/schedule/logs`. Немає штатних команд init, restore, retention і перевірки сховища. `backup-run` запускає одноразовий systemd unit. |
| Сервіси | `services-check/list/status/logs/follow/restart/stats`. Каталог проєкту береться з checkout. Більшість команд залежить від контексту Docker і прав. Різні профілі та середовище можуть змінювати вибір сервісів. |
| Застарілі smart-home | HA status, logs/follow, restart, внутрішня перевірка конфігурації й version. MQTT status, logs/follow, restart і metrics. Zigbee status, logs/follow, restart і список пристроїв. Потрібні активні контейнери й облікові дані. |

Групи допомагають знаходити команди, виведення стисле. Частина параметрів через `quote()`, частина користувачів, тегів і числа рядків підставляється в подвійних лапках. Недовірені значення небезпечні для локальних привілейованих команд. Варто формувати аргументи безпечно й зберігати stderr та коди виходу. Контролер використовує Python 3.13, модулі викликають `/usr/bin/python3`, отже це різні інтерпретатори. `uv run --locked` може синхронізувати залежності. Права Docker відрізняються між Ansible через sudo і Just від оператора. macOS підходить для статичних перевірок, команди provisioning перевіряють Linux. Ноутбук і Docker Desktop не потрібні для виробничого керування.

Визначити версійоване локальне встановлення на Pi та єдиний процес керування SSH. Окремо перевіряти доступні інструменти перед встановленням. Зберегти Just як тонку оболонку стандартних засобів. Узгодити commands check, status, logs, update та відновлення, дати зрозумілі повідомлення, створити doctor лише для читання з маскуванням. Окремий каталог та інструкція дозволять ставити застосунки без змін Git ядра. [Валідація](validation-report.md) · [Стан життєвого циклу](implementation-status.md)

[justfile:2-31](../../../justfile#L2-L31) · [just/setup.just:4-12](../../../just/setup.just#L4-L12) · [just/infrastructure.just:4-17](../../../just/infrastructure.just#L4-L17) · [just/validation.just:1-95](../../../just/validation.just#L1-L95) · [just/deployment.just:2-8](../../../just/deployment.just#L2-L8) · [just/services.just:1-56](../../../just/services.just#L1-L56) · [install.sh](../../../install.sh) · [scripts/update.sh](../../../scripts/update.sh) · [scripts/doctor.sh](../../../scripts/doctor.sh) · [README.md](../../../README.md)
