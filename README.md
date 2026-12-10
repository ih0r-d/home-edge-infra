# Home Edge Infra

**Declarative infrastructure for personal edge servers.** Set up a Raspberry Pi 5 for independent Docker Compose and native systemd applications. Ubuntu and infrastructure tooling live on microSD. Persistent workloads use an existing SSD.

[![Release](https://img.shields.io/github/v/release/ih0r-d/home-edge-infra?display_name=tag)](https://github.com/ih0r-d/home-edge-infra/releases)
[![CI](https://github.com/ih0r-d/home-edge-infra/actions/workflows/validate.yaml/badge.svg)](https://github.com/ih0r-d/home-edge-infra/actions/workflows/validate.yaml)
[![Platform](https://img.shields.io/badge/platform-Ubuntu%20Server%2024.04%20%7C%20ARM64-blue)](docs/installation.md)

## Quick Start

Use a Raspberry Pi 5 running Ubuntu Server 24.04 LTS ARM64 on microSD, with SSH access and an existing ext4 SSD. Prepare a private `config.yaml` based on the [configuration example](config/config.example.yaml). On the Pi, use `lsblk -f` to identify the SSD filesystem UUID. Replace the example UUID and use an existing account if granting access to Docker.

```yaml
system_hostname: home-edge
storage_device_uuid: "12345678-1234-4234-8234-123456789abc"
docker_authorized_users:
  - operator
```

```bash
# From your workstation. Replace the address and account with your Pi's.
scp "$HOME/config.yaml" operator@192.168.50.20:~/config.yaml
ssh operator@192.168.50.20

# In the SSH session on the Raspberry Pi.
curl -fsSL https://raw.githubusercontent.com/ih0r-d/home-edge-infra/v0.1.7/install.sh \
  | sudo /bin/bash -p -s -- --version 0.1.7 --config "$HOME/config.yaml"

hei --version
sudo hei doctor
```

The installer verifies the release checksum and SSD configuration, provisions the host and activates the release after readiness checks pass. See [installation](docs/installation.md) for identifying the SSD and supplying an optional Tailscale key.

## Manage the server

Run `hei` from any directory. It selects the active infrastructure release. Ordinary `just` continues to discover local project Justfiles.

Run `hei --help` for the eight operator commands or `hei apply --help` for component help.

| Operation | Command |
| --- | --- |
| Full reconciliation | `sudo hei apply all` |
| Reconcile Cockpit only | `sudo hei apply cockpit` |
| Read-only diagnostics | `sudo hei doctor` |
| Status and logs | `hei status cockpit --details`, `hei logs cockpit --lines 100` |
| Update and rollback | `sudo hei update 0.1.7`, `sudo hei rollback VERSION` (verified targets only) |
| Integration login and backups | `sudo hei login tailscale`, `sudo hei backup run` |

Use published versions for installation and update. On a Home Pi Infra v0.1.5 host, start with `sudo just update 0.1.6`.
v0.1.7 accepts v0.1.6 as an upgrade source. No earlier release is an eligible rollback target from v0.1.7. See [migration and recovery](docs/recovery.md) for the lifecycle instructions.

Interactive output shows current Ansible activity, stage progress and elapsed time. Use `--verbose` for native
diagnostics. Logs are protected under `/var/log/home-edge-infra/` and retained for 30 days.

## Architecture

```mermaid
flowchart LR
    SSH[SSH and HEI] --> OS[Ubuntu and system configuration on microSD]
    OS --> Docker[Docker Engine]
    OS --> Containerd[containerd]
    OS --> Native[Independent native systemd applications]
    Docker --> SSD[Existing ext4 SSD at /srv]
    Containerd --> SSD
    Native --> SSD
    OS --> Optional[Optional: Tailscale, Samba, Cockpit, Restic]
```

- SSD paths: `/srv/docker`, `/srv/containerd`, `/srv/services`, `/srv/apps`, `/srv/lab`, `/srv/storage`, `/srv/backups` and `/srv/logs`.
- Docker and containerd have UUID checks and mount dependencies. Independent applications keep their own lifecycle.
- SSH defaults to key authentication. Docker defaults published ports to loopback.
- Docker group membership grants root-equivalent access. A new SSH session is required after updating membership.
- Optional Tailscale provides remote access, Samba shares files, Cockpit provides host administration, and Restic manages configured backups.

## Hardware verification

The operator verified the v0.1.5 to v0.1.6 migration on Raspberry Pi 5 with Ubuntu Server 24.04 ARM64,
including SSD-backed Docker and containerd, an independent ARM64 Nginx workload, and private access through
manually configured Tailscale Serve. See the [hardware checklist](docs/acceptance.md) for pending checks
and the separate v0.1.7 acceptance record.

## Documentation

| English | Українською |
| --- | --- |
| [Installation](docs/installation.md) · [Architecture](docs/architecture.md) · [Recovery](docs/recovery.md) | [Встановлення](docs/installation.uk.md) · [Архітектура](docs/architecture.uk.md) · [Відновлення](docs/recovery.uk.md) |
| [Hardware checklist](docs/acceptance.md) · [Roadmap](docs/ROADMAP.md) | [Перевірка на обладнанні](docs/acceptance.uk.md) · [Дорожня карта](docs/ROADMAP.uk.md) |
