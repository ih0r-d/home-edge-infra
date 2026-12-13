# Home Edge Infra — Roadmap

[Українська](ROADMAP.uk.md)

## Execution Rules

- Follow the approved phase order.
- Work on one approved phase or task at a time.
- Do not introduce additional phases without user approval.
- Do not modify completed phases without a concrete reason and explicit approval.
- Verify the current repository state before assigning completion status.
- Every implementation phase requires validation and user acceptance.
- Commits require explicit user authorization.

## Phase 00 — Comprehensive Audit

- Review existing architecture.
- Identify implementation defects.
- Review dependencies and security risks.
- Document findings.
- Preserve historical audit results.

## Phase 01 — Architecture Reset

- Remove Home Assistant.
- Remove Zigbee2MQTT.
- Remove mandatory MQTT infrastructure.
- Remove camera-related infrastructure.
- Preserve existing Ansible infrastructure roles.
- Support a server without mandatory application containers.

## Phase 02 — Configuration & Bootstrap

- Maintain simple YAML configuration.
- Validate required configuration.
- Establish standard initial network and SSH access.
- Preserve existing Ansible provisioning architecture.
- Remove only demonstrated configuration defects.

## Phase 03 — Storage & Runtime Hardening

- Verify SSD identification and mounting.
- Keep persistent workload data on SSD.
- Verify Docker and containerd storage configuration.
- Protect microSD against workload data fallback.
- Preserve operating system and SSH availability without SSD.
- Resolve storage ownership conflicts.

## Phase 04 — Security & Networking

- Review SSH configuration.
- Review firewall configuration.
- Verify Docker network exposure.
- Configure Tailscale.
- Preserve working network connectivity.
- Verify administrative access.

## Phase 05 — Application Workspace

- Define application and experiment directories.
- Define storage ownership boundaries.
- Support independent Docker Compose applications.
- Support native systemd workloads.
- Preserve user-managed application lifecycle.

## Phase 06 — Installation & Lifecycle

- Implement the existing install.sh entry point.
- Support installation through curl.
- Automatically prepare required dependencies.
- Automatically execute existing Ansible provisioning.
- Implement safe infrastructure updates.
- Define rollback behavior.
- Reuse existing management interfaces.

## Phase 07 — Testing & Documentation

- Complete relevant automated tests.
- Implement CI/CD validation.
- Verify installation and configuration documentation.
- Maintain English and Ukrainian documentation.
- Document operational and recovery procedures.

## Phase 08 — Raspberry Pi Acceptance

- Install on actual Raspberry Pi hardware.
- Verify Ethernet and Wi-Fi connectivity.
- Verify SSH and Tailscale access.
- Verify SSD mounting.
- Verify Docker and containerd.
- Verify enabled optional services.
- Verify repeated provisioning.
- Verify boot without SSD.
- Verify backup and recovery.
- Resolve confirmed runtime defects.

## Product releases

| Version | Scope |
| --- | --- |
| 0.1.5 | Developer Experience |
| 0.1.6 | Rebranding, Migration and Reliability |
| 0.1.7 | Developer & Operator Experience |
| 0.2.0 | Universal Foundation |
| 0.3.0 | Observability and Operations |
| 0.4.0 | Networking and Connectivity |
| 0.5.0 | Backup and Disaster Recovery |
| 0.6.0 | Workload Experience |
| 0.7.0 | Security and Reliability |
| 0.8.0 | Integrations and Notifications |
| 0.9.0 | Stabilization |
| 1.0.0 | Stable Release |

v0.2.0 requires automatic platform detection and hardware-independent infrastructure. See the [approved platform matrix](#v020-platform-matrix).

The [approved storage architecture](storage-architecture.md) defines the layouts and validation contract for implementation in #18.

v0.1.6 retains the Raspberry Pi 5 and Ubuntu Server 24.04 LTS ARM64 baseline. See the [hardware checklist](acceptance.md) for confirmed and pending acceptance.

v0.1.7 preserves the upgrade path v0.1.5 → v0.1.6 → v0.1.7. Release rollback requires a verified source and target pair. No historical target is eligible from v0.1.7. Automated validation, full-system Ubuntu VM acceptance and physical Pi acceptance are tracked separately in [acceptance](acceptance.md).

v0.3.0 includes a custom HEI SSH MOTD. v0.4.0 includes declarative Tailscale Serve integration.

## v0.2.0 platform matrix

[Issue #8](https://github.com/ih0r-d/home-edge-infra/issues/8) approved seven target OS and architecture combinations for HEI v0.2.0.

The current verified HEI baseline is Ubuntu Server 24.04 LTS ARM64, with Raspberry Pi 5 as the reference hardware. The installer and Ansible preflight recognize all seven target combinations and enable provisioning only on Ubuntu 24.04 ARM64. The [acceptance checklist](acceptance.md) records the verification scope and pending full-system VM and physical Raspberry Pi acceptance.

| Operating system | ARM64 (`arm64`) | AMD64 (`amd64`) | Upstream lifecycle and official Docker Engine path |
| --- | --- | --- | --- |
| Ubuntu Server 24.04 LTS (Noble) | Target, current verified baseline | Target | Standard security maintenance through May 2029. Docker's Ubuntu APT repository supports both architectures. [Canonical](https://ubuntu.com/about/release-cycle) · [Docker](https://docs.docker.com/engine/install/ubuntu/) |
| Ubuntu Server 26.04 LTS (Resolute) | Target | Target | Standard security maintenance through May 2031. Docker's Ubuntu APT repository supports both architectures. [Canonical](https://ubuntu.com/about/release-cycle) · [Docker](https://docs.docker.com/engine/install/ubuntu/) |
| Debian 13 (Trixie) | Target | Target | Stable, with full support through 2028-08-09 and LTS through 2030-06-30. LTS architectures are still to be determined. Docker's Debian APT repository supports both architectures. [Debian releases](https://www.debian.org/releases/) · [Debian LTS](https://wiki.debian.org/LTS) · [Docker](https://docs.docker.com/engine/install/debian/) |
| Raspberry Pi OS Lite 64-bit (Trixie) | Target | Excluded | Raspberry Pi provides full package updates while Trixie is Debian stable. No official AMD64 Lite image is available. Docker directs ARM64 users to its official Debian `arm64` packages. [Images](https://www.raspberrypi.com/software/operating-systems/) · [Support policy](https://www.raspberrypi.com/for-industry/software-support/) · [Docker](https://docs.docker.com/engine/install/raspberry-pi-os/) |
| Debian 12 (Bookworm) | Excluded | Excluded | Oldstable under LTS through 2028-06-30 on both architectures. Docker still supports both. HEI v0.2.0 targets Debian 13. [Debian](https://www.debian.org/releases/bookworm/) · [Docker](https://docs.docker.com/engine/install/debian/) |
| Raspberry Pi OS Lite 64-bit (Bookworm, Legacy) | Excluded | Excluded | Raspberry Pi patches significant vulnerabilities with known exploits while Debian LTS applies. Docker documents the Debian `arm64` package path, and there is no official AMD64 Lite image. HEI v0.2.0 targets the current Trixie release. [Images](https://www.raspberrypi.com/software/operating-systems/) · [Support policy](https://www.raspberrypi.com/for-industry/software-support/) · [Docker](https://docs.docker.com/engine/install/raspberry-pi-os/) |

All 32-bit platforms, architectures other than ARM64 and AMD64, other distributions and releases, and Raspberry Pi OS Desktop and Full editions are outside the v0.2.0 matrix. Docker Engine 28 was the last major version to ship packages for 32-bit Raspberry Pi OS. [Docker](https://docs.docker.com/engine/install/raspberry-pi-os/)
