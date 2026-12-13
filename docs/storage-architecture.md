# Storage architecture for v0.2.0

[Українська](storage-architecture.uk.md) · [Design #17](https://github.com/ih0r-d/home-edge-infra/issues/17) · [Implementation #18](https://github.com/ih0r-d/home-edge-infra/issues/18)

This is the approved design for #18. The current release uses a dedicated ext4 filesystem at `/srv`. Follow the [current installation guide](installation.md) until #18 is implemented. The [platform gate](ROADMAP.md#v020-platform-matrix) remains in force.

## Layouts and configuration

| Layout | `storage_layout` | Required `storage_device_uuid` | Trade-off |
| --- | --- | --- | --- |
| Dedicated disk | `dedicated` | UUID of a prepared ext4 filesystem on a separate disk, directly on the disk or on one of its partitions. Mount it at `/srv`. | The OS and administrative access can remain available when the workload disk is missing. |
| Dedicated partition | `dedicated` | UUID of a prepared ext4 filesystem on a separate partition, which may share the OS disk. Mount it at `/srv`. | The filesystem has its own space allocation. When it shares the OS disk, disk failure affects both filesystems. |
| Single disk with a shared filesystem | `single_disk` | UUID of the ext4 filesystem mounted at `/`. Use `/srv` as a directory on that mount. | The OS and workloads share capacity and can both be affected by disk failure or exhaustion. |

An omitted `storage_layout` means `dedicated`. Existing host configurations with `storage_device_uuid` keep their behavior and paths. The UUID is mandatory in both modes and uses the filesystem UUID in `8-4-4-4-12` form. The operator selects the UUID explicitly. Device names, labels and partition UUIDs are insufficient. In `dedicated` the selected UUID must differ from the root filesystem UUID. The same validation applies to both dedicated layouts, regardless of disk naming or hardware topology.

`/srv` is the supported storage base in every layout. In `dedicated`, retain the existing `UUID=…` mount configuration in `/etc/fstab`, including `nofail` and the bounded device timeout. Accept an existing mount that matches the contract in place. In `single_disk`, require an explicit opt-in and leave the root mount configuration to the OS. Any separate `/srv` mount or conflicting `fstab` entry blocks this mode.

## Directory ownership

| Path | Owner of the permission policy |
| --- | --- |
| `/srv` | HEI prepares the mount point or creates the directory when needed, with `root:root` and `0755`. |
| `/srv/docker` | Docker owns the top-level policy of `root:root`, `0711`. |
| `/srv/containerd` | containerd owns the top-level policy of `root:root`, `0700`. |
| `/srv/services`, `/srv/apps`, `/srv/lab`, `/srv/backups`, `/srv/logs` | The storage role uses the existing defaults of `root:root`, `0755`, and honors compatible inventory overrides for workspace ownership and mode. |
| `/srv/storage` | The storage role uses the workspace defaults for creation and preserves existing metadata. When enabled, Samba manages the share root and its configured directories. |

Apply permissions to managed directories only, without recursive ownership or mode changes. The storage role preserves the metadata of existing Docker and containerd roots. Operators and applications control their own content and permissions inside the workspace.

## Shared storage validation contract

1. **Resolve the expected filesystem.** Use the effective layout and configured UUID. Require exactly one matching block device with an ext4 filesystem. A UUID symlink alone cannot establish uniqueness. Reject ambiguity, including a cloned filesystem with the same UUID.
2. **Verify the live mount.** In `dedicated`, require the filesystem mounted at exactly `/srv`. Verify its source device, UUID, filesystem type, filesystem root and writable mount state. In `single_disk`, verify those properties for the actual mount at `/` and require `/srv` to resolve through that same mount. Mount identity comes from the live mount table. Matching UUIDs alone cannot validate a bind mount or a nested mount.
3. **Verify each managed path in use.** Require a canonical absolute path at or beneath `/srv`, without symbolic links or non-directory components. Compare the mount containing each path with the verified mount, including mount identity so an overlaid path with the same UUID still fails. For a directory that provisioning may create, inspect its nearest existing parent first and verify the directory after creation. Checks cover managed paths involved in the operation and leave application-managed mounts inside the data trees to the applications.

| Consumer | When to enforce the contract |
| --- | --- |
| Full and targeted provisioning | Before storage-dependent changes, check the configured destination, any existing mount and conflicting `fstab` entries. Full provisioning may mount verified dedicated storage after checking that an unmounted `/srv` is absent or empty, including hidden entries. Recheck the live mount and relevant paths before writing workspace data or starting services. Targeted storage-dependent provisioning requires the correct backing filesystem to be in place. |
| Readiness and `hei doctor` | Use the same checks in read-only mode. Require the relevant paths to exist and retain live Docker/containerd data-root and service readiness checks. `hei doctor` uses the read-only readiness path and reports storage failures. |
| systemd guards | Check the configured filesystem and the managed paths the service uses before it starts or writes. Retain the dedicated mount dependency and loss-of-mount behavior for Docker and containerd, including Docker socket activation. Check the root mount and path identity in `single_disk`. Apply the contract to Samba and the backup service when enabled. |

## Failure behavior and data preservation

- Stop at the storage check when the expected device or mount is missing, the mount is read-only, its identity differs, a path conflicts, or the checks cannot establish the destination. Report the expected layout, UUID and path and the observed conflict. Preserve existing mounts, entries and data on a conflict.
- A missing dedicated disk or partition blocks dependent services and prevents writes to the underlying `/srv` on the OS filesystem, including microSD. When the OS filesystem is available, the configured mount timeout and `nofail` preserve boot and administrative access. Restore the expected filesystem, then verify readiness against the existing data.
- A change of layout, UUID or data paths on an existing installation requires an operator-led transition. If the requested target conflicts with existing mount, `fstab` or HEI service configuration, or the binding for existing data cannot be established, stop before switching targets. Keep the existing checks for data under `/var/lib/docker` and `/var/lib/containerd`. HEI must never automatically format, partition, resize, copy, move or delete storage data, or mount over a nonempty unmounted `/srv`.

## Acceptance criteria for #18

1. In isolated Linux, exercise all three layouts and a legacy configuration that only sets `storage_device_uuid`. Verify the expected mount and paths, an unchanged platform gate, and the absence of any new `/srv` entry in `fstab` for `single_disk`.
2. On an existing installation, repeat full and targeted `apply`. Verify stable `fstab`, effective configuration, top-level modes and ownership, and no repeated permission changes. Verify that an existing Docker image ID, volume contents and containerd data survive. Confirm that changing the configured layout, UUID or paths does not relocate existing data.
3. Exercise missing, incorrect and duplicate UUIDs, incorrect filesystem type, a read-only mount, conflicting `fstab` entries, and a nonempty unmounted `/srv`. Include symbolic links, files in place of directories, nested mounts and a bind mount with the expected UUID. In `single_disk`, also test a mismatched root UUID and a separate mount at `/srv`. Confirm that no data is written to the wrong filesystem and existing data remains intact.
4. In isolated Linux with systemd, verify that Docker, the Docker socket, containerd and enabled dependent services are blocked when their storage is unavailable or wrong. Restore the expected filesystem and verify startup, readiness, `hei doctor` and access to existing data. Physical acceptance without the SSD belongs to [#20](https://github.com/ih0r-d/home-edge-infra/issues/20).
5. Run the targeted storage regressions and `just validate`. Update the English and Ukrainian installation, recovery and acceptance guides when #18 ships the new behavior.
