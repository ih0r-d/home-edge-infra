# Інвентар репозиторію

[Зміст аудиту](README.md) · [English](../en/repository-inventory.md)

Перевірено HEAD `1ac4bde0af298081d1d058162672c3b6fa527c66` разом з індексом і робочим деревом (199 наявних Git-видимих файлів). Знімок нижче фіксує наявні staged-видалення, змінений Compose й невідстежувану роль. Видалені заглушки є staged-видаленнями, їхні каталоги містять нові файли.

```text
D  ansible/roles/services_deploy/defaults/.gitkeep
D  ansible/roles/services_deploy/tasks/.gitkeep
D  ansible/roles/services_deploy/templates/.gitkeep
 M services/docker-compose.smart-home.yaml
?? ansible/roles/services_deploy/defaults/main.yaml
?? ansible/roles/services_deploy/tasks/disabled.yaml
?? ansible/roles/services_deploy/tasks/environment.yaml
?? ansible/roles/services_deploy/tasks/fingerprints.yaml
?? ansible/roles/services_deploy/tasks/main.yaml
?? ansible/roles/services_deploy/tasks/reconcile.yaml
?? ansible/roles/services_deploy/tasks/validate.yaml
?? ansible/roles/services_deploy/templates/compose.env.j2
```

Історія йде від локального Ansible (`576b5a5`) через SSD (`076ae64`), Docker (`fba68bf`), security/Tailscale/Samba/Cockpit/Restic до Compose і ролей сервісів. Окремий сервіс камер з’явився в `aaea1a9`, вилучено в `3e2ab17`. HEAD додає provisioning Zigbee. Початкові заглушки не дають встановлення чи відновлення. `.gitignore` охоплює env, каталоги секретів, суфікси ключів, кеші й редактори, з винятками для прикладів і завдань ролей. `.ruff_cache` має власне правило. Наявні ігноровані дерева `.ansible/`, `.idea/`, `.ruff_cache/`, `.venv/` і байткод Mosquitto. Порожні каталоги кешів `.ansible/{roles,modules,collections}`, `.venv/.ansible` і `.ruff_cache/0.17.6`. Кеші й IDE обліковано за шляхами як похідний стан, метадані інструментів і колекцій перевірено за потреби.

[.gitignore:1-43](../../../.gitignore#L1-L43)

## Файли нульового розміру

```text
.github/workflows/release.yaml
.github/workflows/validate.yaml
.sops.yaml
ansible/roles/backup/files/.gitkeep
ansible/roles/base/files/.gitkeep
ansible/roles/base/handlers/.gitkeep
ansible/roles/base/templates/.gitkeep
ansible/roles/cockpit/files/.gitkeep
ansible/roles/docker/files/.gitkeep
ansible/roles/homeassistant/files/.gitkeep
ansible/roles/homeassistant/handlers/.gitkeep
ansible/roles/mosquitto/handlers/.gitkeep
ansible/roles/mosquitto/templates/.gitkeep
ansible/roles/samba/files/.gitkeep
ansible/roles/security/files/.gitkeep
ansible/roles/services_common/files/.gitkeep
ansible/roles/services_common/handlers/.gitkeep
ansible/roles/services_common/templates/.gitkeep
ansible/roles/services_deploy/files/.gitkeep
ansible/roles/services_deploy/handlers/.gitkeep
ansible/roles/storage/files/.gitkeep
ansible/roles/storage/handlers/.gitkeep
ansible/roles/storage/templates/.gitkeep
ansible/roles/tailscale/files/.gitkeep
ansible/roles/tailscale/handlers/.gitkeep
ansible/roles/tailscale/templates/.gitkeep
ansible/roles/zigbee2mqtt/files/.gitkeep
ansible/roles/zigbee2mqtt/handlers/.gitkeep
docs/architecture.md
docs/installation.md
docs/recovery.md
install.sh
scripts/doctor.sh
scripts/update.sh
```

## Перелік видимих Git файлів

```text
.ansible-lint
.editorconfig
.github/workflows/release.yaml
.github/workflows/validate.yaml
.gitignore
.python-version
.sops.yaml
.yamllint.yaml
README.md
VERSION
ansible/ansible.cfg
ansible/inventory.yaml
ansible/playbooks/bootstrap.yaml
ansible/playbooks/deploy.yaml
ansible/playbooks/tasks/configuration.yaml
ansible/playbooks/tasks/deployment-preflight.yaml
ansible/playbooks/tasks/deployment-summary.yaml
ansible/playbooks/tasks/deployment.yaml
ansible/playbooks/tasks/preflight.yaml
ansible/playbooks/tasks/provisioning.yaml
ansible/playbooks/tasks/summary.yaml
ansible/requirements.yaml
ansible/roles/backup/defaults/main.yaml
ansible/roles/backup/files/.gitkeep
ansible/roles/backup/handlers/main.yaml
ansible/roles/backup/tasks/configure.yaml
ansible/roles/backup/tasks/main.yaml
ansible/roles/backup/tasks/packages.yaml
ansible/roles/backup/tasks/service.yaml
ansible/roles/backup/tasks/validate.yaml
ansible/roles/backup/templates/backup.env.j2
ansible/roles/backup/templates/backup.service.j2
ansible/roles/backup/templates/backup.sh.j2
ansible/roles/backup/templates/backup.timer.j2
ansible/roles/base/defaults/main.yaml
ansible/roles/base/files/.gitkeep
ansible/roles/base/handlers/.gitkeep
ansible/roles/base/tasks/hostname.yaml
ansible/roles/base/tasks/locale.yaml
ansible/roles/base/tasks/main.yaml
ansible/roles/base/tasks/packages.yaml
ansible/roles/base/tasks/timesync.yaml
ansible/roles/base/tasks/timezone.yaml
ansible/roles/base/templates/.gitkeep
ansible/roles/cockpit/defaults/main.yaml
ansible/roles/cockpit/files/.gitkeep
ansible/roles/cockpit/handlers/main.yaml
ansible/roles/cockpit/tasks/configure.yaml
ansible/roles/cockpit/tasks/firewall.yaml
ansible/roles/cockpit/tasks/main.yaml
ansible/roles/cockpit/tasks/packages.yaml
ansible/roles/cockpit/tasks/service.yaml
ansible/roles/cockpit/tasks/validate.yaml
ansible/roles/cockpit/templates/cockpit.conf.j2
ansible/roles/cockpit/templates/listen.conf.j2
ansible/roles/docker/defaults/main.yaml
ansible/roles/docker/files/.gitkeep
ansible/roles/docker/handlers/main.yaml
ansible/roles/docker/tasks/configure.yaml
ansible/roles/docker/tasks/main.yaml
ansible/roles/docker/tasks/packages.yaml
ansible/roles/docker/tasks/repository.yaml
ansible/roles/docker/tasks/service.yaml
ansible/roles/docker/tasks/validate.yaml
ansible/roles/docker/templates/containerd.toml.j2
ansible/roles/docker/templates/daemon.json.j2
ansible/roles/docker/templates/storage-guard.conf.j2
ansible/roles/docker/templates/storage.conf.j2
ansible/roles/homeassistant/defaults/main.yaml
ansible/roles/homeassistant/files/.gitkeep
ansible/roles/homeassistant/handlers/.gitkeep
ansible/roles/homeassistant/tasks/configure.yaml
ansible/roles/homeassistant/tasks/directories.yaml
ansible/roles/homeassistant/tasks/firewall.yaml
ansible/roles/homeassistant/tasks/main.yaml
ansible/roles/homeassistant/tasks/validate.yaml
ansible/roles/homeassistant/templates/configuration.yaml.j2
ansible/roles/mosquitto/defaults/main.yaml
ansible/roles/mosquitto/files/generate-passwords.py
ansible/roles/mosquitto/handlers/.gitkeep
ansible/roles/mosquitto/tasks/configure.yaml
ansible/roles/mosquitto/tasks/directories.yaml
ansible/roles/mosquitto/tasks/main.yaml
ansible/roles/mosquitto/tasks/passwords.yaml
ansible/roles/mosquitto/tasks/secrets.yaml
ansible/roles/mosquitto/tasks/validate.yaml
ansible/roles/mosquitto/templates/.gitkeep
ansible/roles/samba/defaults/main.yaml
ansible/roles/samba/files/.gitkeep
ansible/roles/samba/handlers/main.yaml
ansible/roles/samba/tasks/configure.yaml
ansible/roles/samba/tasks/firewall.yaml
ansible/roles/samba/tasks/main.yaml
ansible/roles/samba/tasks/packages.yaml
ansible/roles/samba/tasks/service.yaml
ansible/roles/samba/tasks/storage.yaml
ansible/roles/samba/tasks/users.yaml
ansible/roles/samba/tasks/validate.yaml
ansible/roles/samba/templates/smb.conf.j2
ansible/roles/samba/templates/storage.conf.j2
ansible/roles/security/defaults/main.yaml
ansible/roles/security/files/.gitkeep
ansible/roles/security/handlers/main.yaml
ansible/roles/security/tasks/firewall.yaml
ansible/roles/security/tasks/main.yaml
ansible/roles/security/tasks/packages.yaml
ansible/roles/security/tasks/ssh.yaml
ansible/roles/security/tasks/updates.yaml
ansible/roles/security/templates/auto-upgrades.conf.j2
ansible/roles/security/templates/sshd.conf.j2
ansible/roles/security/templates/unattended-upgrades.conf.j2
ansible/roles/services_common/defaults/main.yaml
ansible/roles/services_common/files/.gitkeep
ansible/roles/services_common/handlers/.gitkeep
ansible/roles/services_common/tasks/directories.yaml
ansible/roles/services_common/tasks/main.yaml
ansible/roles/services_common/tasks/validate.yaml
ansible/roles/services_common/templates/.gitkeep
ansible/roles/services_deploy/defaults/main.yaml
ansible/roles/services_deploy/files/.gitkeep
ansible/roles/services_deploy/handlers/.gitkeep
ansible/roles/services_deploy/tasks/disabled.yaml
ansible/roles/services_deploy/tasks/environment.yaml
ansible/roles/services_deploy/tasks/fingerprints.yaml
ansible/roles/services_deploy/tasks/main.yaml
ansible/roles/services_deploy/tasks/reconcile.yaml
ansible/roles/services_deploy/tasks/validate.yaml
ansible/roles/services_deploy/templates/compose.env.j2
ansible/roles/storage/defaults/main.yaml
ansible/roles/storage/files/.gitkeep
ansible/roles/storage/handlers/.gitkeep
ansible/roles/storage/tasks/directories.yaml
ansible/roles/storage/tasks/main.yaml
ansible/roles/storage/tasks/mount.yaml
ansible/roles/storage/tasks/validate.yaml
ansible/roles/storage/templates/.gitkeep
ansible/roles/tailscale/defaults/main.yaml
ansible/roles/tailscale/files/.gitkeep
ansible/roles/tailscale/handlers/.gitkeep
ansible/roles/tailscale/tasks/main.yaml
ansible/roles/tailscale/tasks/packages.yaml
ansible/roles/tailscale/tasks/repository.yaml
ansible/roles/tailscale/tasks/service.yaml
ansible/roles/tailscale/templates/.gitkeep
ansible/roles/zigbee2mqtt/defaults/main.yaml
ansible/roles/zigbee2mqtt/files/.gitkeep
ansible/roles/zigbee2mqtt/handlers/.gitkeep
ansible/roles/zigbee2mqtt/tasks/configure.yaml
ansible/roles/zigbee2mqtt/tasks/directories.yaml
ansible/roles/zigbee2mqtt/tasks/main.yaml
ansible/roles/zigbee2mqtt/tasks/secrets.yaml
ansible/roles/zigbee2mqtt/tasks/validate.yaml
ansible/roles/zigbee2mqtt/templates/configuration.yaml.j2
ansible/roles/zigbee2mqtt/templates/mqtt-secret.yaml.j2
config/config.example.yaml
config/defaults/backup.yaml
config/defaults/cockpit.yaml
config/defaults/docker.yaml
config/defaults/homeassistant.yaml
config/defaults/infrastructure.yaml
config/defaults/mosquitto.yaml
config/defaults/samba.yaml
config/defaults/security.yaml
config/defaults/storage.yaml
config/defaults/system.yaml
config/defaults/tailscale.yaml
config/defaults/zigbee2mqtt.yaml
docs/architecture.md
docs/installation.md
docs/recovery.md
install.sh
just/administration.just
just/backup.just
just/deployment.just
just/homeassistant.just
just/infrastructure.just
just/mqtt.just
just/network.just
just/services.just
just/setup.just
just/storage.just
just/validation.just
just/zigbee2mqtt.just
justfile
pyproject.toml
scripts/doctor.sh
scripts/format-yaml.py
scripts/update.sh
scripts/validate-config.py
services/.env.example
services/docker-compose.smart-home.yaml
services/docker-compose.yaml
services/homeassistant/automations.yaml
services/homeassistant/scenes.yaml
services/homeassistant/scripts.yaml
services/mosquitto/acl.conf
services/mosquitto/mosquitto.conf
services/zigbee2mqtt/configuration.yaml
uv.lock
```
