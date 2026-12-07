# Встановлення

## Підготовка Ubuntu і конфігурації вузла

Встановіть Ubuntu Server 24.04 LTS ARM64 на microSD Raspberry Pi 5 за допомогою Raspberry Pi Imager. Завершіть початкове налаштування мережі та перевірте доступ через SSH до встановлення Home Pi Infra.

Home Pi Infra потребує вже відформатований SSD ext4, який керована конфігурація монтує в `/srv`. Визначте UUID файлової системи й задайте `storage_device_uuid` у приватній копії [`config/config.example.yaml`](../config/config.example.yaml). Інсталятор не розбиває, не форматує й не очищає диски. Перед зміною призначення SSD зробіть резервну копію наявних даних.

Не зберігайте конфігурацію в Git. Інсталятор перевіряє її, встановлює як файл root із правами `0600` у `/etc/home-pi-infra/config.yaml` і відмовляється замінювати іншу наявну конфігурацію.

## Встановлення релізу

Запустіть інсталятор на Pi, замінивши `0.1.4` на опубліковану версію:

```bash
curl -fsSL https://raw.githubusercontent.com/ih0r-d/home-pi-infra/v0.1.4/install.sh \
  | sudo bash -s -- --version 0.1.4 --config "$HOME/config.yaml"
```

Інсталятор перевіряє Ubuntu 24.04 ARM64, звіряє архів релізу з `SHA256SUMS`, готує залежності та запускає наявні playbook-и Ansible для bootstrap і перевірки готовності. Повідомлення про успіх з’являється лише після успішної перевірки й перемикання `/opt/home-pi-infra/current` на встановлений реліз.

Щоб автоматично зареєструвати новий вузол Tailscale, передайте захищений файл із ключем автентифікації Tailscale:

```bash
chmod 600 "$HOME/tailscale.auth-key"
curl -fsSL https://raw.githubusercontent.com/ih0r-d/home-pi-infra/v0.1.4/install.sh \
  | sudo bash -s -- --version 0.1.4 --config "$HOME/config.yaml" \
      --tailscale-auth-key-file "$HOME/tailscale.auth-key"
```

Ключ не зберігається в Git і не виводиться інсталятором. Його тимчасово розміщено в `/run` і видалено під час завершення інсталятора. Без цього файла зареєструйте Tailscale пізніше командою `just tailscale-login`.

Після встановлення `sudo just version` окремо покаже версію checkout і активного релізу, а `sudo just doctor` запустить діагностику лише для читання. Команди Home Pi Infra доступні з будь-якого каталогу; локальні рецепти проєкту мають пріоритет. Рекомендації щодо безпеки, сховища й незалежного розгортання застосунків наведені в [архітектурі](architecture.uk.md). Оновлення та обмеження rollback описані в [розділі відновлення](recovery.uk.md).
