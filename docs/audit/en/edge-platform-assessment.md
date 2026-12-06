# Edge platform and independent application workspace

[Audit index](README.md) · [Українська](../uk/edge-platform-assessment.md)

Ubuntu ARM64 with systemd, an SSD, SSH and a working container engine is a suitable baseline for independent applications. Current code offers a root-owned /srv/apps placeholder, no deployment contract or per-app UID, no resource limits and no isolation for experiments. The smart-home deploy's fixed project and requirements are an obstacle to reuse. For a 16 GB single node start with native systemd or trusted Compose workloads. Use a slim ARM64 JRE for Spring Boot with bounded heap and startup headroom; use app-local locked Python environments, ARM64 binaries for Go/Rust and PostgreSQL or SQLite only when workload needs dictate. Event-driven applications can run local workers with bounded queues, MQTT opt-in for IoT and NATS only for durable event/timing needs. DuckDB on SSD for local batch analytics and a small bounded metrics stack can coexist after budgets and SSD recovery are tested. Internet is needed on initial package/image acquisition, tailnet registration and some repos; native workloads and cached Compose inputs should run with WAN down. Retain offline LAN administration and separately test reconnection and reboots.

## Proposed ownership boundary

| Path | Ownership and authority |
| --- | --- |
| `/opt/home-pi-infra/releases/<version>`, `/opt/home-pi-infra/current` | Root-managed immutable releases and atomic current symlink. Release manifests and retained previous version. |
| `/etc/home-pi-infra/config.yaml`, `/etc/home-pi-infra/secrets/` | Root-owned platform inputs and private credentials, separate from release tree. Backup under encryption with separate key custody. |
| `/srv/services/<module>/{config,data}` | Managed optional modules only, per-service UID/GID and mount identity. Native service unit names and reserved Compose names tracked by infrastructure. |
| `/srv/apps/<app>/{deploy,data}` | App owner's repository, unit or Compose descriptors and dedicated state. Root-controlled parent, app owner writes only assigned paths. Use explicitly unique project ID; production data mount must exist with known UID/GID. |
| `/srv/lab/<experiment>/{deploy,data}` | Separate ownership and storage budgets; rootless engine/systemd services suitable for trusted experiments with reduced privileges. Use stronger isolation or another host for hostile code. |
| `/srv/storage` | Personal files, optional Samba access, dedicated identity. Keep out of app bind paths. |
| `/srv/backups` | Optional short-lived staging/export data with budget, encrypted durable copies off-device. Avoid inclusion of destinations in source list. |
| `/etc/systemd/system/<app>.service` or user units | Administrator registers reviewed service descriptors, per-app identity, cgroup limits and SSD dependencies. System and user unit privilege boundaries documented. |

Keep application deployment independent of core Git. Application descriptors declare restart, network ingress, security and backup responsibility. Infrastructure updates own only platform paths, their verified service identities and release records. They must not prune the engine globally, remove user volumes, traverse source trees for changes or adopt a coincident project name. Shared daemon upgrades still need scheduled restarts or an independently managed engine boundary. Rootful engine users are trusted administrators. Set per-app SSD budgets, retain rollback artifacts and test restoration of native and containerized workloads. [Technology comparison](technology-comparison.md) · [Application finding APP-01](findings-register.md)

[config/defaults/storage.yaml:2-9](../../../config/defaults/storage.yaml#L2-L9) · [ansible/roles/storage/defaults/main.yaml:6-16](../../../ansible/roles/storage/defaults/main.yaml#L6-L16) · [ansible/roles/services_common/tasks/validate.yaml:19-35](../../../ansible/roles/services_common/tasks/validate.yaml#L19-L35) · [ansible/roles/docker/tasks/configure.yaml:13-81](../../../ansible/roles/docker/tasks/configure.yaml#L13-L81)
