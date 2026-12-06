# Phase 01 — Personal Edge Server architecture

[Українська](architecture.uk.md) · [Historical audit at cb94a05](audit/en/README.md)

## Platform and ownership

The target is a single Raspberry Pi 5 with 16 GB RAM, Ubuntu Server 24.04 LTS ARM64 on a 64 GB microSD, and an existing ext4 filesystem on a dedicated 256 GB SSD mounted at `/srv`. Ansible runs on the Pi through Just and uv. The operator can reach the host over LAN SSH or an enrolled Tailscale connection behind CGNAT.

```mermaid
flowchart LR
    Operator[Operator on LAN or tailnet] --> SSH[Host SSH]
    SSH --> Platform[Current: local Ansible and Just]
    Platform --> Host[Ubuntu, systemd and host security]
    Platform --> Engine[Docker Engine, containerd and Compose CLI]
    Platform --> Optional[Optional: Samba, Cockpit and Restic]
    Host --> SSD[Existing ext4 SSD at /srv]
    Engine --> Roots[Engine state at /srv/docker and /srv/containerd]
    Roots --> SSD
    SSH --> Workloads[Operator-owned: systemd services or Compose projects]
    Workloads --> Apps[Descriptors and data under /srv/apps]
    Apps --> SSD
```

| Path | Responsibility |
| --- | --- |
| `/etc/home-pi-infra/config.yaml` | Operator-maintained overrides for the infrastructure. Keep it root-owned. |
| `/srv/docker`, `/srv/containerd` | Docker and containerd persistent data roots. |
| `/srv/services` | Reserved for infrastructure-managed data and any retained legacy data. The baseline provisions the directory and defines no application inside it. |
| `/srv/apps/<app>/deploy`, `/srv/apps/<app>/data` | Suggested layout for an independent application's descriptors and persistent data. The operator sets ownership on each app's own directories. |
| `/srv/storage`, `/srv/backups` | Separate shared-file and backup staging paths. The existing Restic repository is configured independently. |

## Configuration and entry points

The platform defaults in `config/defaults/` are grouped by system, infrastructure, storage, Docker, security, Tailscale, Samba, Cockpit and backup. Use [config/config.example.yaml](../config/config.example.yaml) to prepare the host overrides and set the UUID of the already formatted SSD. Samba and Cockpit are opt-in through `samba_enabled` and `cockpit_enabled`. Restic and its timer retain their existing enable flags. The Tailscale client retains its existing provisioning and operator enrollment flow.

`just bootstrap` is the provisioning entry point on Ubuntu. It configures the host, SSD and enabled native components. `just deploy` remains the command name for compatibility and now runs the read-only platform readiness playbook. It checks the SSD UUID, physical workspace directories, active runtime units and Docker data root. `docker compose version` checks the installed plugin without loading a project. The baseline has no Compose model or application environment file. The readiness result is independent of whether any application containers exist or are running. It expects the standard `/srv/services` and `/srv/apps` workspace paths.

`just config-check` checks the defaults and example. To additionally check an existing host override file before provisioning, run `uv run --locked python scripts/validate-config.py /etc/home-pi-infra/config.yaml` from the checkout with permission to read the file. This check rejects duplicate and unknown keys, including retired keys. The Ansible host configuration loader itself remains unchanged.

### Validation scope

`just validate` runs Ansible syntax checks, active YAML lint, offline Ansible lint using installed collections, and configuration validation. Install the project tools and collections with `just dependencies` before validation. `just lint-yaml` applies `.yamllint.yaml` in strict mode to `ansible/`, `config/`, `.github/`, `.ansible-lint`, `.yamllint.yaml` and `.sops.yaml`. Add new active YAML directories to this explicit list when introducing them.

`just lint-audit-yaml` applies the same rules separately to `docs/audit/` and returns the linter's exit code. The archived inventories have existing indentation errors and line-length warnings. Those diagnostics belong to this separate check.

## Independent workloads

Run native services using their own systemd units and service accounts. Configure each unit's mount dependencies and verify that its data directory is on the SSD before starting it. For a container app, keep its own Compose file under `/srv/apps/<app>/deploy`, give it an explicit unique Compose project name, and point persistent data at the SSD-backed app directory. Run standard `docker compose` commands against that app's actual file from its workspace. Each operator manages startup, exposure, updates and recovery for their own workloads. The platform readiness command leaves those projects and units alone. Shared Docker daemon maintenance can still interrupt their containers.

## Existing installations and migration

Phase 01 removes Home Assistant, Zigbee2MQTT, Mosquitto, the old Compose project and the remaining camera assumptions from repository-managed provisioning. MQTT is deferred to a future independent optional module. The phase makes no live decommissioning decisions.

If an existing Pi has the old Compose project, smart-home paths below `/srv/services`, MQTT secrets below `/etc/home-pi-infra/secrets`, a configured Zigbee coordinator or old firewall rules, plan a separate migration. Inventory the live workloads and any dependent clients. Preserve the old release, project definition, protected credentials, Home Assistant configuration and recorder data, Zigbee coordinator state and keys, broker persistence and any camera data. Test recovery before changing the old services, firewall rules or data. Review the legacy host overrides against the new defaults and explicitly keep Samba or Cockpit enabled if needed. The new defaults skip those roles without stopping already-running units. If Samba is still serving files, keep its flag enabled before running bootstrap. The storage role can otherwise reset the shared directory's metadata without the Samba role reapplying its share permissions.

| Audit finding | Phase 01 status |
| --- | --- |
| DEP-01 | **Resolved by removal** for the former smart-home deployment entry point. `deploy` now verifies the host. A generic application lifecycle is outside this phase. |
| APP-02 | **Resolved by removal** for active smart-home provisioning. Configuration drift in legacy deployments remains a separate migration concern. |
| SUP-02 | **Resolved by removal** from the managed baseline. Home Assistant and its embedded go2rtc are outside the baseline. Existing images and third-party workloads still need independent inventory. |
| SUP-03 | **Resolved by removal** from the managed baseline. Any retained Mosquitto 2.0.22 installation still needs its own advisory review. |

The historical findings remain in the [audit register](audit/en/findings-register.md). Broader storage, security, backup, release integrity and application lifecycle work remains open. Phase 01 used static checks and an isolated readiness test with simulated storage and Docker responses. Live Pi readiness remains unverified.
