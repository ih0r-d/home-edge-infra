# Raspberry Pi acceptance checklist — Phase 08

Run these checks on the Raspberry Pi 5 with the intended microSD, network and existing SSD. Record the release version and results. Back up important data before testing SSD loss or recovery.

- [ ] Confirm Ubuntu Server 24.04 LTS ARM64 and initial Ethernet or Wi-Fi connectivity.
- [ ] Confirm SSH access with the intended administrative key before provisioning.
- [ ] Install a tagged release using the documented `curl` command and a host configuration containing the real SSD UUID.
- [ ] Confirm `/etc/home-edge-infra/config.yaml` is root-owned mode `0600`; confirm an existing different file was not overwritten.
- [ ] Confirm the release archive checksum, version directory and `/opt/home-edge-infra/current` target.
- [ ] Run `hei version` and `sudo hei doctor`; confirm the source and installed versions are distinct and all readiness checks pass.
- [ ] Reboot with the SSD attached. Confirm `/srv` has the configured UUID, all eight workspace directories are on that filesystem, and Docker/containerd data roots remain on the SSD.
- [ ] With an approved maintenance window and recovery access, test boot with the SSD unavailable. Confirm SSH and Tailscale remain available, Docker/containerd do not start, and persistent workload data does not appear on microSD. Restore the SSD and verify recovery.
- [ ] Confirm only enabled optional services are active and reachable as intended; verify SSH, UFW and Docker published-port exposure.
- [ ] Deploy one independent Compose application with `create_host_path: false` and one native systemd application with a dedicated user and SSD mount/UUID guards.
- [ ] Perform an update to a known release and rollback to a previously installed release. Confirm configuration, SSD data, secrets and application workloads remain intact.
- [ ] Test a controlled provisioning failure. Confirm the active pointer stays unchanged, the warning describes possible partial system changes, and retry succeeds after correcting the cause.
- [ ] Verify backup restore for infrastructure configuration and representative application data.

## v0.1.6 physical acceptance

Baseline already confirmed on Raspberry Pi 5: v0.1.3 installation, both updates to v0.1.5, doctor, SSD UUID, runtime roots, and zero changes on repeated v0.1.5 bootstrap and deploy.

- [ ] Migrate through `sudo just update 0.1.6`. Verify configuration and credential metadata, the existing hostname, network access and workload data.
- [ ] Verify compact `sudo hei bootstrap` and `sudo hei deploy`, protected logs, native verbose output and stable repeated provisioning.
- [ ] Verify native Just from a local repository, then use `hei` from an unrelated directory.
- [ ] Roll back to v0.1.5, verify its launcher, and migrate again. Verify a fresh v0.1.6 installation separately.
- [ ] Open a new SSH session to verify Docker and Compose access for an authorized non-root user.
- [ ] Record UTF-8 and non-UTF-8 SSH session output, failed lifecycle diagnostics, boot with the SSD attached and boot without it.
