# Home Pi Infra — Roadmap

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

## Current Status

The actual completion status must be reconciled with Git history and the working tree.

Do not infer completion from previous reports alone.

## Completion Criteria

The project is complete when the documented installation workflow provisions a usable Raspberry Pi server and the
required behavior is verified on actual hardware.
