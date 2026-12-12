# Updates and recovery

[Українська](recovery.uk.md)

## Inspect the active system

```bash
hei --version
sudo hei doctor
sudo hei apply all
```

Doctor and the legacy deploy command verify readiness. Apply all reconciles the configuration and runs full
readiness checks. Use `apply COMPONENT` for a component change. Add `--verbose` for native output and inspect
the indicated protected log after a failure.

## Migrate from Home Pi Infra v0.1.5

On the Pi, confirm SSH access and the installed version, then run:

```bash
sudo just version
sudo just update 0.1.6
hei version
sudo hei doctor
```

The old installer downloads the transition archive under its original name and shows its original output until provisioning passes to v0.1.6. The migration preserves the existing hostname, configuration, credentials, release history, logs and all SSD paths. On migrated systems the new installation and configuration paths reference the original locations. This keeps one active pointer and one configuration and preserves release-local environments with absolute paths. The verified legacy Just launcher is replaced by native Just after readiness passes.

If provisioning fails, inspect the failed stage and log. Changes may already have been applied even when the active release stays the same. Retry from the legacy entry point while its launcher is active. If native Just has already been restored, run `sudo hei update 0.1.6`. If the canonical path has unrelated contents, inspect the conflict and preserve those files before retrying. No manual copying or moving of the host configuration is required.

## Update and rollback

Run `sudo hei update 0.1.7` after publication. The v0.1.6 installer starts the first upgrade and hands off to the verified v0.1.7 runner. For v0.1.5, use the migration through v0.1.6 above.

`sudo hei rollback VERSION` requires an explicitly verified source and target pair, a trusted installed target and compatible host configuration. v0.1.7 has no eligible historical rollback target. Canonical v0.1.6 has a UFW ownership and reconciliation defect. v0.1.5 uses the earlier configuration, UFW ownership and global Just launcher. Both releases remain on the supported upgrade path described above.

An ineligible target is rejected under the lifecycle lock before applying changes. The active pointer, operator interface, firewall, configuration and persistent data retain their previous state. Install and update reject downgrades. When a compatible rollback target exists, it runs its own reconciliation and readiness checks before activation.

### Snapshot transitions and recovery

A supported fresh host or an existing v0.1.7 installation can install a [local snapshot](installation.md#install-a-local-snapshot). An active snapshot can be reinstalled with the same bytes or updated to a descendant Git commit targeting the same release. The installer checks the full SHA against ancestry recorded at build time. It rejects older commits, divergent history, and different bytes for an existing deployment ID.

Once the target is published, run `sudo hei update 0.2.0` from a snapshot targeting 0.2.0. The final release has its own deployment directory. Going back to a snapshot requires a separate host restoration procedure. Snapshots have no eligible `hei rollback` targets.

If activation is interrupted, run the verified installer's `--recover` under the same lifecycle lock and check the reported active deployment ID. After correcting a failed stage, retry the verified artifact or continue to a supported descendant or final release. Provisioning may already have changed the host before activation. Retain a trusted copy of the archive, manifest and installer for retries. You can remove redundant build output and transfer copies after verification. Leave installed release directories in place while active or referenced by a pending activation.

If the standalone installer reports that activation cleanup is pending and cannot find a trusted helper, run `--recover` from the verified release directory under `/opt/home-edge-infra/releases/`. After an interrupted first install, use the directory for the verified candidate.

### Recover the operator interface

The installer records the original release pointer, launcher, Bash and Zsh completion files and Just executables
under `/opt/home-edge-infra/.hei-activation`. For a migrated installation the record follows the physical
installation root, `/opt/home-pi-infra/.hei-activation`. The root-owned private record distinguishes existing
and absent files and preserves contents, mode, UID and GID. Historical Just replacement runs after readiness.

Activation commits when the prepared link atomically replaces the physical `current` link. Recovery under
the lifecycle lock restores the previous files if the original pointer is still active. If the prepared pointer
is already active, recovery keeps the matching new files and completes cleanup. Subsequent v0.1.7 lifecycle
operations finish pending recovery before changing the host.

If the installed launcher is unavailable or belongs to a historical version, invoke the already verified
v0.1.7 installer directly. The same canonical release path works with the legacy bridge.

```bash
sudo /bin/bash -p /opt/home-edge-infra/releases/0.1.7/install.sh --recover
```

If recovery fails, keep the record and review the reported cause. The command can be repeated after correcting
the cause.

If the launcher is inconsistent and there is no pending record, rerun the verified release installer with the protected host configuration to reconcile and reactivate the same release, or update to a verified newer release. Operating system recovery and workload restoration remain separate procedures.

After a failure, review the log, correct the cause and retry the explicit command. Package, firewall and
other operating-system changes may have been applied before the pointer switches. Recover application data
independently from verified backups.

On interruption, the installer terminates its package process group and releases the lifecycle lock. The
installer makes at most three APT attempts when every reported failure cause is recognized as transient.

Record the following read-only checks before and after a regular apply to investigate recurring storage changes.

```bash
findmnt -no SOURCE,UUID,FSTYPE,TARGET --target /srv
sudo stat -c '%n %u:%g %a' /srv /srv/docker /srv/containerd
sudo docker info --format '{{.DockerRootDir}}'
sudo systemctl show docker docker.socket containerd -p ActiveState -p BindsTo
```

Keep SSH or Tailscale access and preserve logs while diagnosing a problem. The logs are under `/var/log/home-edge-infra/`. Early logs from the first migration are also retained under the previous project path.
