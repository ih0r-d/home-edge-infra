# Installation

## Prepare Ubuntu and the host configuration

Install Ubuntu Server 24.04 LTS ARM64 on the Raspberry Pi 5 microSD using Raspberry Pi Imager. Complete first-boot network setup and confirm SSH access before installing Home Edge Infra.

Home Edge Infra requires an already formatted ext4 SSD mounted at `/srv` by the managed configuration. Identify its filesystem UUID and set `storage_device_uuid` in a private copy of [`config/config.example.yaml`](../config/config.example.yaml). The installer does not partition, format or erase disks. Back up existing SSD data before changing its use.

Keep the configuration outside Git. The installer validates it, installs it as root-owned mode `0600` at `/etc/home-edge-infra/config.yaml`, and refuses to replace a different existing configuration.

## Install a release

Run the installer on the Pi, replacing `0.1.7` with a published release version:

```bash
curl -fsSL https://raw.githubusercontent.com/ih0r-d/home-edge-infra/v0.1.7/install.sh \
  | sudo /bin/bash -p -s -- --version 0.1.7 --config "$HOME/config.yaml"
```

The installer in v0.1.7 checks Ubuntu 24.04 ARM64, verifies the release archive against `SHA256SUMS`, prepares dependencies and runs the existing Ansible bootstrap and readiness playbooks. A successful message appears only after readiness passes and `/opt/home-edge-infra/current` is switched to the installed release.

The v0.2.0 platform check recognizes the seven combinations in the [approved matrix](ROADMAP.md#v020-platform-matrix). It reads the OS ID and release from `/etc/os-release` and requires the kernel architecture from `uname -m` to match the package architecture from `dpkg --print-architecture`. Official Raspberry Pi OS Lite 64-bit images use Debian release metadata and record the Lite build stage (`stage2`) in `/etc/rpi-issue`. [Raspberry Pi image build stages](https://github.com/RPi-Distro/pi-gen/blob/arm64/README.md#stage-anatomy)

Provisioning is enabled only on Ubuntu 24.04 ARM64. The installer rejects other target combinations, excluded platforms and conflicting metadata before taking a lifecycle lock or preparing the host. Ansible runs the same check before validating the host configuration or running roles.

The installer uses the system's `dpkg` and `uname` to check the platform and requires `flock` to take the lifecycle lock before running APT.

On Ubuntu 24.04 ARM64, the installer uses the host's configured APT sources and keeps APT's signature verification. If a base package is missing, it refreshes package indexes and installs `ca-certificates`, `curl`, `python3`, `python3-venv` and `util-linux` without running a system upgrade. The other targets use the same APT package names. Their upstream sources are Ubuntu's archive for the corresponding release and architecture, Debian's Trixie archive, or Debian's archive and Raspberry Pi's own archive on Raspberry Pi OS. These targets are covered by platform detection fixtures, and dependency installation on them is pending. [Ubuntu package archive](https://documentation.ubuntu.com/project/how-ubuntu-is-made/concepts/package-archive/) · [Debian APT authentication](https://manpages.debian.org/trixie/apt/apt-secure.8.en.html) · [Raspberry Pi software sources](https://www.raspberrypi.com/documentation/computers/software-sources.html)

The installer pins uv to `0.11.6` and Just to `1.59.0`. The official uv installer selects a compatible build for the host, and the HEI installer passes the validated architecture to the official Just installer. The release uses `uv.lock` and the pinned Ansible collection versions in `ansible/requirements.yaml`. [uv release](https://github.com/astral-sh/uv/releases/tag/0.11.6) · [Just release](https://github.com/casey/just/releases/tag/1.59.0)

The Docker role uses the verified package architecture and Docker's signed `stable` APT source. The approved mappings are Ubuntu `noble` or `resolute` for Ubuntu 24.04 or 26.04, and Debian `trixie` for Debian 13 and Raspberry Pi OS Lite 64-bit. All seven target combinations use `docker-ce`, `docker-ce-cli`, `containerd.io`, `docker-buildx-plugin` and `docker-compose-plugin`. HEI currently provisions Ubuntu 24.04 ARM64 only. [Ubuntu](https://docs.docker.com/engine/install/ubuntu/) · [Debian](https://docs.docker.com/engine/install/debian/) · [Raspberry Pi OS](https://docs.docker.com/engine/install/raspberry-pi-os/)

If APT would have to remove an installed package such as `docker.io`, `containerd` or `runc`, Docker provisioning stops for operator review. The role uses `/srv/docker` and `/srv/containerd` on the configured SSD. Treat any existing runtime data under `/var/lib/docker` or `/var/lib/containerd` as a separate manual migration before provisioning.

To enroll a new Tailscale node automatically, provide a protected file containing a reusable or ephemeral Tailscale auth key:

```bash
chmod 600 "$HOME/tailscale.auth-key"
curl -fsSL https://raw.githubusercontent.com/ih0r-d/home-edge-infra/v0.1.7/install.sh \
  | sudo /bin/bash -p -s -- --version 0.1.7 --config "$HOME/config.yaml" \
      --tailscale-auth-key-file "$HOME/tailscale.auth-key"
```

The key is never stored in Git or printed by the installer. It is staged temporarily under `/run` and removed when installation exits. Without the optional file, enroll Tailscale later with `sudo hei login tailscale`.

Open an SSH session on the Pi before running installation commands. Use `lsblk -f` and `sudo blkid` on the Pi to confirm the SSD partition and its UUID. The default hostname on a new installation is `home-edge`. To choose a hostname deliberately, set `system_hostname` in the host configuration and run `sudo hei apply all`. Plan to reconnect via the new hostname or the reserved LAN address.

## Install a local snapshot

Build from a committed revision that includes snapshot support. The checkout must have clean tracked files and index and complete Git history. Untracked files are excluded. The optional second argument to `snapshot-build` selects a different committed revision. The build keeps `VERSION`, `pyproject.toml` and `uv.lock` as recorded in that revision and writes a commit-derived deployment ID.

The build directory contains the archive, its checksum manifest and the same `install.sh` bytes included in the archive. Record the checksums and transfer the directory over SSH.

The installer and modules are tracked directly. Packaging checks them against the selected commit. The new standalone script installs archives that include its modules. Install a historical release with the installer from its tag and a historical #39 snapshot with the installer shipped with that snapshot. To upgrade an installed v0.1.7, use its `hei update` command. Dependency preparation may still need network access.

```bash
build_dir=$(just snapshot-build 0.2.0) \
  && shasum -a 256 "$build_dir/install.sh" "$build_dir/SHA256SUMS" \
  && scp -r "$build_dir" admin@host:
```

Keep the two SHA-256 digests from the trusted build separately from the transferred files. On the target, set `id` to the name of the transferred directory. Copy the files into a root-owned directory with no symlinks or group or world write permissions anywhere on its path.

```bash
sudo install -d -m 0700 "/root/hei-artifacts/$id"
sudo install -m 0600 "$HOME/$id/install.sh" "$HOME/$id/SHA256SUMS" \
  "$HOME/$id/home-edge-infra-$id.tar.gz" "/root/hei-artifacts/$id/"
```

Set `installer_sha256` and `manifest_sha256` to the respective digests from the trusted build. Verify the protected copies before running the installer.

```bash
artifact_dir="/root/hei-artifacts/$id"
printf '%s  %s\n' "${installer_sha256:?}" "$artifact_dir/install.sh" \
  "${manifest_sha256:?}" "$artifact_dir/SHA256SUMS" \
  | sudo sha256sum --check --strict \
  && sudo sh -c 'cd "$1" && sha256sum --check --strict SHA256SUMS' sh "$artifact_dir" \
  && sudo /bin/bash -p "$artifact_dir/install.sh" \
    --version "$id" --release-dir "$artifact_dir" --config "$HOME/config.yaml"
hei --version
hei version
```

For an existing installation, use `/etc/home-edge-infra/config.yaml` for `--config`. `--release-dir` also accepts canonical stable release assets that include installer modules, using the published manifest for that release. Use the matching installer for historical stable releases. The manifest checks integrity. Trust in the artifact and installer comes from the build and transfer. Dependency preparation may still need network access. See [snapshot transitions and recovery](recovery.md#snapshot-transitions-and-recovery) before updating or cleaning up.

## Operate the installed host

`hei` selects the active release from any directory. Run `hei`, `hei --version`, and `hei apply --help` for guidance.
Native `just` discovers local Justfiles. Use native recipes for developer, validation, and release work, including
`just dependencies`, `just validate` and `just release-build`.

| Command | Arguments and privileges |
| --- | --- |
| `sudo hei apply COMPONENT` | `all`, `docker`, `cockpit`, `tailscale`, `samba`, `backup`, `security`. A component is required. |
| `sudo hei doctor` | Complete diagnostics without repairs. `hei doctor samba` runs the existing `testparm` check with caller permissions. |
| `hei status COMPONENT` | `cockpit`, `tailscale`, `samba`, `backup`. `--details` shows the socket, IPs, connections or schedule respectively. Samba connections require root. |
| `hei logs COMPONENT --lines N` | `cockpit` or `backup`, 100 recent lines by default. Access depends on journal permissions. |
| `sudo hei update VERSION` | Install the specified published release after verification. |
| `sudo hei rollback VERSION` | Reconcile and activate an explicitly supported, previously installed rollback target. |
| `sudo hei login INTEGRATION` | `tailscale` or `samba`. Samba accepts `--username USER` and defaults to `home-storage`. Enter the password interactively. |
| `sudo hei backup run` | Start the configured Restic service. |

Use `--verbose` with `apply`, complete `doctor`, `update` and `rollback`. Previously supported `verbose=true`
remains valid. Operations requiring root check privileges before preparing the environment. Complete `doctor`
uses the existing environment and distinguishes disabled services, unhealthy services and unavailable checks.
It distinguishes missing, inaccessible and unsafe configuration paths. Invalid or duplicate HEI arguments return
exit code 2. The installed launcher checks the native executable and uses a fixed command search path and a clean
environment with terminal and locale settings. Local Just invocations keep their own environment.

### Bash and Zsh completion

Ansible installs definitions in `/usr/share/bash-completion/completions/hei` and
`/usr/local/share/zsh/site-functions/_hei`. Start a new shell session. Bash uses the standard bash-completion
framework and Zsh uses `compinit`. If Zsh has a stale completion cache, run `autoload -Uz compinit && compinit -D`
in the current session. Completion reads active release metadata locally. `hei rollback` suggests only eligible installed targets.
v0.1.7 has no eligible historical targets. Upgrade from v0.1.6 remains supported.
Ansible checks ownership, write permissions and physical destination paths before writing either completion
definition or the launcher.

### Legacy commands

`hei --list` shows public help. `hei bootstrap` maps to `hei apply all`, `hei version` remains compatible, and
`hei deploy` retains the original read-only readiness check.
`cockpit-status`, `tailscale-status`, `samba-status` and `backup-status` map to `status COMPONENT`.
`cockpit-listen`, `tailscale-ip`, `samba-connections` and `backup-schedule` map to `status COMPONENT --details`.
`cockpit-logs` and `backup-logs` map to `logs COMPONENT` and retain positional limits.
`tailscale-login` and `samba-password` map to `login INTEGRATION`, with the old positional Samba username accepted.
`samba-check` maps to `doctor samba`, and `backup-run` maps to `backup run`.

### Output and logs

An interactive terminal shows the running stage, actual Ansible role or task, and elapsed time. The percentage
is the fraction of planned stages processed, including disabled stages. It reaches 100% after required checks and
activation succeed. Narrow terminals use a compact line. Redirected output, CI and `TERM=dumb` use sequential
ASCII output without animation. Verbose mode preserves native diagnostics.
Protected tasks use a generic name. Task-name templates contribute only their literal prefix to the displayed
name. Mark tasks that handle sensitive module data with `no_log`.

`Changed tasks` uses the Ansible task recap. A loop can produce several separate changed-item messages.
The warning total counts callback diagnostics without duplicating aggregate loop events. Logs in
`/var/log/home-edge-infra/` have mode `0600` and are retained for 30 days. Ansible `no_log` remains in effect.

The standalone installer makes at most three attempts for recognized temporary APT failures, including mirror
synchronization. Signature and configuration errors fail immediately. Integrity checks remain enforced.
The curl installer accepts `--verbose`.

Run `sudo hei apply docker` after changing `docker_authorized_users`. Docker group membership grants
root-equivalent privileges. Start a new SSH session for the group change. See [architecture](architecture.md)
and [recovery](recovery.md).
