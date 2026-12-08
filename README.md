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
curl -fsSL https://raw.githubusercontent.com/ih0r-d/home-edge-infra/v0.1.6/install.sh \
  | sudo bash -s -- --version 0.1.6 --config "$HOME/config.yaml"

hei version
sudo hei doctor
```

The installer verifies the release checksum and SSD configuration, provisions the host and activates the release after readiness checks pass. See [installation](docs/installation.md) for identifying the SSD and supplying an optional Tailscale key.

## Manage the server

Run `hei` from any directory. It selects the active infrastructure release. Ordinary `just` continues to discover local project Justfiles.

| Command | Purpose |
| --- | --- |
| `hei --list` | List operations |
| `hei version` | Show source and installed versions |
| `sudo hei doctor` | Diagnose the system without repairs |
| `sudo hei bootstrap` | Reconcile infrastructure |
| `sudo hei deploy` | Verify platform readiness |
| `sudo hei update 0.1.6` | Install and activate a published release |
| `sudo hei rollback 0.1.5` | Reconcile and activate a previously installed release |
| `sudo hei tailscale-login` | Enroll the host interactively |

On a Home Pi Infra v0.1.5 host, start the migration with `sudo just update 0.1.6`. After migration use `hei`. The older installer handles the first download and displays its original progress. See [migration and recovery](docs/recovery.md) before updating or rolling back.

Default output shows stages, changes and warnings. To see native Ansible output, run `sudo hei bootstrap verbose=true`. Detailed logs are protected under `/var/log/home-edge-infra/` and retained for 30 days. The interactive Tailscale authentication URL is shown in the session.

The final lines of a real Ansible deploy through the installed launcher in an isolated test, with the temporary log path shortened:

```text
Changed: 0 | Warnings: 2 | Failed: 0
[OK] Platform readiness verified
Log: <fixture log>
```

The test deliberately emits two warnings. Normal readiness checks report their own counts.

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

On physical Raspberry Pi 5 hardware, v0.1.3 installation, updates to v0.1.4 and v0.1.5, doctor, SSD and runtime roots, and v0.1.5 bootstrap and deploy with zero changes were verified. The mDNS deprecation warning was resolved. Fresh v0.1.5 installation, v0.1.6 migration, Docker access without sudo, rollback, reboot and operation without the SSD remain pending physical acceptance.

## Documentation

| English | Українською |
| --- | --- |
| [Installation](docs/installation.md) · [Architecture](docs/architecture.md) · [Recovery](docs/recovery.md) | [Встановлення](docs/installation.uk.md) · [Архітектура](docs/architecture.uk.md) · [Відновлення](docs/recovery.uk.md) |
| [Hardware checklist](docs/acceptance.md) · [Roadmap](docs/ROADMAP.md) | [Перевірка на обладнанні](docs/acceptance.uk.md) · [Дорожня карта](docs/ROADMAP.uk.md) |
