# Home Pi Infra

## Vision

A lightweight, general-purpose Personal Edge Server running on Raspberry Pi.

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

The intended remote installation interface is:

```bash
curl -fsSL https://raw.githubusercontent.com/ih0r-d/home-pi-infra/main/install.sh | bash -s -- --config ~/config.yaml
```

This is a target interface. Its implementation and runtime behavior must be verified before being described as operational.

## Architecture

Ansible owns infrastructure provisioning.

The installer prepares dependencies and invokes Ansible.

Just provides operational and administrative commands.

Applications remain independent from infrastructure provisioning.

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
- Custom management CLI.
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
