# Updates and recovery

## Check the active release

```bash
just version
just doctor
```

`just doctor` checks the active release and host configuration, required tools, Ubuntu 24.04 ARM64, enabled optional services, and the existing read-only SSD, Docker and containerd readiness playbook. It does not repair or provision the system.

## Update

```bash
just update 0.2.0
```

The requested release is verified and installed without replacing `/etc/home-pi-infra/config.yaml`. Bootstrap and readiness checks run before the active release symlink changes. If provisioning fails, the pointer remains on the previous release and the command warns that provisioning may have partially changed system state. Review the failure before retrying.

## Roll back the infrastructure release

```bash
just rollback 0.1.0
```

Rollback reuses a previously installed release, runs that release's bootstrap and readiness checks, and switches the active pointer only after they pass. The configuration, installed releases, SSD data, secrets and independent applications are retained.

This is an infrastructure release rollback only. It does not reverse Ubuntu package changes, undo partial system configuration changes, restore application data, or roll back independent applications. Those require separate recovery plans and verified backups. A failed update or rollback leaves the active release pointer unchanged, but Ansible may already have applied some system changes.

For recovery, first ensure SSH or Tailscale administration remains available, inspect `just doctor`, and preserve logs. Do not remove release directories or modify the SSD while diagnosing. Restore application data from its own tested backup procedure.
