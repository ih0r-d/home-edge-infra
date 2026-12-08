# Home Pi Infra

**A Personal Edge Server foundation for Raspberry Pi 5.** Home Pi Infra provisions a secure Ubuntu Server platform for independent applications, development workloads and experiments, with persistent runtime and workload data on a dedicated SSD.

[![Release](https://img.shields.io/github/v/release/ih0r-d/home-pi-infra?display_name=tag)](https://github.com/ih0r-d/home-pi-infra/releases)
[![CI](https://github.com/ih0r-d/home-pi-infra/actions/workflows/validate.yaml/badge.svg)](https://github.com/ih0r-d/home-pi-infra/actions/workflows/validate.yaml)
[![Platform](https://img.shields.io/badge/platform-Ubuntu%20Server%2024.04%20%7C%20ARM64-blue)](docs/installation.md)

Physical Raspberry Pi 5 verification: v0.1.3 installation and v0.1.3→v0.1.4 update succeeded; global Just commands from the home directory and doctor checks passed. mDNS warning was resolved and Docker/containerd SSD storage was checked. Docker non-root access, rollback, reboot acceptance and v0.1.5 are not hardware-verified.

## Key features

- Ansible-based provisioning with release checksums and configuration validation.
- Ubuntu boots and remains accessible over SSH and Tailscale when the workload SSD is unavailable.
- Docker and containerd persistent data are guarded by the configured SSD filesystem UUID.
- Independent Docker Compose projects and native systemd applications remain operator-managed.
- SSH key authentication and UFW security defaults; Docker-published ports bind to loopback by default.
- Optional Docker group access for configured users, without changing Docker socket permissions.
- Optional Tailscale enrollment, Samba file sharing, Cockpit administration and Restic backups.
- Just commands for installation lifecycle, diagnostics and administration.

## Architecture

```mermaid
flowchart LR
    Operator[Operator: SSH over LAN or Tailscale] --> OS[Ubuntu Server on microSD]
    OS --> Infra[Ansible infrastructure]
    Infra --> Docker[Docker Engine]
    Infra --> Containerd[containerd]
    Infra --> Native[Independent native systemd services]
    Docker --> SSD[Existing SSD mounted at /srv]
    Containerd --> SSD
    Native --> SSD
    SSD --> Apps[/srv/apps · /srv/services · /srv/lab · /srv/storage/]
    Optional[Optional: Tailscale · Samba · Cockpit · Restic] --> OS
    Apps --> Workloads[Operator-managed application data]
```

microSD stores Ubuntu, infrastructure tooling and system configuration. The SSD holds Docker and containerd state and persistent workloads. The infrastructure verifies the SSD UUID before configuring storage-dependent services. It does not manage the lifecycle of application projects.

## Requirements

- Raspberry Pi 5, ARM64, 16 GB RAM recommended by the project hardware profile.
- Ubuntu Server 24.04 LTS on a microSD card.
- An existing, formatted ext4 SSD with its filesystem UUID available; installation does not partition or format disks.
- SSH access and a validated host configuration based on [`config/config.example.yaml`](config/config.example.yaml).

Prepare the configuration with the UUID of the existing SSD and choose a fictional or real administrator account as appropriate:

```yaml
system_hostname: edge-pi
storage_device_uuid: "12345678-1234-4234-8234-123456789abc" # replace with the SSD UUID
docker_authorized_users:
  - operator
samba_enabled: false
cockpit_enabled: false
backup_enabled: false
```

## Quick Start

Prepare a private `config.yaml`, set `storage_device_uuid` to the existing SSD UUID, and keep the file outside Git. Copy it to the Pi, open an SSH session, and run the installer on the Raspberry Pi itself:

```bash
# From your workstation (replace with the Pi's reserved LAN address):
scp "$HOME/config.yaml" operator@192.0.2.10:~/config.yaml
ssh operator@192.0.2.10
```

Run this command in the SSH session on the Raspberry Pi:

```bash
curl -fsSL https://raw.githubusercontent.com/ih0r-d/home-pi-infra/v0.1.5/install.sh \
  | sudo bash -s -- --version 0.1.5 --config "$HOME/config.yaml"
```

The installer checks Ubuntu and ARM64, verifies the release archive, validates configuration and runs the existing Ansible bootstrap and readiness checks. It activates the release only after those checks pass. See [installation](docs/installation.md) for optional Tailscale key delivery and details.

## Manage from any directory

After provisioning, the Just launcher makes Home Pi Infra recipes available globally. A project-local Justfile keeps priority for recipes it defines; the launcher routes the Home Pi Infra commands to the active release when the local file does not define that recipe.

```bash
sudo just version
sudo just doctor
sudo just bootstrap
sudo just deploy
sudo just update 0.1.5
sudo just rollback 0.1.3
sudo just tailscale-login
```

`doctor` is read-only. Updates and rollback reuse the existing configuration and provision the selected infrastructure release before changing the active pointer. When migrating from v0.1.4, the prior installer performs the initial download and dependency setup, so those early lines retain its presentation; the target v0.1.5 callback compacts provisioning output. Later lifecycle operations use the full stage runner. Rollback switches infrastructure code only: it does not reverse system package changes or restore application data. See [updates and recovery](docs/recovery.md).

Bootstrap, deploy, update, rollback, dependencies and doctor accept `verbose=true`; the installer accepts `--verbose`. Default output displays completed, running, pending, failed and disabled stages with the actual completed count. Native Ansible details are available in protected logs under `/var/log/home-pi-infra/` (30-day retention). CI and redirected output use sequential lines.

```text
Home Pi Infra · Bootstrap
  Stages: · Bootstrap pending
  · Bootstrap running [0/1]
changed: [fixture-pi]
Changed: 1  Warnings: 0  Failed: 0
✓ Bootstrap completed [1/1]. Log: /var/log/home-pi-infra/Bootstrap-<timestamp>.log
```

The example was captured from an isolated stage-runner fixture; it does not claim a v0.1.5 hardware run. Ansible emits changed task names, warnings and its changed/warning/failure summary between these status updates.

## Optional components

Enable components only when needed:

- **Tailscale** — remote administration; manual enrollment is available through `sudo just tailscale-login`.
- **Samba** — LAN file sharing of `/srv/storage`.
- **Cockpit** — optional web-based host administration.
- **Restic** — optional configured backup service.

The infrastructure does not deploy or supervise application projects. Operators can run separate Docker Compose projects or native systemd services with dedicated application users, SSD mount dependencies and UUID checks.

Set `docker_authorized_users` in `config.yaml` to grant selected existing users access to Docker without `sudo`. Docker group membership grants root-equivalent privileges. Users must start a new SSH session before the updated group membership is available.

## Documentation

| English | Українською |
| --- | --- |
| [Installation](docs/installation.md) · [Architecture](docs/architecture.md) · [Recovery](docs/recovery.md) · [Raspberry Pi acceptance checklist](docs/acceptance.md) | [Встановлення](docs/installation.uk.md) · [Архітектура](docs/architecture.uk.md) · [Відновлення](docs/recovery.uk.md) · [Приймальний список Raspberry Pi](docs/acceptance.uk.md) |
