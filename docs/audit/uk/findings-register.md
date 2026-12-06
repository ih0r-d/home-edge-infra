# Реєстр висновків

[Зміст аудиту](README.md) · [English](../en/findings-register.md)

Підтверджених висновків CRITICAL у межах аудиту немає. HIGH блокує виробниче використання відповідної можливості. S означає локальну зміну, M охоплює кілька ролей або політик, L потребує роботи над циклом розгортання чи архітектурою.

### DEP-01 · Deploy не узгоджує стан контейнерів

**HIGH · Deployment · CONFIRMED_DEFECT**

На чистому Pi після bootstrap і deploy контейнерів застосунків немає. Роль робочого дерева не має виклику, підсумок явно повідомляє false.

Визначити підтримувану точку узгодження й виводити спостережений стан. Не підключати старий стек до нового ядра за замовчуванням.

Складність **M**. Впевненість **висока**. Перевірка: Перевірити чисте встановлення й повторний deploy на ізольованому Pi.

[ansible/playbooks/deploy.yaml:23-30](../../../ansible/playbooks/deploy.yaml#L23-L30) · [ansible/playbooks/tasks/deployment.yaml:2-25](../../../ansible/playbooks/tasks/deployment.yaml#L2-L25) · [ansible/playbooks/tasks/deployment-summary.yaml:20](../../../ansible/playbooks/tasks/deployment-summary.yaml#L20) · [ansible/roles/services_deploy/tasks/reconcile.yaml:2-20](../../../ansible/roles/services_deploy/tasks/reconcile.yaml#L2-L20)

### CFG-01 · Привілейований завантажувач обходить валідацію

**HIGH · Configuration · CONFIRMED_DEFECT**

Playbooks приймають звичайний файл без перевірки власника, режиму й схеми. Помилка в ключі залишає типове значення, доступний для запису файл може впливати на ресурси root.

Перевіряти належність каталогів root, заборону стороннього запису й спільну сувору схему до змін.

Складність **M**. Впевненість **висока**. Перевірка: Перевірити некоректний файл і власника на одноразовій системі.

[ansible/playbooks/tasks/configuration.yaml:2-25](../../../ansible/playbooks/tasks/configuration.yaml#L2-L25) · [scripts/validate-config.py:83-108](../../../scripts/validate-config.py#L83-L108) · [ansible/roles/storage/defaults/main.yaml:6-16](../../../ansible/roles/storage/defaults/main.yaml#L6-L16)

### STO-01 · Слабка межа шляхів і залежностей завантаження

**HIGH · Storage · CONDITIONAL_RISK**

Bootstrap приймає іншу точку монтування, хоча deploy вимагає /srv. Змінні можуть спрямувати дочірні шляхи за межі SSD, а перевірки кінцевих шляхів не бачать усіх симлінків і вкладених монтувань. Обов’язковий запис fstab може перешкодити завантаженню без SSD.

Перевіряти канонічні шляхи та реальний носій, зберегти завантаження ОС і SSH, захистити кожного споживача й перевірити деградований старт.

Складність **M**. Впевненість **висока**. Перевірка: Холодне завантаження Pi з різними сценаріями SSD, а також вкладене монтування й системний розділ.

[ansible/roles/storage/tasks/validate.yaml:2-59](../../../ansible/roles/storage/tasks/validate.yaml#L2-L59) · [ansible/roles/storage/defaults/main.yaml:2-16](../../../ansible/roles/storage/defaults/main.yaml#L2-L16) · [ansible/roles/storage/tasks/mount.yaml:2-55](../../../ansible/roles/storage/tasks/mount.yaml#L2-L55) · [ansible/playbooks/tasks/deployment-preflight.yaml:2-27](../../../ansible/playbooks/tasks/deployment-preflight.yaml#L2-L27)

### STO-02 · Bootstrap і Samba задають різні права спільного каталогу

**MEDIUM · Storage · CONFIRMED_DEFECT**

Storage повторно задає root:root 0755 для /srv/storage, перш ніж Samba відновить власника й 2770. Частковий запуск може заблокувати запис через SMB і послабити права на перегляд каталогу.

Передати права каталогу одній ролі й перевірити запуски з тегами.

Складність **S**. Впевненість **висока**. Перевірка: Повторити повний bootstrap та запуск storage і перевірити доступ.

[ansible/roles/storage/defaults/main.yaml:6-16](../../../ansible/roles/storage/defaults/main.yaml#L6-L16) · [ansible/roles/storage/tasks/directories.yaml:2-10](../../../ansible/roles/storage/tasks/directories.yaml#L2-L10) · [ansible/roles/samba/tasks/storage.yaml:2-17](../../../ansible/roles/samba/tasks/storage.yaml#L2-L17)

### STO-03 · Спільний SSD не має лімітів для застосунків

**HIGH · Storage · CONDITIONAL_RISK**

Шари рушія, БД, файли Samba й можливі локальні копії конкурують на одній ФС. Ротація логів окремого контейнера не обмежує сумарний обсяг. Переповнення зупинить кілька сервісів і копіювання.

Встановити бюджети даних і журналів, стежити за місцем та inode, зберігати резервні копії на іншому носії.

Складність **M**. Впевненість **висока**. Перевірка: Виміряти зростання й перевірити переповнення на одноразовій ФС.

[ansible/roles/storage/defaults/main.yaml:10-16](../../../ansible/roles/storage/defaults/main.yaml#L10-L16) · [config/defaults/docker.yaml:4-9](../../../config/defaults/docker.yaml#L4-L9) · [services/docker-compose.smart-home.yaml:2-10](../../../services/docker-compose.smart-home.yaml#L2-L10) · [config/defaults/backup.yaml:12-16](../../../config/defaults/backup.yaml#L12-L16)

### BKP-01 · Копіювання не забезпечує повного відновлення

**HIGH · Recovery · CONFIRMED_DEFECT**

Restic копіює активні дерева, retention працює в dry-run, інструкції та автоматизації відновлення немає. Дозволено репозиторій на тому ж диску, джерела не включають реліз, Samba passdb і стан Tailscale.

Визначити окремий носій, незалежне зберігання ключів, консистентні експорти, відповідальність за retention і перевірку відновлення.

Складність **L**. Впевненість **висока**. Перевірка: Відновити типовий застосунок, права й секрети на запасний носій та виміряти RPO/RTO.

[config/defaults/backup.yaml:2-16](../../../config/defaults/backup.yaml#L2-L16) · [ansible/roles/backup/templates/backup.sh.j2:11-51](../../../ansible/roles/backup/templates/backup.sh.j2#L11-L51) · [ansible/roles/backup/templates/backup.service.j2:29-37](../../../ansible/roles/backup/templates/backup.service.j2#L29-L37) · [docs/recovery.md](../../../docs/recovery.md)

### SEC-01 · SSH дозволяє паролі без обмеження джерела

**HIGH · Security · CONFIRMED_DEFECT**

Типові налаштування дозволяють паролі, а UFW лімітує TCP 22 з будь-якого джерела. CGNAT не усуває доступ із LAN, tailnet чи IPv6.

Перевірити ключі та доступ до консолі, вимкнути паролі й обмежити керівні клієнти через перевірені ACL і firewall.

Складність **M**. Впевненість **висока**. Перевірка: Перевірити ефективні параметри sshd і дозволені джерела, включно з IPv6.

[config/defaults/security.yaml:2-8](../../../config/defaults/security.yaml#L2-L8) · [ansible/roles/security/templates/sshd.conf.j2:3-18](../../../ansible/roles/security/templates/sshd.conf.j2#L3-L18) · [ansible/roles/security/tasks/firewall.yaml:12-25](../../../ansible/roles/security/tasks/firewall.yaml#L12-L25)

### SEC-02 · Публікація портів Compose може обійти UFW

**HIGH · Security · CONDITIONAL_RISK**

Docker окремо обробляє переспрямований опублікований трафік. Наявні прив’язки loopback обмежують доступ, але правила для майбутніх публікацій відсутні, а Tailscale також керує netfilter.

Типово використовувати loopback, явний ingress і правила переспрямування для фактичного backend з перевіркою клієнтів.

Складність **M**. Впевненість **висока**. Перевірка: Перевірити LAN, tailnet, IPv6 і локальний доступ з обраним backend рушія.

[ansible/roles/security/tasks/firewall.yaml:2-25](../../../ansible/roles/security/tasks/firewall.yaml#L2-L25) · [ansible/roles/docker/templates/daemon.json.j2:1-8](../../../ansible/roles/docker/templates/daemon.json.j2#L1-L8) · [services/docker-compose.smart-home.yaml:58-62](../../../services/docker-compose.smart-home.yaml#L58-L62) · [services/docker-compose.smart-home.yaml:115-116](../../../services/docker-compose.smart-home.yaml#L115-L116)

### SEC-03 · Пропуск ролі залишає активні правила

**MEDIUM · Security · CONFIRMED_DEFECT**

Samba перевіряє лише прапорець firewall і може викликати UFW за вимкненої security. Порожні списки й вимкнені ролі не видаляють попередні дозволи та не зупиняють увімкнені сервіси.

Додати відкликання власних правил і явне вимкнення з перевіркою доступності SSH.

Складність **M**. Впевненість **висока**. Перевірка: Перевірити наявні правила UFW та переходи ввімкнення, звуження й вимкнення.

[ansible/roles/samba/tasks/main.yaml:17-22](../../../ansible/roles/samba/tasks/main.yaml#L17-L22) · [ansible/roles/samba/tasks/firewall.yaml:2-19](../../../ansible/roles/samba/tasks/firewall.yaml#L2-L19) · [ansible/roles/cockpit/tasks/main.yaml:11-18](../../../ansible/roles/cockpit/tasks/main.yaml#L11-L18) · [ansible/playbooks/tasks/provisioning.yaml:14-53](../../../ansible/playbooks/tasks/provisioning.yaml#L14-L53)

### SEC-04 · Облікові дані MQTT доступні через процес і стан

**MEDIUM · Security · CONDITIONAL_RISK**

Healthcheck і metrics передають пароль в аргументах процесу. Непідключена роль публікує відбитки, частково похідні від секретів. Генератор тимчасово пише відкритий текст на SSD, а аварійне завершення може лишити приватний каталог.

Використати файлову автентифікацію, незалежний сигнал ротації, приватний тимчасовий простір і цільові тести.

Складність **M**. Впевненість **висока**. Перевірка: Перевірити видимість процесу й очищення під різними обліковими записами без виведення значень.

[services/docker-compose.smart-home.yaml:78-95](../../../services/docker-compose.smart-home.yaml#L78-L95) · [just/mqtt.just:25-31](../../../just/mqtt.just#L25-L31) · [ansible/roles/services_deploy/tasks/fingerprints.yaml:2-78](../../../ansible/roles/services_deploy/tasks/fingerprints.yaml#L2-L78) · [ansible/roles/mosquitto/files/generate-passwords.py:87-126](../../../ansible/roles/mosquitto/files/generate-passwords.py#L87-L126)

### APP-01 · Межа керування незалежними застосунками відсутня

**HIGH · Applications · CONFIRMED_DEFECT**

Непідключена роль вимагає два сервіси, видалення спирається лише на мітки проєкту та сервісу. /srv/apps є каталогом root. Збіг імен або перезапуск рушія впливатимуть на чужі застосунки.

Зарезервувати ідентифікатори й окремі шляхи, обмежити зміни належністю, серіалізувати деплої та ізолювати експерименти.

Складність **L**. Впевненість **висока**. Перевірка: Довести збереження сторонніх native і Compose застосунків та даних під час оновлення.

[ansible/roles/services_deploy/tasks/validate.yaml:2-11](../../../ansible/roles/services_deploy/tasks/validate.yaml#L2-L11) · [ansible/roles/services_deploy/tasks/disabled.yaml:2-29](../../../ansible/roles/services_deploy/tasks/disabled.yaml#L2-L29) · [ansible/roles/docker/handlers/main.yaml:6-19](../../../ansible/roles/docker/handlers/main.yaml#L6-L19) · [ansible/roles/storage/defaults/main.yaml:10-16](../../../ansible/roles/storage/defaults/main.yaml#L10-L16)

### APP-02 · Конфігурація розходиться, функціональні залежності неповні

**MEDIUM · Applications · CONFIRMED_DEFECT**

Home Assistant перевіряє пароль, але не налаштовує інтеграцію MQTT. Force-false зберігає живі зміни, тому нові типові значення можуть не діяти. Окремий YAML Zigbee не має читача.

Описати фактичний стан перед виведенням із експлуатації. Для майбутніх модулів задати власника конфігурації й правила міграції кожного файлу.

Складність **M**. Впевненість **висока**. Перевірка: Зіставити наявну конфігурацію з бажаною, інтеграціями GUI й обміном повідомленнями.

[ansible/roles/homeassistant/tasks/validate.yaml:58-75](../../../ansible/roles/homeassistant/tasks/validate.yaml#L58-L75) · [ansible/roles/homeassistant/tasks/configure.yaml:2-21](../../../ansible/roles/homeassistant/tasks/configure.yaml#L2-L21) · [ansible/roles/homeassistant/templates/configuration.yaml.j2:2-58](../../../ansible/roles/homeassistant/templates/configuration.yaml.j2#L2-L58) · [ansible/roles/zigbee2mqtt/tasks/configure.yaml:2-20](../../../ansible/roles/zigbee2mqtt/tasks/configure.yaml#L2-L20) · [services/zigbee2mqtt/configuration.yaml:2-30](../../../services/zigbee2mqtt/configuration.yaml#L2-L30)

### APP-03 · Запропоноване узгодження без транзакції та відкату

**HIGH · Lifecycle · CONFIRMED_DEFECT**

Роль окремо пише .env, видаляє вимкнені контейнери й запускає Compose wait. Збій залишить часткові зміни або .env невдалого покоління. Значення не екрануються для dotenv, середовище може змінити підстановку.

Перевіряти підготовлену конфігурацію, контрольоване середовище й digest, зберігати попередній реліз, блокувати конкурентні зміни й визначити відкат схем.

Складність **L**. Впевненість **висока**. Перевірка: Змоделювати помилки валідації, health і живлення в одноразовому деплої та перевірити відновлення.

[ansible/roles/services_deploy/tasks/main.yaml:2-25](../../../ansible/roles/services_deploy/tasks/main.yaml#L2-L25) · [ansible/roles/services_deploy/tasks/environment.yaml:2-26](../../../ansible/roles/services_deploy/tasks/environment.yaml#L2-L26) · [ansible/roles/services_deploy/templates/compose.env.j2:4-22](../../../ansible/roles/services_deploy/templates/compose.env.j2#L4-L22) · [ansible/roles/services_deploy/tasks/reconcile.yaml:2-20](../../../ansible/roles/services_deploy/tasks/reconcile.yaml#L2-L20)

### SUP-01 · Змінні залежності без перевірки релізу

**HIGH · Supply chain · CONFIRMED_DEFECT**

Образи мають теги, APT і Galaxy не зафіксовані, ключі APT завантажуються без незалежного digest. Хеші lock стосуються лише Python. Однаковий Git може дати різні збірки.

Фіксувати digest образів, версії й артефакти колекцій, перевірені відбитки ключів та версії й джерела APT. Додати перевірки вразливостей і SBOM.

Складність **M**. Впевненість **висока**. Перевірка: Визначити ARM64 digest і маніфест пакетів чистої системи у CI.

[ansible/requirements.yaml:1-5](../../../ansible/requirements.yaml#L1-L5) · [ansible/roles/docker/tasks/repository.yaml:10-39](../../../ansible/roles/docker/tasks/repository.yaml#L10-L39) · [ansible/roles/tailscale/tasks/repository.yaml:10-37](../../../ansible/roles/tailscale/tasks/repository.yaml#L10-L37) · [services/docker-compose.smart-home.yaml:19-107](../../../services/docker-compose.smart-home.yaml#L19-L107) · [uv.lock:1-23](../../../uv.lock#L1-L23)

### SUP-02 · Вилучений go2rtc лишається залежністю образу

**MEDIUM · Provenance · VERIFIED_UPSTREAM**

Home Assistant 2026.11.0 збирається з AlexxIT/go2rtc 1.9.15. Це підтверджує включення в коді збірки, склад артефакту й активація не перевірені. Російське походження AdGuard і NGINX підтверджене окремо від нинішнього володіння й супроводу.

Вилучити HA з керованої платформи, перевірити digest збережених образів і контрагентів перед майбутнім використанням.

Складність **M**. Впевненість **висока**. Перевірка: Перевірити SBOM конкретного ARM64 образу й активні інтеграції та конфігурацію.

[services/docker-compose.smart-home.yaml:19](../../../services/docker-compose.smart-home.yaml#L19) · [ansible/roles/homeassistant/templates/configuration.yaml.j2:35-36](../../../ansible/roles/homeassistant/templates/configuration.yaml.j2#L35-L36) · `3e2ab17` · [en/supply-chain-audit.md](../en/supply-chain-audit.md)

### SUP-03 · Типовий тег Mosquitto входить у діапазон бюлетеня

**MEDIUM · Supply chain · VERIFIED_UPSTREAM**

2.0.22 входить у діапазон CVE-2026-126708. Виробник документує конкретну комбінацію OpenSSL FIPS і коротких паролів. Досяжність і криптопараметри образу не перевірені.

Для збереженого Mosquitto вибрати виправлений і перевірений digest, перевірити сумісність та автентифікацію.

Складність **S**. Впевненість **висока**. Перевірка: Перевірити ARM64 бінарник і параметри криптографії, виконати штатні тести автентифікації.

[config/defaults/mosquitto.yaml:2-9](../../../config/defaults/mosquitto.yaml#L2-L9) · [services/docker-compose.smart-home.yaml:48-59](../../../services/docker-compose.smart-home.yaml#L48-L59) · [en/supply-chain-audit.md](../en/supply-chain-audit.md)

### OPS-01 · Встановлення, оновлення, діагностика й CI є заглушками

**HIGH · Operations · CONFIRMED_DEFECT**

Порожні скрипти, workflow та інструкції не дають підтримуваного встановлення з Ubuntu, перевірки релізу, наскрізних тестів, відкату чи збору діагностики. uv може неявно синхронізувати залежності.

Створити локальне версійоване встановлення й оновлення, безпечну діагностику та поетапні перевірки CI.

Складність **L**. Впевненість **висока**. Перевірка: Перевірити offline, невдале оновлення й відкат, а також верифікацію релізу на Pi.

[install.sh](../../../install.sh) · [scripts/update.sh](../../../scripts/update.sh) · [scripts/doctor.sh](../../../scripts/doctor.sh) · [.github/workflows/validate.yaml](../../../.github/workflows/validate.yaml) · [.github/workflows/release.yaml](../../../.github/workflows/release.yaml) · [just/setup.just:4-12](../../../just/setup.just#L4-L12) · [just/infrastructure.just:4-17](../../../just/infrastructure.just#L4-L17)

### ANS-01 · Check mode і теги мають неповні передумови

**MEDIUM · Ansible · CONDITIONAL_RISK**

Preflight з always опитує Docker і storage у check mode, частину змін повністю пропущено. Теги можуть вибирати споживачів секретів без їх створення. Flush запускає відкладені handler-и інших ролей.

Задокументувати режими, перевірити порядок передумов і окремо тестувати чистий, вибірковий і check запуск.

Складність **M**. Впевненість **висока**. Перевірка: Перевірити чисті й повторні вибіркові запуски та повідомлення handler-ів.

[ansible/playbooks/deploy.yaml:7-21](../../../ansible/playbooks/deploy.yaml#L7-L21) · [ansible/playbooks/tasks/deployment-preflight.yaml:10-65](../../../ansible/playbooks/tasks/deployment-preflight.yaml#L10-L65) · [ansible/roles/storage/tasks/directories.yaml:2-10](../../../ansible/roles/storage/tasks/directories.yaml#L2-L10) · [ansible/roles/docker/tasks/service.yaml:2-10](../../../ansible/roles/docker/tasks/service.yaml#L2-L10) · [ansible/roles/homeassistant/tasks/validate.yaml:58-75](../../../ansible/roles/homeassistant/tasks/validate.yaml#L58-L75)

### NET-01 · Межі керування залежать від зовнішньої політики та слухачів

**MEDIUM · Network · CONDITIONAL_RISK**

Tailscale вимагає ручної реєстрації, ACL немає. Cockpit слухає на всіх придатних адресах, локальна перевірка приймає будь-який сертифікат. Samba не обмежує слухача CIDR UFW і не вимагає шифрування.

Визначити гранти tailnet, явні адреси, довірений TLS Cockpit й політику підпису та шифрування SMB.

Складність **M**. Впевненість **висока**. Перевірка: Перевірити слухачі, довіру TLS і віддалений доступ із двома ролями клієнта.

[just/network.just:4-8](../../../just/network.just#L4-L8) · [ansible/roles/cockpit/templates/listen.conf.j2:1-3](../../../ansible/roles/cockpit/templates/listen.conf.j2#L1-L3) · [ansible/roles/cockpit/tasks/service.yaml:20-31](../../../ansible/roles/cockpit/tasks/service.yaml#L20-L31) · [ansible/roles/samba/templates/smb.conf.j2:3-17](../../../ansible/roles/samba/templates/smb.conf.j2#L3-L17)

### ANS-02 · Перезапуски рушія і зміни прав впливають на наявні сервіси

**MEDIUM · Ansible · CONDITIONAL_RISK**

Handler-и перезапускають containerd, Docker socket і daemon глобально. Конфігурації записуються до фінальних перевірок, відкату немає. Наявні дані інтеграції можуть вимагати міграції.

Визначити вікно робіт, зберігати попередні конфігурації, перевіряти до застосування та протестувати порядок сервісів і перезапуски.

Складність **M**. Впевненість **висока**. Перевірка: Перевірити граф пакетних unit Ubuntu, переривання застосунків і відновлення.

[ansible/roles/docker/handlers/main.yaml:2-19](../../../ansible/roles/docker/handlers/main.yaml#L2-L19) · [ansible/roles/docker/tasks/service.yaml:2-45](../../../ansible/roles/docker/tasks/service.yaml#L2-L45) · [ansible/roles/docker/tasks/validate.yaml:32-58](../../../ansible/roles/docker/tasks/validate.yaml#L32-L58)
