# Home Edge Infra

## Vision

Declarative infrastructure for personal edge servers. The supported baseline is Raspberry Pi 5 with Ubuntu Server 24.04 LTS ARM64.

The project provides automated infrastructure provisioning and a reliable foundation for independent personal applications, development workloads and experiments.

It is not a smart home platform or a custom application orchestration system.

## Hardware

| Component | Specification |
|---|---|
| Device | Raspberry Pi 5 |
| Architecture | ARM64 |
| RAM | 16 GB |
| System storage | 64 GB microSD |
| Workload storage | 256 GB SSD |
| Connectivity | Ethernet and Wi-Fi |

## Technology Stack

- Ubuntu Server 24.04 LTS
- Ansible
- YAML
- uv
- Just
- Docker Engine
- Docker Compose
- systemd
- Netplan
- OpenSSH
- UFW
- Tailscale
- Samba (optional)
- Cockpit (optional)
- Restic (optional)

## Installation Experience

The intended installation workflow:

1. Prepare Ubuntu using Raspberry Pi Imager.
2. Establish initial network connectivity and SSH access.
3. Provide a host configuration file.
4. Execute a single installation command.
5. Let Ansible automatically configure the infrastructure.

Run installation on the Raspberry Pi over SSH after publishing the target release.

```bash
curl -fsSL https://raw.githubusercontent.com/ih0r-d/home-edge-infra/v0.1.7/install.sh \
  | sudo /bin/bash -p -s -- --version 0.1.7 --config "$HOME/config.yaml"
```

The installer verifies the release and activates it after Ansible readiness checks. See the [installation guide](installation.md) and [migration procedure](recovery.md).

## Architecture

Ansible owns infrastructure provisioning.

The installer prepares dependencies and invokes Ansible.

Just orchestrates operations. The thin `hei` dispatcher selects the active release and exposes eight operator commands. Just orchestrates full and targeted Ansible reconciliation, and native Just continues to discover local projects.

Applications remain independent of infrastructure provisioning.

## Storage Architecture

microSD contains:

- Operating system.
- System packages.
- Infrastructure tooling.
- System configuration.
- Network and administrative access configuration.

SSD contains:

- Docker images and volumes.
- containerd persistent data.
- Application data.
- Databases.
- Shared files.
- Development workloads.
- Experiments.

SSD storage must be identified explicitly by UUID.

The operating system and administrative access must remain available when the SSD is unavailable.

SSD-dependent workloads must not write persistent data to microSD.

## Networking

- Standard Ubuntu networking.
- Ethernet and Wi-Fi.
- DHCP by default.
- Router-side DHCP reservations.
- SSH administration.
- Tailscale remote access.
- Support for residential networks behind CGNAT.
- Preservation of existing working network configuration.

## Application Ownership

Infrastructure provisioning must not control the lifecycle of independent user applications.

Applications may use Docker Compose or native systemd services.

There are no mandatory application containers.

## Non-Goals

- Home Assistant.
- Zigbee2MQTT.
- Mandatory MQTT infrastructure.
- Camera management.
- Kubernetes.
- Custom orchestration platforms.
- Separate management frameworks.
- Unnecessary architectural abstractions.

## Engineering Principles

- Simplicity.
- Automation through Ansible.
- Idempotent provisioning.
- Explicit configuration.
- Predictable behavior.
- Safe storage handling.
- Minimal dependencies.
- Preservation of existing working functionality.
- Incremental, targeted changes.

## Source of Truth

The existing implementation represents the current system behavior.

This document defines the approved target direction.

The roadmap defines approved implementation stages.

Differences between current and target behavior must be documented rather than silently resolved through unapproved architectural changes.

## Product roadmap

The [English roadmap](ROADMAP.md) and [Ukrainian roadmap](ROADMAP.uk.md) describe releases through v1.0.0. Ubuntu Server, Debian and Raspberry Pi OS Lite 64-bit on ARM64 and AMD64 are future v0.2.0 targets. Exact supported distribution releases will be selected during v0.2.0 planning.

## Release identity

`scripts/project.sh` defines the product name, slug, command, owner and default hostname for installed shell tooling and release packaging. `VERSION` defines the release version. `scripts/release.py` checks the duplicate values required by the standalone downloader, launcher, package and Ansible defaults. Legacy paths and names are explicit compatibility values.

## Release lifecycle

The physical `current` symlink identifies the active release. Each release owns its Ansible reconciliation and operator commands. Rollback requires an explicitly verified source and target pair, a trusted installed target and compatible host configuration. v0.1.7 supports upgrading from v0.1.6 and the transitional path from v0.1.5 through v0.1.6. v0.1.7 has no eligible historical rollback target. See [recovery](recovery.md) for activation recovery and operating system and data recovery boundaries.

## Publishing the transition release

After review and validation, commit and push the migration changes to `main` before creating the version tag. Rename the GitHub repository from `home-pi-infra` to `home-edge-infra` in **Settings → General** and update the local remote:

```bash
git remote set-url origin https://github.com/ih0r-d/home-edge-infra.git
git fetch origin main
git tag -a v0.1.6 -m "Release v0.1.6"
git push origin v0.1.6
```

The tag runs the release workflow. It builds and publishes `home-edge-infra-0.1.6.tar.gz` with `SHA256SUMS.edge` and the byte-identical `home-pi-infra-0.1.6.tar.gz` with `SHA256SUMS`. The old installer requires the original archive root and one checksum entry naming its expected file. Later releases use the canonical archive prefix and `SHA256SUMS`.

Before upgrading the Pi, check that both manifests resolve from their respective repository paths and reference the expected files. Keep the old repository name available for the GitHub redirect.

```bash
gh release view v0.1.6 --repo ih0r-d/home-edge-infra --json assets --jq '.assets[].name'
curl -fsSL https://github.com/ih0r-d/home-pi-infra/releases/download/v0.1.6/SHA256SUMS
curl -fsSL https://github.com/ih0r-d/home-edge-infra/releases/download/v0.1.6/SHA256SUMS.edge
```

See [migration and recovery](recovery.md) for the commands on the Raspberry Pi.
