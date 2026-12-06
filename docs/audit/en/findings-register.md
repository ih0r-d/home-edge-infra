# Findings register

[Audit index](README.md) · [Українська](../uk/findings-register.md)

No confirmed CRITICAL findings in the audited scope. HIGH blocks production for the affected capability. S is a focused change, M crosses a few roles or policies, and L requires lifecycle or architecture work.

### DEP-01 · Deploy never reconciles containers

**HIGH · Deployment · CONFIRMED_DEFECT**

Bootstrap plus deploy on a clean Pi leaves the application containers absent. The working-tree role has no caller and the summary explicitly reports false.

Define a supported reconciliation entry point and report observed state. Avoid wiring the smart-home stack into the future core by default.

Effort **M**. Confidence **High**. Verification: Run clean install and repeat deploy on isolated Pi.

[ansible/playbooks/deploy.yaml:23-30](../../../ansible/playbooks/deploy.yaml#L23-L30) · [ansible/playbooks/tasks/deployment.yaml:2-25](../../../ansible/playbooks/tasks/deployment.yaml#L2-L25) · [ansible/playbooks/tasks/deployment-summary.yaml:20](../../../ansible/playbooks/tasks/deployment-summary.yaml#L20) · [ansible/roles/services_deploy/tasks/reconcile.yaml:2-20](../../../ansible/roles/services_deploy/tasks/reconcile.yaml#L2-L20)

### CFG-01 · Privileged loader bypasses configuration validation

**HIGH · Configuration · CONFIRMED_DEFECT**

Playbooks accept a regular file without owner, mode or schema checks. A mistyped key can leave a default active, and an improperly writable file can influence root-managed paths, packages and templates.

Enforce root-owned non-writable ancestors and a shared strict schema before mutation.

Effort **M**. Confidence **High**. Verification: Test malformed and incorrectly owned fixture against a disposable target.

[ansible/playbooks/tasks/configuration.yaml:2-25](../../../ansible/playbooks/tasks/configuration.yaml#L2-L25) · [scripts/validate-config.py:83-108](../../../scripts/validate-config.py#L83-L108) · [ansible/roles/storage/defaults/main.yaml:6-16](../../../ansible/roles/storage/defaults/main.yaml#L6-L16)

### STO-01 · Weak boundary for storage paths and boot dependencies

**HIGH · Storage · CONDITIONAL_RISK**

Bootstrap accepts a different mount path even though deployment requires /srv. Host vars can redirect storage child paths, and leaf checks cannot rule out ancestor links, nested mounts or a different device carrying the configured UUID. A mandatory fstab mount can obstruct boot and remote recovery when the disk is absent.

Enforce canonical paths and actual backing device, keep OS boot and SSH reachable, gate each writer by mount identity and test degraded startup.

Effort **M**. Confidence **High**. Verification: Pi cold boots with correct, missing, wrong and late SSD, plus nested mount and root partition fixtures.

[ansible/roles/storage/tasks/validate.yaml:2-59](../../../ansible/roles/storage/tasks/validate.yaml#L2-L59) · [ansible/roles/storage/defaults/main.yaml:2-16](../../../ansible/roles/storage/defaults/main.yaml#L2-L16) · [ansible/roles/storage/tasks/mount.yaml:2-55](../../../ansible/roles/storage/tasks/mount.yaml#L2-L55) · [ansible/playbooks/tasks/deployment-preflight.yaml:2-27](../../../ansible/playbooks/tasks/deployment-preflight.yaml#L2-L27)

### STO-02 · Bootstrap and Samba disagree on share metadata

**MEDIUM · Storage · CONFIRMED_DEFECT**

Storage reapplies root:root 0755 to /srv/storage before Samba restores the share owner and 2770. A partial or storage-only run can leave SMB unable to write and weaken directory read/traverse controls.

Give one role ownership of the share directory metadata and test tagged runs.

Effort **S**. Confidence **High**. Verification: Repeat full and storage-only bootstrap and verify effective share access.

[ansible/roles/storage/defaults/main.yaml:6-16](../../../ansible/roles/storage/defaults/main.yaml#L6-L16) · [ansible/roles/storage/tasks/directories.yaml:2-10](../../../ansible/roles/storage/tasks/directories.yaml#L2-L10) · [ansible/roles/samba/tasks/storage.yaml:2-17](../../../ansible/roles/samba/tasks/storage.yaml#L2-L17)

### STO-03 · Shared SSD has no workload budgets

**HIGH · Storage · CONDITIONAL_RISK**

Engine layers, app databases, Samba files and possible local backups compete on one filesystem. Per-container log rotation does not cap aggregate storage. A filled disk can interrupt several services and backup writes at once.

Set data and log budgets, monitor free space and inodes, and keep recovery media off-device.

Effort **M**. Confidence **High**. Verification: Measure actual growth and test pressure on a disposable filesystem.

[ansible/roles/storage/defaults/main.yaml:10-16](../../../ansible/roles/storage/defaults/main.yaml#L10-L16) · [config/defaults/docker.yaml:4-9](../../../config/defaults/docker.yaml#L4-L9) · [services/docker-compose.smart-home.yaml:2-10](../../../services/docker-compose.smart-home.yaml#L2-L10) · [config/defaults/backup.yaml:12-16](../../../config/defaults/backup.yaml#L12-L16)

### BKP-01 · Backup does not provide a recovery lifecycle

**HIGH · Recovery · CONFIRMED_DEFECT**

Restic backs up live trees, retention is dry-run and no restore runbook or automation exists. Same-disk repositories are accepted and the default sources omit the release tree, Samba passdb and Tailscale state.

Define off-device storage and separate key custody, application-consistent exports, retention ownership and testable restore with explicit exclusions.

Effort **L**. Confidence **High**. Verification: Restore representative app, permissions and secrets onto spare media and measure RPO/RTO.

[config/defaults/backup.yaml:2-16](../../../config/defaults/backup.yaml#L2-L16) · [ansible/roles/backup/templates/backup.sh.j2:11-51](../../../ansible/roles/backup/templates/backup.sh.j2#L11-L51) · [ansible/roles/backup/templates/backup.service.j2:29-37](../../../ansible/roles/backup/templates/backup.service.j2#L29-L37) · [docs/recovery.md](../../../docs/recovery.md)

### SEC-01 · SSH passwords are enabled for an unrestricted source rule

**HIGH · Security · CONFIRMED_DEFECT**

Host defaults permit SSH passwords and UFW rate-limits TCP 22 from any source. CGNAT does not prevent LAN, tailnet or IPv6 exposure.

Verify key login and console fallback, disable passwords, and scope management peers using tested ACL and firewall policy.

Effort **M**. Confidence **High**. Verification: Test effective sshd settings and allowed source matrix including IPv6.

[config/defaults/security.yaml:2-8](../../../config/defaults/security.yaml#L2-L8) · [ansible/roles/security/templates/sshd.conf.j2:3-18](../../../ansible/roles/security/templates/sshd.conf.j2#L3-L18) · [ansible/roles/security/tasks/firewall.yaml:12-25](../../../ansible/roles/security/tasks/firewall.yaml#L12-L25)

### SEC-02 · Independent Compose publishing can bypass UFW policy

**HIGH · Security · CONDITIONAL_RISK**

Docker manages forwarded published traffic independently of host UFW input. Current loopback bindings limit intended reach, but no policy governs future published ports and Tailscale also manages netfilter.

Use loopback by default, explicit ingress and backend-compatible forwarding rules with peer tests.

Effort **M**. Confidence **High**. Verification: Test LAN, tailnet, IPv6 and local access under the selected engine backend.

[ansible/roles/security/tasks/firewall.yaml:2-25](../../../ansible/roles/security/tasks/firewall.yaml#L2-L25) · [ansible/roles/docker/templates/daemon.json.j2:1-8](../../../ansible/roles/docker/templates/daemon.json.j2#L1-L8) · [services/docker-compose.smart-home.yaml:58-62](../../../services/docker-compose.smart-home.yaml#L58-L62) · [services/docker-compose.smart-home.yaml:115-116](../../../services/docker-compose.smart-home.yaml#L115-L116)

### SEC-03 · Firewall skip conditions leave active policy behind

**MEDIUM · Security · CONFIRMED_DEFECT**

Samba only checks the firewall boolean, so it can call UFW without security enabled. Empty allowlists and disabled roles skip additions but never remove old grants or stop already enabled services.

Implement owner-scoped revocation and explicit disable semantics with continued SSH reachability.

Effort **M**. Confidence **High**. Verification: Inspect existing UFW rules and exercise enable, shrink and disable transitions.

[ansible/roles/samba/tasks/main.yaml:17-22](../../../ansible/roles/samba/tasks/main.yaml#L17-L22) · [ansible/roles/samba/tasks/firewall.yaml:2-19](../../../ansible/roles/samba/tasks/firewall.yaml#L2-L19) · [ansible/roles/cockpit/tasks/main.yaml:11-18](../../../ansible/roles/cockpit/tasks/main.yaml#L11-L18) · [ansible/playbooks/tasks/provisioning.yaml:14-53](../../../ansible/playbooks/tasks/provisioning.yaml#L14-L53)

### SEC-04 · MQTT credentials have local process and state exposure

**MEDIUM · Security · CONDITIONAL_RISK**

Healthcheck and metrics pass the password as a process argument. The dormant role publishes fingerprints derived in part from secret files. The generator briefly writes plaintext on SSD and an interrupted process can strand its private directory.

Use file-based client auth, secret rotation metadata independent of content, a private transient workspace and targeted tests.

Effort **M**. Confidence **High**. Verification: Validate process visibility and cleanup under service and user identities without printing values.

[services/docker-compose.smart-home.yaml:78-95](../../../services/docker-compose.smart-home.yaml#L78-L95) · [just/mqtt.just:25-31](../../../just/mqtt.just#L25-L31) · [ansible/roles/services_deploy/tasks/fingerprints.yaml:2-78](../../../ansible/roles/services_deploy/tasks/fingerprints.yaml#L2-L78) · [ansible/roles/mosquitto/files/generate-passwords.py:87-126](../../../ansible/roles/mosquitto/files/generate-passwords.py#L87-L126)

### APP-01 · Independent workloads lack an enforced ownership boundary

**HIGH · Applications · CONFIRMED_DEFECT**

The dormant reconciler assumes two compulsory services and deletion is keyed solely by fixed Compose project/service labels. /srv/apps is only a root-owned directory. A collision or global engine restart can impact unrelated workloads.

Reserve project IDs and dedicated paths, scope changes by ownership and serialize deploys. Use a separate trust boundary for experiments.

Effort **L**. Confidence **High**. Verification: Prove unrelated native and Compose workloads and their files survive infrastructure upgrades.

[ansible/roles/services_deploy/tasks/validate.yaml:2-11](../../../ansible/roles/services_deploy/tasks/validate.yaml#L2-L11) · [ansible/roles/services_deploy/tasks/disabled.yaml:2-29](../../../ansible/roles/services_deploy/tasks/disabled.yaml#L2-L29) · [ansible/roles/docker/handlers/main.yaml:6-19](../../../ansible/roles/docker/handlers/main.yaml#L6-L19) · [ansible/roles/storage/defaults/main.yaml:10-16](../../../ansible/roles/storage/defaults/main.yaml#L10-L16)

### APP-02 · Smart-home configuration drifts and functional dependencies are incomplete

**MEDIUM · Applications · CONFIRMED_DEFECT**

Home Assistant verifies a credential but never installs MQTT integration configuration. Force-false application configs intentionally preserve live edits, so changed defaults may never take effect. The separate Zigbee YAML has no current reader.

Inventory actual retained state during decommissioning. For future modules declare runtime ownership and migration rules per file.

Effort **M**. Confidence **High**. Verification: Compare persisted configuration with rendered desired state, GUI integrations and authenticated message flow.

[ansible/roles/homeassistant/tasks/validate.yaml:58-75](../../../ansible/roles/homeassistant/tasks/validate.yaml#L58-L75) · [ansible/roles/homeassistant/tasks/configure.yaml:2-21](../../../ansible/roles/homeassistant/tasks/configure.yaml#L2-L21) · [ansible/roles/homeassistant/templates/configuration.yaml.j2:2-58](../../../ansible/roles/homeassistant/templates/configuration.yaml.j2#L2-L58) · [ansible/roles/zigbee2mqtt/tasks/configure.yaml:2-20](../../../ansible/roles/zigbee2mqtt/tasks/configure.yaml#L2-L20) · [services/zigbee2mqtt/configuration.yaml:2-30](../../../services/zigbee2mqtt/configuration.yaml#L2-L30)

### APP-03 · Reconciliation proposal has no rollback or transaction

**HIGH · Lifecycle · CONFIRMED_DEFECT**

The role rewrites .env, removes disabled containers and runs Compose wait in separate actions. Failure can leave the prior service stopped, some containers recreated or .env describing a failed generation. Override values are written without dotenv escaping and ambient interpolation can differ from intended values.

Validate a staged configuration with controlled environment and image digests, record the previous release, lock changes and define rollback with application schema policy.

Effort **L**. Confidence **High**. Verification: Inject validation, health and power-loss failures on a disposable deployment and verify recovery.

[ansible/roles/services_deploy/tasks/main.yaml:2-25](../../../ansible/roles/services_deploy/tasks/main.yaml#L2-L25) · [ansible/roles/services_deploy/tasks/environment.yaml:2-26](../../../ansible/roles/services_deploy/tasks/environment.yaml#L2-L26) · [ansible/roles/services_deploy/templates/compose.env.j2:4-22](../../../ansible/roles/services_deploy/templates/compose.env.j2#L4-L22) · [ansible/roles/services_deploy/tasks/reconcile.yaml:2-20](../../../ansible/roles/services_deploy/tasks/reconcile.yaml#L2-L20)

### SUP-01 · Mutable inputs lack release-level verification

**HIGH · Supply chain · CONFIRMED_DEFECT**

Images use tags, APT packages and Galaxy are unpinned and APT keys fetched without an independent digest. Python lock hashes cover Python distributions only. A rebuild can differ despite identical Git state.

Record image digests, collection versions and artifacts, verified key fingerprints and observed APT version/origin inventory. Add advisory and SBOM checks.

Effort **M**. Confidence **High**. Verification: Resolve ARM64 image digests and fresh-host package manifest in CI.

[ansible/requirements.yaml:1-5](../../../ansible/requirements.yaml#L1-L5) · [ansible/roles/docker/tasks/repository.yaml:10-39](../../../ansible/roles/docker/tasks/repository.yaml#L10-L39) · [ansible/roles/tailscale/tasks/repository.yaml:10-37](../../../ansible/roles/tailscale/tasks/repository.yaml#L10-L37) · [services/docker-compose.smart-home.yaml:19-107](../../../services/docker-compose.smart-home.yaml#L19-L107) · [uv.lock:1-23](../../../uv.lock#L1-L23)

### SUP-02 · Removed go2rtc remains a source-level image dependency

**MEDIUM · Provenance · VERIFIED_UPSTREAM**

Home Assistant 2026.11.0 builds with AlexxIT/go2rtc 1.9.15. This proves source-level bundling and leaves final artifact contents and runtime activation open. Historical Russia origin is verified for AdGuard and NGINX, which have distinct current ownership/maintenance evidence.

Remove HA from the managed baseline and attest retained image digests. Screen named counterparties before any future use.

Effort **M**. Confidence **High**. Verification: Inspect exact published ARM64 image SBOM and live add-on/config state.

[services/docker-compose.smart-home.yaml:19](../../../services/docker-compose.smart-home.yaml#L19) · [ansible/roles/homeassistant/templates/configuration.yaml.j2:35-36](../../../ansible/roles/homeassistant/templates/configuration.yaml.j2#L35-L36) · `3e2ab17` · [en/supply-chain-audit.md](../en/supply-chain-audit.md)

### SUP-03 · Default Mosquitto tag is in an upstream advisory range

**MEDIUM · Supply chain · VERIFIED_UPSTREAM**

2.0.22 is in CVE-2026-126708’s affected range. The vendor documents a specific OpenSSL FIPS combination and short-password condition. Reachability and image crypto configuration are unverified.

Use a patched and scanned digest if Mosquitto remains. Verify compatibility and authentication with expected policy.

Effort **S**. Confidence **High**. Verification: Check exact ARM64 binary and crypto configuration, then run benign auth acceptance tests.

[config/defaults/mosquitto.yaml:2-9](../../../config/defaults/mosquitto.yaml#L2-L9) · [services/docker-compose.smart-home.yaml:48-59](../../../services/docker-compose.smart-home.yaml#L48-L59) · [en/supply-chain-audit.md](../en/supply-chain-audit.md)

### OPS-01 · Installation, updates, diagnostics and CI are placeholders

**HIGH · Operations · CONFIRMED_DEFECT**

Empty scripts, workflows and runbooks leave no supported onboarding from Ubuntu, release integrity, end-to-end tests, rollback or diagnostic bundle. The dev shell interface can sync dependencies implicitly through uv.

Provide a local versioned installation and updates, curated read-only diagnostics and staged CI gates.

Effort **L**. Confidence **High**. Verification: Complete offline/update failure/rollback exercises and release verification on Pi.

[install.sh](../../../install.sh) · [scripts/update.sh](../../../scripts/update.sh) · [scripts/doctor.sh](../../../scripts/doctor.sh) · [.github/workflows/validate.yaml](../../../.github/workflows/validate.yaml) · [.github/workflows/release.yaml](../../../.github/workflows/release.yaml) · [just/setup.just:4-12](../../../just/setup.just#L4-L12) · [just/infrastructure.just:4-17](../../../just/infrastructure.just#L4-L17)

### ANS-01 · Check mode and tagged runs have incomplete prerequisites

**MEDIUM · Ansible · CONDITIONAL_RISK**

Always-tagged preflights query live Docker and storage in check mode and some mutations are entirely skipped. Role tags can select credential consumers without their producers. Handler flushes affect pending handlers across roles.

Document supported modes, validate prerequisite order, and test fresh/tagged/check execution separately.

Effort **M**. Confidence **High**. Verification: Run isolated cold/hot validation with selective tags and inspect notifications.

[ansible/playbooks/deploy.yaml:7-21](../../../ansible/playbooks/deploy.yaml#L7-L21) · [ansible/playbooks/tasks/deployment-preflight.yaml:10-65](../../../ansible/playbooks/tasks/deployment-preflight.yaml#L10-L65) · [ansible/roles/storage/tasks/directories.yaml:2-10](../../../ansible/roles/storage/tasks/directories.yaml#L2-L10) · [ansible/roles/docker/tasks/service.yaml:2-10](../../../ansible/roles/docker/tasks/service.yaml#L2-L10) · [ansible/roles/homeassistant/tasks/validate.yaml:58-75](../../../ansible/roles/homeassistant/tasks/validate.yaml#L58-L75)

### NET-01 · Management boundaries rely on external policy and implicit listeners

**MEDIUM · Network · CONDITIONAL_RISK**

Tailscale pairing is manual and no ACL is delivered. Cockpit binds by port on all suitable addresses and local health accepts any certificate. Samba binds independently of UFW CIDRs and no encryption requirement is set.

Define tailnet grants and explicit listeners, trusted TLS for Cockpit, and SMB signing/encryption according to access policy.

Effort **M**. Confidence **High**. Verification: Test effective listeners, cert trust and off-LAN reachability with two peer roles.

[just/network.just:4-8](../../../just/network.just#L4-L8) · [ansible/roles/cockpit/templates/listen.conf.j2:1-3](../../../ansible/roles/cockpit/templates/listen.conf.j2#L1-L3) · [ansible/roles/cockpit/tasks/service.yaml:20-31](../../../ansible/roles/cockpit/tasks/service.yaml#L20-L31) · [ansible/roles/samba/templates/smb.conf.j2:3-17](../../../ansible/roles/samba/templates/smb.conf.j2#L3-L17)

### ANS-02 · Runtime restarts and metadata changes affect installed services

**MEDIUM · Ansible · CONDITIONAL_RISK**

Handler changes restart containerd, Docker socket and Docker daemon globally. Configs are installed before final health probes and bootstrap has no rollback. Existing integration data may require explicit migration.

Define maintenance scope, capture previous configurations, stage validation and test package service ordering and restarts.

Effort **M**. Confidence **High**. Verification: Observe Ubuntu package unit graph, workload interruption and restart recovery.

[ansible/roles/docker/handlers/main.yaml:2-19](../../../ansible/roles/docker/handlers/main.yaml#L2-L19) · [ansible/roles/docker/tasks/service.yaml:2-45](../../../ansible/roles/docker/tasks/service.yaml#L2-L45) · [ansible/roles/docker/tasks/validate.yaml:32-58](../../../ansible/roles/docker/tasks/validate.yaml#L32-L58)
