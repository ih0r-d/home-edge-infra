# System blueprint

[Audit index](README.md) · [Українська](../uk/system-blueprint.md)

There is no single project installer. The blueprint describes successful local provisioning with an operator-created Ubuntu sudo account, a correctly configured SSD, apt/distro and registry access, and optional modules where enabled. Empty UUID stops bootstrap after base tasks, so base state can already change. Tailscale authentication, the Samba passdb, Restic repository initialization and an application container start are separate operations. The default policy enables Tailscale, Samba, Cockpit, HA and Mosquitto variables. Restic and Zigbee are off. Only native services enabled by bootstrap plus deploy-prepared resources are expected from the two normal commands. Observed runtime state is UNVERIFIED.

The tree shows project scope and closely related generated families. After bootstrap only, smart-home /srv/service subtrees are absent unless previously created. Deploy creates service configuration and credentials; database files require runtime. Backup is optional and the password is supplied outside provisioning. Ubuntu package contents and generated files are summarized by bounded families. Exact ownership, lifecycle, effective settings and origin references are in [filesystem inventory](filesystem-inventory.md) and [system inventory](system-inventory.md).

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
