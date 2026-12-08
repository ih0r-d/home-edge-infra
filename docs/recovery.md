# Updates and recovery

[Українська](recovery.uk.md)

## Inspect the active system

```bash
hei version
sudo hei doctor
sudo hei bootstrap
sudo hei deploy
```

Doctor and deploy check readiness without repairing the host. Bootstrap reconciles infrastructure, so repeated runs under stable conditions should report zero changes. Add `verbose=true` for native command output. Inspect the displayed protected log for details.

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

## Update and roll back

```bash
sudo hei update 0.1.6 verbose=true
sudo hei rollback 0.1.5
```

Rollback requires the requested release to be installed already. Bootstrap and readiness run before the active pointer switches. Rolling back to v0.1.5 restores its global Just launcher. Use `sudo just update 0.1.6` to return to Home Edge Infra. Release rollback does not reverse Ubuntu packages, application data, or changes already applied to the host. Recover applications independently from verified backups.

To investigate recurring storage changes, record these read-only checks before and after a regular bootstrap:

```bash
findmnt -no SOURCE,UUID,FSTYPE,TARGET --target /srv
sudo stat -c '%n %u:%g %a' /srv /srv/docker /srv/containerd
sudo docker info --format '{{.DockerRootDir}}'
sudo systemctl show docker docker.socket containerd -p ActiveState -p BindsTo
```

Keep SSH or Tailscale access and preserve logs while diagnosing a problem. The logs are under `/var/log/home-edge-infra/`. Early logs from the first migration are also retained under the previous project path.
