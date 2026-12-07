# Raspberry Pi acceptance checklist — Phase 08

Run these checks on the Raspberry Pi 5 with the intended microSD, network and existing SSD. Record the release version and results. Back up important data before testing SSD loss or recovery.

- [ ] Confirm Ubuntu Server 24.04 LTS ARM64 and initial Ethernet or Wi-Fi connectivity.
- [ ] Confirm SSH access with the intended administrative key before provisioning.
- [ ] Install a tagged release using the documented `curl` command and a host configuration containing the real SSD UUID.
- [ ] Confirm `/etc/home-pi-infra/config.yaml` is root-owned mode `0600`; confirm an existing different file was not overwritten.
- [ ] Confirm the release archive checksum, version directory and `/opt/home-pi-infra/current` target.
- [ ] Run `just version` and `just doctor`; confirm the source and installed versions are distinct and all readiness checks pass.
- [ ] Reboot with the SSD attached. Confirm `/srv` has the configured UUID, all eight workspace directories are on that filesystem, and Docker/containerd data roots remain on the SSD.
- [ ] With an approved maintenance window and recovery access, test boot with the SSD unavailable. Confirm SSH and Tailscale remain available, Docker/containerd do not start, and persistent workload data does not appear on microSD. Restore the SSD and verify recovery.
- [ ] Confirm only enabled optional services are active and reachable as intended; verify SSH, UFW and Docker published-port exposure.
- [ ] Deploy one independent Compose application with `create_host_path: false` and one native systemd application with a dedicated user and SSD mount/UUID guards.
- [ ] Perform an update to a known release and rollback to a previously installed release. Confirm configuration, SSD data, secrets and application workloads remain intact.
- [ ] Test a controlled provisioning failure. Confirm the active pointer stays unchanged, the warning describes possible partial system changes, and retry succeeds after correcting the cause.
- [ ] Verify backup restore for infrastructure configuration and representative application data.
