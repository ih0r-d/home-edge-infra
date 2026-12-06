# Системний план

[Зміст аудиту](README.md) · [English](../en/system-blueprint.md)

Єдиного installer немає. План описує успішну локальну підготовку з обліковим записом Ubuntu sudo від оператора, правильно налаштованим SSD, доступом до APT і registry та ввімкненими опційними модулями. Порожній UUID зупиняє bootstrap після base, тож частина ОС може вже змінитися. Реєстрація Tailscale, Samba passdb, ініціалізація Restic і запуск контейнерів виконуються окремо. Типові прапорці Tailscale, Samba, Cockpit, HA й Mosquitto ввімкнено, Restic та Zigbee вимкнено. Дві штатні команди дають лише нативні сервіси bootstrap і ресурси, підготовлені deploy. Стан виконання UNVERIFIED.

Дерево показує межу проєкту й очікувані похідні ресурси. Після одного bootstrap піддерев smart-home у /srv/services немає, якщо їх не створено раніше. Deploy створює конфіг і секрети, БД потрібен запуск. Backup опційний, пароль надається окремо. Пакетний і генерований вміст Ubuntu наведено як обмежені сімейства. Власники, життєвий цикл, налаштування й докази у [файловому](filesystem-inventory.md) та [системному](system-inventory.md) інвентарях.

```text
/
├── opt/home-pi-infra/                        [declared release location only]
├── etc/
│   ├── apt/{apt.conf.d,keyrings,sources.list.d}/
│   ├── {hostname,hosts,localtime,timezone,locale.gen,fstab}
│   ├── default/{locale,ufw}
│   ├── ssh/sshd_config.d/00-home-pi-infra.conf
│   ├── ufw/{ufw.conf,user.rules,user6.rules}
│   ├── docker/daemon.json
│   ├── containerd/config.toml
│   ├── cockpit/{cockpit.conf,ws-certs.d/}
│   ├── samba/smb.conf
│   ├── home-pi-infra/
│   │   ├── config.yaml                     [operator-supplied]
│   │   ├── generate-mqtt-passwords.py
│   │   ├── secrets/{mqtt-*.password,mqtt-passwords.sha256}
│   │   └── backup/{backup.env,repository.password}
│   └── systemd/system/
│       ├── {docker.service,containerd.service,docker.socket,smbd.service}.d/storage.conf
│       ├── {docker.service,containerd.service}.d/storage-guard.conf
│       ├── cockpit.socket.d/listen.conf
│       ├── home-pi-backup.{service,timer}
│       └── *.wants/                        [links as units are enabled]
├── srv/                                    [SSD mount]
│   ├── {docker,containerd}/                [engine runtime]
│   ├── services/
│   │   ├── homeassistant/config/{configuration,automations,scripts,scenes}.yaml
│   │   ├── homeassistant/config/{.storage,home-assistant_v2.db*,...}
│   │   ├── mosquitto/config/{mosquitto.conf,acl.conf,passwords}
│   │   ├── mosquitto/data/mosquitto.db
│   │   └── zigbee2mqtt/data/{configuration.yaml,mqtt-secret.yaml,database.db,...}
│   ├── storage/{Documents,Media,Projects,Shared}
│   └── {apps,backups}/                     [empty roots if unused]
├── usr/local/sbin/home-pi-backup
├── var/
│   ├── lib/{tailscale,samba,apt,dpkg,systemd/timesync}/
│   ├── lib/{docker,containerd}/             [inspected legacy paths]
│   ├── log/{samba,apt,unattended-upgrades,journal}/
│   └── cache/{home-pi-backup,apt}/
├── run/{containerd,docker.sock,tailscale,log/journal}
└── dev/{disk/by-uuid,serial/by-id}/        [existing udev links]
```

[config/defaults/storage.yaml:2-9](../../../config/defaults/storage.yaml#L2-L9) · [ansible/playbooks/tasks/provisioning.yaml:2-53](../../../ansible/playbooks/tasks/provisioning.yaml#L2-L53) · [ansible/playbooks/tasks/deployment-summary.yaml:2-20](../../../ansible/playbooks/tasks/deployment-summary.yaml#L2-L20)
