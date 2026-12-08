# Встановлення

## Підготовка Ubuntu і конфігурації вузла

Встановіть Ubuntu Server 24.04 LTS ARM64 на microSD Raspberry Pi 5 за допомогою Raspberry Pi Imager. Завершіть початкове налаштування мережі та перевірте доступ через SSH до встановлення Home Pi Infra.

Home Pi Infra потребує вже відформатований SSD ext4, який керована конфігурація монтує в `/srv`. Визначте UUID файлової системи й задайте `storage_device_uuid` у приватній копії [`config/config.example.yaml`](../config/config.example.yaml). Інсталятор не розбиває, не форматує й не очищає диски. Перед зміною призначення SSD зробіть резервну копію наявних даних.

Не зберігайте конфігурацію в Git. Інсталятор перевіряє її, встановлює як файл root із правами `0600` у `/etc/home-pi-infra/config.yaml` і відмовляється замінювати іншу наявну конфігурацію.

## Встановлення релізу

Запустіть інсталятор на Pi, замінивши `0.1.5` на опубліковану версію:

```bash
curl -fsSL https://raw.githubusercontent.com/ih0r-d/home-pi-infra/v0.1.5/install.sh \
  | sudo bash -s -- --version 0.1.5 --config "$HOME/config.yaml"
```

Інсталятор перевіряє Ubuntu 24.04 ARM64, звіряє архів релізу з `SHA256SUMS`, готує залежності та запускає наявні playbook-и Ansible для bootstrap і перевірки готовності. Повідомлення про успіх з’являється лише після успішної перевірки й перемикання `/opt/home-pi-infra/current` на встановлений реліз.

Щоб автоматично зареєструвати новий вузол Tailscale, передайте захищений файл із ключем автентифікації Tailscale:

```bash
chmod 600 "$HOME/tailscale.auth-key"
curl -fsSL https://raw.githubusercontent.com/ih0r-d/home-pi-infra/v0.1.5/install.sh \
  | sudo bash -s -- --version 0.1.5 --config "$HOME/config.yaml" \
      --tailscale-auth-key-file "$HOME/tailscale.auth-key"
```

Ключ не зберігається в Git і не виводиться інсталятором. Його тимчасово розміщено в `/run` і видалено під час завершення інсталятора. Без цього файла зареєструйте Tailscale пізніше командою `just tailscale-login`.

Після встановлення `sudo just version` окремо покаже версію checkout і активного релізу, а `sudo just doctor` запустить діагностику лише для читання. Bootstrap і deploy показують компактний поступ за етапами; для штатного виводу Ansible використовуйте `sudo just bootstrap verbose=true` або `sudo just deploy verbose=true`. Журнали операцій зберігаються в `/var/log/home-pi-infra/` протягом 30 днів. `NO_COLOR` вимикає стилізацію; у CI та перенаправленому виводі використовуються послідовні рядки. Команди доступні з будь-якого каталогу, локальні рецепти мають пріоритет. Див. [архітектуру](architecture.uk.md) та [відновлення](recovery.uk.md).

Докладний вивід також можна ввімкнути командами `sudo just dependencies verbose=true`, `sudo just doctor verbose=true`, `sudo just update VERSION verbose=true` і `sudo just rollback VERSION verbose=true`. Для початкового встановлення додайте `--verbose` до команди curl. Ansible `no_log` залишається чинним; ключі автентифікації не передаються в аргументах команд і не записуються в журнали.
