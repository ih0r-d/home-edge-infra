# Personal Edge Server architecture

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
| `/srv/docker` | Docker's persistent data root. |
| `/srv/containerd` | containerd's persistent data root. |
| `/srv/services` | Infrastructure service data and retained legacy data. |
| `/srv/apps` | Independent applications. Each app can use `<app>/deploy` for deployment files and `<app>/data` for persistent data. |
| `/srv/lab` | Experiment and development workspaces. |
| `/srv/storage` | Shared files. When enabled, Samba manages the default share's owner, group and mode. |
| `/srv/backups` | Backup staging. The Restic repository is configured separately. |
| `/srv/logs` | Persistent file logs for applications configured to use this path. |

Bootstrap prepares the eight top-level directories with `root:root` and mode `0755` by default and preserves the metadata of an existing shared directory. It verifies the configured SSD UUID before applying directory permissions. Configure infrastructure overrides in `/etc/home-edge-infra/config.yaml` and keep that file root-owned.

## Configuration and entry points

The platform defaults in `config/defaults/` are grouped by system, infrastructure, storage, Docker, security, Tailscale, Samba, Cockpit and backup. Use [config/config.example.yaml](../config/config.example.yaml) to prepare the host overrides and set the UUID of the already formatted SSD. Samba and Cockpit are opt-in through `samba_enabled` and `cockpit_enabled`. Restic and its timer retain their existing enable flags. Tailscale enrollment can use an optional protected key file or the existing manual `sudo hei login tailscale` command. Avahi advertises the configured host name over mDNS as `<hostname>.local`. UFW permits incoming UDP 5353 only to the IPv4 and IPv6 mDNS multicast destinations on every Ethernet and Wi-Fi interface, independent of default-route priority; loopback, Docker and Tailscale interfaces are excluded.


```mermaid
flowchart LR
    Operator[Operator] --> HEI[Public HEI dispatcher]
    Developer[Developer or CI] --> Native[Native Just]
    HEI --> Just[Internal Just operations]
    Just --> Full[Ansible full reconciliation]
    Just --> Target[Ansible component reconciliation]
    Native --> Dev[Validation and release tooling]
    Full --> Host[Managed Linux host]
    Target --> Host
    Full --> Events[Ansible callback events]
    Target --> Events
    Events --> Runner[Stage runner and terminal presentation]
    Runner --> Logs[Protected operation logs]
```

### Targeted apply dependencies

Every invocation validates Ubuntu 24.04 ARM64 and the complete `/etc/home-edge-infra/config.yaml`.
`sudo hei apply all` runs the full bootstrap and final SSD and runtime verification. Targeted apply selects a
single component using native Ansible role tags. Missing prerequisites stop the operation.

| Component | Prerequisites, reconciliation and readiness |
| --- | --- |
| Docker | Physical paths on the configured SSD UUID, packages and official repository, authorized users. Handlers run before checking Docker, Compose, containerd and the live data paths. |
| Cockpit | Packages and a valid port. Verify handlers, the active socket and local HTTPS `/ping`. |
| Tailscale | Package and repository, start and verify `tailscaled`. Enrollment is separate. Dependent firewall changes are scoped to `tailscale0`. |
| Samba | Mounted SSD with the configured UUID and an existing physical share directory. Check `smbd` and `testparm` after packages, permissions and handlers. |
| Backup | SSD, Restic and repository settings. An enabled timer requires a protected password file. Verify timer state after handlers. |
| Security | OpenSSH, UFW and automatic updates. Retain SSH configuration validation, the handler, and the service check. |

On Ubuntu 24.04 ARM64, a running NetworkManager can report an offline state while
systemd-networkd provides the default route. If PackageKit 1.2.8 reports offline in
this configuration, Cockpit reconciliation configures the PackageKit daemon to
read kernel routes through GLib's netlink monitor. An existing PackageKit process
finishes its transactions and picks up the change on its next D-Bus activation.
The Cockpit networking plugin is installed on demand when NetworkManager has a
connection. Reconciliation keeps packages that are already installed.

To verify Software Updates, compare PackageKit's D-Bus `NetworkState` and
`pkcon refresh force` on an online host, after loss of the default route, and
after recovery. A default route indicates network availability to PackageKit.
APT still reports repository errors when a remote endpoint is unreachable.

Targeted Cockpit, Samba and Tailscale verify an active UFW before making changes when the configuration calls for
a managed firewall. If UFW is unavailable, apply `sudo hei apply security` and retry. Service rules reconcile after
readiness. Removals require exact SEC-03 rule tuples owned by the Home Pi Infra or Home Edge Infra marker.
New rules use the Home Edge Infra marker. Administrator-owned rules are preserved. Disabled roles skip service
provisioning and remove verified managed exposure according to policy. Existing services, packages, data and
credentials are preserved. A `SKIP` line describes configuration.
Required additions must succeed and be verified in UFW before obsolete managed rules are removed. A failed
addition stops the operation and retains the previous rules. A retry reconciles any additions already made.

The legacy `sudo hei deploy` runs the full read-only readiness check. See
[installation](installation.md) and [recovery](recovery.md).

### Release lifecycle

The physical `current` symlink selects the release. An explicitly selected target reconciles infrastructure with its own Ansible tasks. A verified upgrade or rollback checks readiness before installing the operator interface and replacing `current`. One private activation record recovers the launcher, completion and Just if activation is interrupted. Rollback eligibility is separate from upgrade support. [Recovery](recovery.md) describes the supported transitions and the boundary between activation recovery and host restoration.

### Installer sources and release packaging

`install.sh` is the standalone bootstrap for a piped or local installation. It uses a restricted environment and a private extraction directory. It checks the manifest and archive before loading a release’s installer modules. Published archives include the modules under `installer/`.

When a modular release is active, its installer owns the transition policy. It takes the lifecycle lock, checks the active release again, and invokes the target’s Ansible stages. Recovery can use the installed release or the private activation record without fetching an archive. The standalone script’s download identity is checked against `scripts/project.sh` during release validation. Snapshot builds package the exact committed installer and check the bundled modules against the selected revision.

Snapshot builds read the installer and modules from the same isolated Git object store used for ancestry and archiving. Earlier snapshot-capable revisions supply their committed standalone installer.

### Security defaults

SSH listens on port 22 by default, permits public-key authentication, disables password and keyboard-interactive authentication, denies root login and empty passwords, and disables X11 forwarding. UFW defaults to deny incoming and allow outgoing traffic while retaining managed SSH and Tailscale access. Docker defaults published ports to loopback on the default bridge and newly created user-defined bridge networks; explicit host IP bindings in independent Compose projects remain available. Tailscale does not accept tailnet DNS or subnet routes during automatic enrollment. Samba, Cockpit and Restic remain optional; enable only the services you intend to expose or use.

Set `docker_authorized_users` in the host configuration to add existing users to the `docker` group while preserving their other supplementary groups. Docker group membership grants root-equivalent privileges. A user must start a new SSH session for the group change to take effect. The Docker socket permissions and TCP listeners are not relaxed.

`just config-check` checks the defaults and example. To additionally check an existing host override file before provisioning, run `uv run --locked python scripts/validate-config.py /etc/home-edge-infra/config.yaml` from the checkout with permission to read the file. This check rejects duplicate and unknown keys, including retired keys. Ansible verifies the configuration before either playbook runs.

### Validation scope

`just validate` runs regression tests, Ansible syntax checks, active YAML lint, offline Ansible lint using installed collections, and configuration validation. Install the project tools and collections with `just dependencies` before validation. `just lint-yaml` applies `.yamllint.yaml` in strict mode to `ansible/`, `config/`, `tests/fixtures/`, `.github/`, `.ansible-lint`, `.yamllint.yaml` and `.sops.yaml`. Add new active YAML directories to this explicit list when introducing them.

`just lint-audit-yaml` applies the same rules separately to `docs/audit/` and returns the linter's exit code. The archived inventories have existing indentation errors and line-length warnings. Those diagnostics belong to this separate check.

## Independent workloads

After verifying the SSD UUID, use `sudo` to create only the directories needed by your application. Give the operator ownership of its deployment files. Give the native service user or the container's runtime UID and GID access to its writable data and log directories. Use mode `0750` for private directories and grant group write access only when the application needs it. Keep credentials readable only by the accounts that use them.

**Docker Compose.** Give each application a unique project name and its own Compose file under `/srv/apps/<app>/deploy`. Before starting the project, verify the filesystem UUID of each persistent host path with `findmnt --noheadings --output UUID --target PATH`. Create the source directories on the SSD and use long bind-mount syntax with `create_host_path: false` so a missing source causes startup to fail.

```yaml
volumes:
  - type: bind
    source: /srv/apps/example/data
    target: /var/lib/example
    bind:
      create_host_path: false
```

**Native systemd applications.** Use a dedicated `User=` and `Group=` in the application's own unit. Order it after `srv.mount` and bind it to the mount so it stops if the mount becomes inactive. Check the directory and its UUID at startup. Repeat the check for other persistent paths the app uses, such as its own log directory.

```ini
[Unit]
BindsTo=srv.mount
After=srv.mount

[Service]
User=example
Group=example
ExecStartPre=:/bin/sh -ec 'test -d "$1"; uuid=$(/usr/bin/findmnt --noheadings --output UUID --target "$1"); test "$uuid" = "$2"' storage-guard /srv/apps/example/data SSD_UUID
```

Replace `SSD_UUID` with the UUID configured for the host. The infrastructure manages storage and container runtimes. Application owners manage their own Compose projects and systemd units, including startup, exposure, updates and recovery.

## Existing installations and migration

Phase 01 removes Home Assistant, Zigbee2MQTT, Mosquitto, the old Compose project and the remaining camera assumptions from repository-managed provisioning. MQTT is deferred to a future independent optional module. The phase makes no live decommissioning decisions.

If an existing Pi has the old Compose project, smart-home paths below `/srv/services`, MQTT secrets below `/etc/home-pi-infra/secrets`, a configured Zigbee coordinator or old firewall rules, plan a separate migration. Inventory the live workloads and any dependent clients. Preserve the old release, project definition, protected credentials, Home Assistant configuration and recorder data, Zigbee coordinator state and keys, broker persistence and any camera data. Test recovery before changing the old services, firewall rules or data. Review the legacy host overrides against the new defaults and explicitly keep Samba or Cockpit enabled if needed. The new defaults skip those roles without stopping already-running units.

| Audit finding | Phase 01 status |
| --- | --- |
| DEP-01 | **Resolved by removal** for the former smart-home deployment entry point. `deploy` now verifies the host. A generic application lifecycle is outside this phase. |
| APP-02 | **Resolved by removal** for active smart-home provisioning. Configuration drift in legacy deployments remains a separate migration concern. |
| SUP-02 | **Resolved by removal** from the managed baseline. Home Assistant and its embedded go2rtc are outside the baseline. Existing images and third-party workloads still need independent inventory. |
| SUP-03 | **Resolved by removal** from the managed baseline. Any retained Mosquitto 2.0.22 installation still needs its own advisory review. |

The historical findings remain in the [audit register](audit/en/findings-register.md). Broader storage, security, backup, release integrity and application lifecycle work remains open. Phase 01 used static checks and an isolated readiness test with simulated storage and Docker responses. See the [hardware checklist](acceptance.md) for the current Pi baseline.
