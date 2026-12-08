# Updates and recovery

## Check the active release

```bash
just version
just doctor
sudo just bootstrap
sudo just deploy
```

`just doctor` checks the active release and host configuration, required tools, Ubuntu 24.04 ARM64, enabled optional services, and the existing read-only SSD, Docker and containerd readiness playbook. It does not repair or provision the system.

Bootstrap and deploy are available through the global Just launcher. They reconcile infrastructure and run read-only readiness checks respectively. Use `verbose=true` on bootstrap, deploy, update, rollback or doctor for native Ansible diagnostics. Detailed logs are stored in `/var/log/home-pi-infra/`, protected with mode `0600`, and retained for 30 days.

## Update

```bash
just update 0.2.0
sudo just update 0.2.0 verbose=true
```

The requested release is verified and installed without replacing `/etc/home-pi-infra/config.yaml`. Bootstrap and readiness checks run before the active release symlink changes. If provisioning fails, the pointer remains on the previous release and the command warns that provisioning may have partially changed system state. Review the failure before retrying.

The first update from v0.1.4 is launched by the already installed v0.1.4 lifecycle script. The downloaded v0.1.5 Ansible callback compacts provisioning output, but pre-download and initial dependency preparation still use the old script's presentation. Subsequent lifecycle operations use the v0.1.5 stage runner.

## Roll back the infrastructure release

```bash
just rollback 0.1.0
sudo just rollback 0.1.0 verbose=true
```

Rollback reuses a previously installed release, runs that release's bootstrap and readiness checks, and switches the active pointer only after they pass. The configuration, installed releases, SSD data, secrets and independent applications are retained.

This is an infrastructure release rollback only. It does not reverse Ubuntu package changes, undo partial system configuration changes, restore application data, or roll back independent applications. Those require separate recovery plans and verified backups. A failed update or rollback leaves the active release pointer unchanged, but Ansible may already have applied some system changes.

For recovery, first ensure SSH or Tailscale administration remains available, inspect `just doctor`, and preserve logs. Do not remove release directories or modify the SSD while diagnosing. Restore application data from its own tested backup procedure.
