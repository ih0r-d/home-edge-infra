# Installation

## Prepare Ubuntu and the host configuration

Install Ubuntu Server 24.04 LTS ARM64 on the Raspberry Pi 5 microSD using Raspberry Pi Imager. Complete first-boot network setup and confirm SSH access before installing Home Edge Infra.

Home Edge Infra requires an already formatted ext4 SSD mounted at `/srv` by the managed configuration. Identify its filesystem UUID and set `storage_device_uuid` in a private copy of [`config/config.example.yaml`](../config/config.example.yaml). The installer does not partition, format or erase disks. Back up existing SSD data before changing its use.

Keep the configuration outside Git. The installer validates it, installs it as root-owned mode `0600` at `/etc/home-edge-infra/config.yaml`, and refuses to replace a different existing configuration.

## Install a release

Run the installer on the Pi, replacing `0.1.6` with a published release version:

```bash
curl -fsSL https://raw.githubusercontent.com/ih0r-d/home-edge-infra/v0.1.6/install.sh \
  | sudo bash -s -- --version 0.1.6 --config "$HOME/config.yaml"
```

The installer checks Ubuntu 24.04 ARM64, verifies the release archive against `SHA256SUMS`, prepares dependencies and runs the existing Ansible bootstrap and readiness playbooks. A successful message appears only after readiness passes and `/opt/home-edge-infra/current` is switched to the installed release.

To enroll a new Tailscale node automatically, provide a protected file containing a reusable or ephemeral Tailscale auth key:

```bash
chmod 600 "$HOME/tailscale.auth-key"
curl -fsSL https://raw.githubusercontent.com/ih0r-d/home-edge-infra/v0.1.6/install.sh \
  | sudo bash -s -- --version 0.1.6 --config "$HOME/config.yaml" \
      --tailscale-auth-key-file "$HOME/tailscale.auth-key"
```

The key is never stored in Git or printed by the installer. It is staged temporarily under `/run` and removed when installation exits. Without the optional file, enroll Tailscale later with `sudo hei tailscale-login`.

Open an SSH session on the Pi before running installation commands. Use `lsblk -f` and `sudo blkid` on the Pi to confirm the SSD partition and its UUID. The default hostname on a new installation is `home-edge`. To choose a hostname deliberately, set `system_hostname` in the host configuration and run `sudo hei bootstrap`. Plan to reconnect via the new hostname or the reserved LAN address.

Use `hei version` and `sudo hei doctor` after installation. `hei` selects the active release from any directory and native `just` remains available for local Justfiles. Use `verbose=true` with bootstrap, deploy, dependencies, doctor, update or rollback for detailed output. For the curl installer, append `--verbose`. Logs under `/var/log/home-edge-infra/` have mode `0600` and are kept for 30 days.

Interactive consoles show the running stage and completed count for multi-stage operations. Redirected output, CI and `TERM=dumb` use ASCII text without animation. Successful tasks and skipped loop items stay in the protected logs. Ansible `no_log` still applies.

Run `sudo hei bootstrap` after changing `docker_authorized_users` in host configuration. Docker group membership grants root-equivalent privileges. Start a new SSH session to apply group membership. See [architecture](architecture.md) and [recovery](recovery.md).

These final lines were recorded from a real Ansible readiness run through an isolated installed `hei` launcher. The test generated the warnings and the temporary log path is shortened.

```text
Changed: 0 | Warnings: 2 | Failed: 0
[OK] Platform readiness verified
Log: <fixture log>
```
