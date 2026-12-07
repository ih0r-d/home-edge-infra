# Installation

## Prepare Ubuntu and the host configuration

Install Ubuntu Server 24.04 LTS ARM64 on the Raspberry Pi 5 microSD using Raspberry Pi Imager. Complete first-boot network setup and confirm SSH access before installing Home Pi Infra.

Home Pi Infra requires an already formatted ext4 SSD mounted at `/srv` by the managed configuration. Identify its filesystem UUID and set `storage_device_uuid` in a private copy of [`config/config.example.yaml`](../config/config.example.yaml). The installer does not partition, format or erase disks. Back up existing SSD data before changing its use.

Keep the configuration outside Git. The installer validates it, installs it as root-owned mode `0600` at `/etc/home-pi-infra/config.yaml`, and refuses to replace a different existing configuration.

## Install a release

Run the installer on the Pi, replacing `0.1.4` with a published release version:

```bash
curl -fsSL https://raw.githubusercontent.com/ih0r-d/home-pi-infra/v0.1.4/install.sh \
  | sudo bash -s -- --version 0.1.4 --config "$HOME/config.yaml"
```

The installer checks Ubuntu 24.04 ARM64, verifies the release archive against `SHA256SUMS`, prepares dependencies and runs the existing Ansible bootstrap and readiness playbooks. A successful message appears only after readiness passes and `/opt/home-pi-infra/current` is switched to the installed release.

To enroll a new Tailscale node automatically, provide a protected file containing a reusable or ephemeral Tailscale auth key:

```bash
chmod 600 "$HOME/tailscale.auth-key"
curl -fsSL https://raw.githubusercontent.com/ih0r-d/home-pi-infra/v0.1.4/install.sh \
  | sudo bash -s -- --version 0.1.4 --config "$HOME/config.yaml" \
      --tailscale-auth-key-file "$HOME/tailscale.auth-key"
```

The key is never stored in Git or printed by the installer. It is staged temporarily under `/run` and removed when installation exits. Without the optional file, enroll Tailscale later with `just tailscale-login`.

After installation, use `sudo just version` to distinguish the checkout version from the active installed version, and `sudo just doctor` for read-only diagnostics. Home Pi Infra commands are available from any directory; project-local recipes retain priority. See [architecture and independent applications](architecture.md) for security defaults, storage layout and workload deployment guidance. See [recovery and lifecycle](recovery.md) for updates and rollback.
