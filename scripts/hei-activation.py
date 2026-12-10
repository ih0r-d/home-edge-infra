"""Preserve the installed operator interface across release activation."""

import argparse
import fcntl
import hashlib
import json
import os
import shutil
import stat
import sys
from pathlib import Path


PATH_ROOT = Path("/")
TRUST_UID = 0
INSTALL_ROOT = Path("/opt/home-edge-infra")
LEGACY_ROOT = Path("/opt/home-pi-infra")
LOCK_ROOT = Path("/run/lock")
RECORD_NAME = ".hei-activation"
MANAGED = (
    Path("/usr/local/bin/hei"),
    Path("/usr/share/bash-completion/completions/hei"),
    Path("/usr/local/share/zsh/site-functions/_hei"),
)
NATIVE_JUST = Path("/usr/local/bin/just")
LEGACY_NATIVE_JUST = Path("/usr/local/libexec/home-pi-infra/just-native")
MARKER = "# Managed by Home Edge Infra"


def trusted_path(path, *, directory=False, private=False):
    """Return metadata for a physical, trusted path, or None if absent."""
    if not path.is_absolute() or ".." in path.parts or PATH_ROOT not in (path, *path.parents):
        raise ValueError(f"Invalid installation path: {path}")
    parents = list(path.parents)
    parents = parents[:parents.index(PATH_ROOT) + 1] if parents and path != PATH_ROOT else []
    for absolute in (*reversed(parents), path):
        try:
            metadata = absolute.lstat()
        except FileNotFoundError:
            return None
        expected_type = stat.S_ISDIR if absolute != path or directory else stat.S_ISREG
        forbidden = 0o077 if absolute == path and private else 0o022
        if (not expected_type(metadata.st_mode) or metadata.st_uid != TRUST_UID
                or metadata.st_mode & forbidden):
            raise ValueError(f"Unsafe installation path: {absolute}")
    return metadata


def managed_files():
    files = {}
    for path in MANAGED:
        metadata = trusted_path(path)
        if metadata is not None and MARKER not in path.read_text(encoding="utf-8").splitlines():
            raise ValueError(f"Existing file is not managed by Home Edge Infra: {path}")
        files[path] = metadata
    files[NATIVE_JUST] = trusted_path(NATIVE_JUST)
    return files


def sync_directory(path):
    fd = os.open(path, os.O_DIRECTORY | os.O_RDONLY)
    try:
        os.fsync(fd)
    finally:
        os.close(fd)


def write_private(path, content):
    with os.fdopen(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as output:
        output.write(content)
        output.flush()
        os.fsync(output.fileno())


def require_lock(root):
    """Verify and retain the inherited lifecycle lock throughout the helper."""
    slug = "home-pi-infra" if root == LEGACY_ROOT else "home-edge-infra"
    lock = (LOCK_ROOT / f"{slug}-install.lock").lstat()
    if (not stat.S_ISREG(lock.st_mode) or lock.st_uid != TRUST_UID or lock.st_mode & 0o022
            or not os.path.samestat(lock, os.fstat(9))):
        raise ValueError("The inherited lifecycle lock is unavailable")
    fcntl.flock(9, fcntl.LOCK_EX | fcntl.LOCK_NB)


def pointer_identity(path, root):
    try:
        metadata = path.lstat()
    except FileNotFoundError:
        return None
    if not stat.S_ISLNK(metadata.st_mode) or metadata.st_uid != TRUST_UID:
        raise ValueError(f"Unsafe release pointer: {path}")
    link = path.readlink()
    target = (path.parent / link).resolve(strict=True)
    if target.parent != root / "releases" or trusted_path(target, directory=True) is None:
        raise ValueError(f"Invalid release pointer: {path}")
    return [metadata.st_dev, metadata.st_ino, str(target)]


def remove_disposable(path):
    if trusted_path(path, directory=True, private=True) is not None:
        shutil.rmtree(path)
        sync_directory(path.parent)


def prepare(root, target):
    if target.parent != root / "releases" or trusted_path(target, directory=True) is None:
        raise ValueError(f"Invalid activation release: {target}")
    record = root / RECORD_NAME
    if trusted_path(record, directory=True, private=True) is not None:
        raise ValueError(f"An activation recovery record is still pending: {record}")
    staging = root / f"{RECORD_NAME}.preparing"
    remove_disposable(staging)
    files = managed_files()
    if root == LEGACY_ROOT:
        files[LEGACY_NATIVE_JUST] = trusted_path(LEGACY_NATIVE_JUST)
    previous = pointer_identity(root / "current", root)
    staging.mkdir(mode=0o700)
    next_pointer = staging / "next"
    next_pointer.symlink_to(target)
    candidate = pointer_identity(next_pointer, root)
    snapshots = []
    for index, (path, metadata) in enumerate(files.items()):
        if metadata is None:
            snapshots.append(None)
            continue
        data = path.read_bytes()
        write_private(staging / str(index), data)
        snapshots.append([metadata.st_uid, metadata.st_gid, stat.S_IMODE(metadata.st_mode),
                          hashlib.sha256(data).hexdigest()])
    write_private(staging / "recover.py", Path(__file__).read_bytes())
    write_private(staging / "manifest", json.dumps([1, previous, candidate, snapshots]).encode("utf-8"))
    sync_directory(staging)
    os.rename(staging, record)
    sync_directory(root)


def read_record(record, root):
    manifest = record / "manifest"
    if trusted_path(manifest, private=True) is None:
        raise ValueError(f"Missing activation manifest: {manifest}")
    version, previous, candidate, snapshots = json.loads(manifest.read_text(encoding="utf-8"))
    files = (*MANAGED, NATIVE_JUST)
    if root == LEGACY_ROOT:
        files += (LEGACY_NATIVE_JUST,)
    if version != 1 or not isinstance(snapshots, list) or len(snapshots) != len(files):
        raise ValueError("Invalid activation manifest")
    for identity in (candidate, *([previous] if previous is not None else [])):
        if (not isinstance(identity, list) or len(identity) != 3
                or any(type(number) is not int or number < 0 for number in identity[:2])
                or not isinstance(identity[2], str)):
            raise ValueError("Invalid release pointer identity in activation manifest")
        target = Path(identity[2])
        if target.parent != root / "releases" or trusted_path(target, directory=True) is None:
            raise ValueError(f"Invalid recorded release: {target}")
    payloads = []
    for index, snapshot in enumerate(snapshots):
        if snapshot is None:
            payloads.append(None)
            continue
        backup = record / str(index)
        if (not isinstance(snapshot, list) or len(snapshot) != 4 or snapshot[0] != TRUST_UID
                or any(type(number) is not int or number < 0 for number in snapshot[:3])
                or snapshot[1] >= 2**32 - 1 or snapshot[2] > 0o7777 or snapshot[2] & 0o022
                or trusted_path(backup, private=True) is None):
            raise ValueError(f"Invalid interface snapshot: {backup}")
        data = backup.read_bytes()
        if hashlib.sha256(data).hexdigest() != snapshot[3]:
            raise ValueError(f"Interface snapshot checksum mismatch: {backup}")
        payloads.append((*snapshot[:3], data))
    return previous, candidate, zip(files, payloads)


def restore_file(path, snapshot, temporary):
    metadata = trusted_path(path)
    if snapshot is None:
        if metadata is not None:
            if path in MANAGED and MARKER not in path.read_text(encoding="utf-8").splitlines():
                raise ValueError(f"Unexpected file during activation recovery: {path}")
            path.unlink()
            sync_directory(path.parent)
        return
    uid, gid, mode, data = snapshot
    if (metadata is not None and (metadata.st_uid, metadata.st_gid, stat.S_IMODE(metadata.st_mode))
            == (uid, gid, mode) and path.read_bytes() == data):
        return
    write_private(temporary, data)
    with temporary.open("rb") as staged:
        os.fchown(staged.fileno(), uid, gid)
        os.fchmod(staged.fileno(), mode)
        os.fsync(staged.fileno())
    os.replace(temporary, path)
    sync_directory(path.parent)


def recover(root, *, commit=False):
    record = root / RECORD_NAME
    finished = root / f"{RECORD_NAME}.cleared"
    remove_disposable(finished)
    remove_disposable(root / f"{RECORD_NAME}.preparing")
    if trusted_path(record, directory=True, private=True) is None:
        if commit:
            raise ValueError("The activation recovery record is missing")
        return
    previous, candidate, snapshots = read_record(record, root)
    pointer = root / "current"
    current = pointer_identity(pointer, root)
    if current not in (previous, candidate):
        raise ValueError("The active release changed outside the pending activation")
    if current == previous:
        staged = record / "next"
        if pointer_identity(staged, root) != candidate:
            raise ValueError("The prepared release pointer changed")
        if commit:
            managed_files()
            os.replace(staged, pointer)
            sync_directory(root)
            sync_directory(record)
        else:
            for path, snapshot in snapshots:
                temporary = path.with_name(f".hei-restore-{candidate[1]}-{path.name}")
                if trusted_path(temporary) is not None:
                    temporary.unlink()
                    sync_directory(path.parent)
                restore_file(path, snapshot, temporary)
    # Once renamed, the record is disposable even if file removal is interrupted.
    os.rename(record, finished)
    sync_directory(root)
    remove_disposable(finished)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("operation", choices=("check", "prepare", "recover", "commit"))
    parser.add_argument("root", type=Path, nargs="?")
    parser.add_argument("target", type=Path, nargs="?")
    args = parser.parse_args()
    try:
        if args.operation == "check":
            managed_files()
        else:
            root = args.root
            if root not in (INSTALL_ROOT, LEGACY_ROOT) or trusted_path(root, directory=True) is None:
                raise ValueError(f"Untrusted activation root: {root}")
            require_lock(root)
            if args.operation == "prepare":
                if args.target is None:
                    raise ValueError("The activation release is required")
                prepare(root, args.target)
            else:
                recover(root, commit=args.operation == "commit")
    except (OSError, ValueError, TypeError) as error:
        print(f"[ERROR] HEI activation: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
