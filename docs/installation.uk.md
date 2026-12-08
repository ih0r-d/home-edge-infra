# Встановлення

## Підготовка Ubuntu і конфігурації вузла

Встановіть Ubuntu Server 24.04 LTS ARM64 на microSD Raspberry Pi 5 за допомогою Raspberry Pi Imager. Завершіть початкове налаштування мережі та перевірте доступ через SSH до встановлення Home Edge Infra.

Home Edge Infra потребує вже відформатований SSD ext4, який керована конфігурація монтує в `/srv`. Визначте UUID файлової системи й задайте `storage_device_uuid` у приватній копії [`config/config.example.yaml`](../config/config.example.yaml). Інсталятор не розбиває, не форматує й не очищає диски. Перед зміною призначення SSD зробіть резервну копію наявних даних.

Не зберігайте конфігурацію в Git. Інсталятор перевіряє її, встановлює як файл root із правами `0600` у `/etc/home-edge-infra/config.yaml` і відмовляється замінювати іншу наявну конфігурацію.

## Встановлення релізу

Запустіть інсталятор на Pi, замінивши `0.1.6` на опубліковану версію:

```bash
curl -fsSL https://raw.githubusercontent.com/ih0r-d/home-edge-infra/v0.1.6/install.sh \
  | sudo bash -s -- --version 0.1.6 --config "$HOME/config.yaml"
```

Інсталятор перевіряє Ubuntu 24.04 ARM64, звіряє архів релізу з `SHA256SUMS`, готує залежності та запускає наявні playbook-и Ansible для bootstrap і перевірки готовності. Повідомлення про успіх з’являється лише після успішної перевірки й перемикання `/opt/home-edge-infra/current` на встановлений реліз.

Щоб автоматично зареєструвати новий вузол Tailscale, передайте захищений файл із ключем автентифікації Tailscale:

```bash
chmod 600 "$HOME/tailscale.auth-key"
curl -fsSL https://raw.githubusercontent.com/ih0r-d/home-edge-infra/v0.1.6/install.sh \
  | sudo bash -s -- --version 0.1.6 --config "$HOME/config.yaml" \
      --tailscale-auth-key-file "$HOME/tailscale.auth-key"
```

Ключ не зберігається в Git і не виводиться інсталятором. Його тимчасово розміщено в `/run` і видалено під час завершення інсталятора. Без цього файла зареєструйте Tailscale пізніше командою `sudo hei tailscale-login`.

Команди встановлення запускайте в сесії SSH на Raspberry Pi. Виконайте на Pi `lsblk -f` та `sudo blkid`, щоб звірити розділ SSD і його UUID. Типова назва вузла для нового встановлення — `home-edge`. Щоб змінити її свідомо, задайте `system_hostname` у конфігурації й виконайте `sudo hei bootstrap`. Для повторного підключення скористайтеся новою назвою або зарезервованою адресою в локальній мережі.

Після встановлення виконайте `hei version` та `sudo hei doctor`. `hei` вибирає активний реліз із будь-якого каталогу, а звичайний `just` працює з локальними файлами Justfile. Для докладного виводу bootstrap, deploy, dependencies, doctor, update або rollback додайте `verbose=true`. Інсталятор через curl приймає `--verbose`. Журнали у `/var/log/home-edge-infra/` мають права `0600` і зберігаються 30 днів.

Інтерактивний термінал показує поточний етап і кількість завершених для багатоетапних операцій. CI, перенаправлений вивід і `TERM=dumb` використовують ASCII без анімації. Результати успішних завдань і пропущених елементів циклу доступні в захищених журналах. Обмеження Ansible `no_log` діє в обох режимах.

Після зміни `docker_authorized_users` у конфігурації виконайте `sudo hei bootstrap`. Членство в групі Docker дає права, еквівалентні root. Для застосування членства відкрийте нову сесію SSH. Див. [архітектуру](architecture.uk.md) та [відновлення](recovery.uk.md).

Ці завершальні рядки отримано зі справжньої перевірки готовності Ansible через ізольовано встановлений `hei`. Попередження згенерував тест, а тимчасовий шлях журналу скорочено.

```text
Changed: 0 | Warnings: 2 | Failed: 0
[OK] Platform readiness verified
Log: <fixture log>
```
