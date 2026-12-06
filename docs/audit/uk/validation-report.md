# Звіт валідації

[Зміст аудиту](README.md) · [English](../en/validation-report.md)

Перевірки виконано на Darwin arm64, Python 3.13.3 і наявному venv (ansible-core 2.21.7), з Docker Compose v2.40.3-desktop.1. Більшість команд працювали в ізольованій копії читабельних Git-файлів. Тимчасові файли Ansible й кеші XDG перенаправлено до копії. `<repo>`, `<snapshot>` і `<home>` позначають checkout, тимчасову копію та домашній каталог. Нижче й у YAML збережено попередження та помилки з нормалізованими локальними шляхами. Початкова перевірка версій Ansible і lint отримала помилку доступу в sandbox до `~/.ansible/tmp`. Перевірка версії пройшла з тимчасовими шляхами. Lint спершу не пройшов через offline шлях `~/.ansible`, потім пройшов з ANSIBLE_HOME у тимчасовому каталозі й використанням наявних колекцій. Синхронізацію залежностей, команди сервісів цілі й виконання playbook не запускали.

| Перевірка | Команда | Каталог | Код | Результат |
| --- | --- | --- | --- | --- |
| git-worktree | `git --no-optional-locks diff --check` | `<repo>` | 0 | PASS |
| git-index | `git --no-optional-locks diff --cached --check` | `<repo>` | 0 | PASS |
| just-list | `just --list` | `<repo>` | 0 | PASS |
| just-format | `just --unstable --fmt --check` | `<snapshot>` | 0 | PASS |
| config | `<repo>/.venv/bin/python -B scripts/validate-config.py` | `<snapshot>` | 0 | PASS |
| yaml | `<repo>/.venv/bin/yamllint .` | `<snapshot>` | 0 | PASS |
| ansible-version | `<repo>/.venv/bin/ansible-playbook --version` | `<snapshot>/ansible` | 0 | PASS |
| bootstrap-syntax-check | `<repo>/.venv/bin/ansible-playbook playbooks/bootstrap.yaml --syntax-check` | `<snapshot>/ansible` | 0 | PASS |
| bootstrap-list-tasks | `<repo>/.venv/bin/ansible-playbook playbooks/bootstrap.yaml --list-tasks` | `<snapshot>/ansible` | 0 | PASS |
| deploy-syntax-check | `<repo>/.venv/bin/ansible-playbook playbooks/deploy.yaml --syntax-check` | `<snapshot>/ansible` | 0 | PASS |
| deploy-list-tasks | `<repo>/.venv/bin/ansible-playbook playbooks/deploy.yaml --list-tasks` | `<snapshot>/ansible` | 0 | PASS |
| inventory | `<repo>/.venv/bin/ansible-inventory --graph` | `<snapshot>/ansible` | 0 | PASS |
| ansible-lint | `<repo>/.venv/bin/ansible-lint --offline -c ../.ansible-lint` | `<snapshot>/ansible` | 1 | FAILED_ENVIRONMENT |
| compose-version | `docker compose --project-directory services --file services/docker-compose.yaml version` | `<snapshot>` | 0 | PASS |
| compose-base | `docker compose --project-directory services --file services/docker-compose.yaml config --quiet` | `<snapshot>` | 0 | PASS |
| compose-all | `docker compose --project-directory services --file services/docker-compose.yaml --profile '*' config --quiet` | `<snapshot>` | 0 | PASS |
| compose-services | `docker compose --project-directory services --file services/docker-compose.yaml --profile '*' config --services` | `<snapshot>` | 0 | PASS |
| ansible-lint-offline | `<repo>/.venv/bin/ansible-lint --offline -c ../.ansible-lint` | `<snapshot>/ansible` | 0 | PASS |
| deploy-role-integration | `rg -n services_deploy playbooks` | `<snapshot>/ansible` | 1 | NO_MATCH_EXPECTED |
| git-secret-path-history | `git log --all --format=%h --name-only -- ':(glob)**/*.pem' ':(glob)**/*.key' ':(glob)**/*.agekey' ':(glob)**/.env' ':(glob)**/*.password'` | `<repo>` | 0 | PASS |
| dormant-role-syntax | `<repo>/.venv/bin/ansible-playbook audit-dormant-role.yaml --syntax-check` | `<snapshot>/ansible` | 0 | PASS |
| python-ast | `<repo>/.venv/bin/python -B -c 'import ast; from pathlib import Path; files=sorted(Path('"'"'scripts'"'"').glob('"'"'*.py'"'"'))+list(Path('"'"'ansible/roles'"'"').glob('"'"'*/files/*.py'"'"')); [ast.parse(p.read_text(), filename=str(p)) for p in files]; print(len(files), '"'"'Python files parsed'"'"')'` | `<snapshot>` | 0 | PASS |
| collection-versions | `<repo>/.venv/bin/ansible-galaxy collection list -p <home>/.ansible/collections` | `<snapshot>/ansible` | 0 | PASS |

## Ключові результати

Config check підтвердив 76 ключів і 12 перевизначень. Обидва playbook перелічили завдання без підключення до Pi. Список deploy і відсутність збігів підтверджують, що непідключена роль недосяжна зі штатного playbook. Окремий синтетичний імпорт розібрався. Обидві моделі Compose пройшли перевірку, а всі профілі містять homeassistant, mosquitto та zigbee2mqtt. Підключення до daemon і запуску контейнерів не було. Ansible lint повідомив `0 failure(s), 0 warning(s) in 139 files processed of 160 encountered`; перед підсумком був warning про зміну PATH. Попередній запуск мав той самий warning і `OSError: Cache directory <home>/.ansible is not writable`. Повне виведення, змінні та колекції у [validation-results.yaml](../inventory/validation-results.yaml).

## Пропущено

| Перевірка | Причина |
| --- | --- |
| Provisioning, виконання і check mode | Виконання команд вузла чи спроби змін поза межами аудиту. Доступу до Pi не було. |
| systemd, Docker, порти, автентифікація, швидкодія й логи Pi | Сеансу Pi не було. Контейнери, сервіси й пакетні команди виключено. |
| Реальні перевизначення й секрети | Реальні файли вузла й секрети не запитували та не читали. |
| Завантаження образів, SBOM артефактів і перевірка CVE пакетів | Образи й залежності не завантажували. Маніфести переглянуто окремо. |
| Резервування, retention й відновлення | Потребує цільової системи, секретів сховища й запису в тестову систему. |
| Рецепти запису format, fix і setup | Можуть змінювати код або встановити залежності. |
| Повний скан історії на секрети | Виконано лише перевірку імен файлів в історії. Сканера не запускали. |
