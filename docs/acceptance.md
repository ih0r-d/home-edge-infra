# Raspberry Pi acceptance checklist — Phase 08

Run these checks on the Raspberry Pi 5 with the intended microSD, network and existing SSD. Record the release version and results. Back up important data before testing SSD loss or recovery.

- [ ] Confirm Ubuntu Server 24.04 LTS ARM64 and initial Ethernet or Wi-Fi connectivity.
- [ ] Confirm SSH access with the intended administrative key before provisioning.
- [ ] Install a tagged release using the documented `curl` command and a host configuration containing the real SSD UUID.
- [ ] Confirm `/etc/home-edge-infra/config.yaml` is root-owned mode `0600`; confirm an existing different file was not overwritten.
- [ ] Confirm the release archive checksum, version directory and `/opt/home-edge-infra/current` target.
- [ ] Run `hei --version` and `sudo hei doctor`; confirm the active version and readiness checks.
- [ ] Reboot with the SSD attached. Confirm `/srv` has the configured UUID, all eight workspace directories are on that filesystem, and Docker/containerd data roots remain on the SSD.
- [ ] With an approved maintenance window and recovery access, test boot with the SSD unavailable. Confirm SSH and Tailscale remain available, Docker/containerd do not start, and persistent workload data does not appear on microSD. Restore the SSD and verify recovery.
- [ ] Confirm only enabled optional services are active and reachable as intended; verify SSH, UFW and Docker published-port exposure.
- [ ] Deploy one independent Compose application with `create_host_path: false` and one native systemd application with a dedicated user and SSD mount/UUID guards.
- [ ] Update to a known release and, when available, roll back to an explicitly verified installed target. Confirm configuration, SSD data, secrets and application workloads remain intact.
- [ ] Test a controlled provisioning failure. Confirm the active pointer stays unchanged, the warning describes possible partial system changes, and retry succeeds after correcting the cause.
- [ ] Verify backup restore for infrastructure configuration and representative application data.

## v0.1.6 physical acceptance

Baseline already confirmed on Raspberry Pi 5: v0.1.3 installation, both updates to v0.1.5, doctor, SSD UUID, runtime roots, and zero changes on repeated v0.1.5 bootstrap and deploy.

- [x] The operator reported successful v0.1.5 to v0.1.6 migration and download compatibility after the repository rename. The HEI launcher, bootstrap and readiness checks worked.
- [x] The operator confirmed SSD-backed Docker and containerd, Docker Compose, ARM64 Nginx and the independent project at `/srv/apps/hello-edge`.
- [x] The operator confirmed Tailscale enrollment and connectivity, and private HTTPS from a phone on cellular data. Tailscale Serve was configured manually.
- [ ] Verify a fresh installation, physical rollback and repeated update separately.
- [ ] Verify reboot, external SSH through Tailscale, and safe startup without the SSD.
- [ ] Verify Docker without sudo in a new SSH session, complete post-migration idempotency and Cockpit activation.

## v0.1.7 validation levels

Automated tests cover command dispatch, activation recovery and firewall reconciliation in isolated fixtures. Full-system Ubuntu 24.04 ARM64 VM acceptance and physical Raspberry Pi acceptance remain separate and pending.

## v0.2.0 CI coverage

The `Validate` workflow runs on pushes to `main`, `develop` and `milestone/*`, and on pull requests targeting those branches. Automatic runs for `develop` use the two Ubuntu 24.04 jobs. Runs for `main` and `milestone/*` add the four extended jobs. To run all six on `develop`, select that branch in **Actions → Validate → Run workflow**. GitHub requires the workflow to exist on the default branch for manual dispatch.

| Coverage | Environment | Checks |
| --- | --- | --- |
| Native | Ubuntu 24.04 AMD64 GitHub-hosted VM | `just validate` |
| Native | Ubuntu 24.04 ARM64 GitHub-hosted VM | `just test` and `just check` |
| Native, extended | Ubuntu 26.04 AMD64 and ARM64 GitHub-hosted VMs | `just test` and `just check` |
| Container, extended | Debian 13 (`debian:trixie-slim`) on matching AMD64 and ARM64 Ubuntu 24.04 runners | `just test` and `just check` in the Debian user space with the runner's kernel |
| Fixture | Simulated OS metadata and architectures within `just test` | Detection and Docker APT selection for all seven target combinations, including Raspberry Pi OS Lite 64-bit Trixie ARM64. Excluded and ambiguous identities are rejected. Provisioning is enabled only on Ubuntu 24.04 ARM64. |

Each job reports and verifies the observed OS ID, release version, kernel architecture and package architecture. The Debian jobs report both the Ubuntu host and the Debian container. All jobs run on native CPU architectures. The platform fixtures supply simulated inputs without booting a Raspberry Pi OS image.

Ubuntu Server 24.04 LTS ARM64 remains the [current verified baseline](ROADMAP.md#v020-platform-matrix). CI checks cover automated tests and static validation. Full-system VM acceptance remains separate. Physical Raspberry Pi acceptance uses the checklist above to verify boot, network access, SSD handling and operation without the SSD.

### Docker provisioning acceptance

- [ ] On Ubuntu 24.04 ARM64, use `apt-cache policy` to verify the Docker Engine, CLI, containerd, Buildx and Compose package origin. Run `sudo hei doctor` to check service readiness and live runtime data locations on the configured SSD.
- [ ] On an existing installation, record an image ID and a volume with known contents. Run `sudo hei apply all` and `sudo hei apply docker` twice each. Confirm the image and volume contents are preserved and the repeated runs report zero runtime directory changes. Record the owner and mode of `/srv/docker` and `/srv/containerd` before and after the runs.

## v0.1.7 physical acceptance

- [ ] After publication, run `sudo hei update 0.1.7` and verify `hei --version`, native Just and completion.
- [ ] Run `sudo hei doctor`, `sudo hei apply all` and targeted applies. Record readiness, repeated changes, SSH access and UFW rules.
- [ ] Record normal and narrow SSH terminal output, a controlled failure and a successful retry.
- [ ] Verify rejection of rollback to v0.1.6 and v0.1.5 before mutation. Check the active release, CLI, access rules, configuration and SSD data, then repeat the update.
- [ ] Verify configuration, access, Tailscale, storage and independent application continuity.
- [ ] In an approved maintenance window, test reboot and startup without SSD with recovery access available.
