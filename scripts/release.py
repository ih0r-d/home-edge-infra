#!/usr/bin/env python3

"""Validate SemVer release metadata shared by local Just commands and CI."""

import argparse
import gzip
import hashlib
import io
import os
import re
import shutil
import subprocess
import sys
import tarfile
import tempfile
import tomllib
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
VERSION_PATTERN = re.compile(
    r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)"
    r"(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?"
    r"(?:\+([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?"
)
CORE_VERSION = re.compile(r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)")
SNAPSHOT_NAMESPACE = re.compile(r"-snapshot(?:[.+]|$)")
SNAPSHOT_METADATA = ".hei-snapshot"
PROJECT_SLUG = "home-edge-infra"
SNAPSHOT_REQUIRED_FILES = (
    "VERSION", "pyproject.toml", "uv.lock", "install.sh", "justfile",
    "scripts/project.sh", "scripts/release.py", "scripts/run-stage.sh",
    "scripts/hei-activation.py", "scripts/hei.sh", "scripts/hei-cli.sh",
    "scripts/stage-progress.py", "scripts/update.sh",
    "ansible/playbooks/bootstrap.yaml", "ansible/playbooks/deploy.yaml",
    "ansible/roles/base/tasks/just.yaml", "config/defaults/system.yaml", "config/config.example.yaml",
)


def validate_identity(project: dict) -> None:
    """Verify static identities needed before the shared shell metadata is available."""

    metadata = subprocess.check_output(
        [
            "bash", "-eu", "-c",
            'source "$1"; printf "%s\\n" "$PROJECT_NAME" "$PROJECT_SLUG" '
            '"$PROJECT_CLI" "$PROJECT_OWNER" "$PROJECT_DEFAULT_HOSTNAME"',
            "metadata", str(ROOT / "scripts" / "project.sh"),
        ],
        text=True, encoding="utf-8",
    ).splitlines()
    name, slug, cli, owner, hostname = metadata
    if project["name"] != slug:
        raise ValueError("Python package name must match the project slug")

    static_values = {
        "install.sh": (
            f'readonly PROJECT_NAME="{name}"',
            f'readonly PROJECT_SLUG="{slug}"',
            f'readonly PROJECT_OWNER="{owner}"',
        ),
        "scripts/hei.sh": (
            f'readonly ACTIVE_RELEASE="/opt/{slug}/current"',
            f"# Managed by {name}",
        ),
        "ansible/roles/base/tasks/just.yaml": (f"dest: /usr/local/bin/{cli}",),
        "config/defaults/system.yaml": (f"system_hostname: {hostname}",),
        "config/config.example.yaml": (f"system_hostname: {hostname}",),
    }
    for filename, expected in static_values.items():
        lines = {line.strip() for line in (ROOT / filename).read_text(encoding="utf-8").splitlines()}
        if any(line not in lines for line in expected):
            raise ValueError(f"{filename}: project identity does not match scripts/project.sh")


def validate_package_version(read):
    version = read("VERSION").strip()
    match = VERSION_PATTERN.fullmatch(version)
    if match is None:
        raise ValueError("VERSION must contain a SemVer version")
    prerelease = match.group(4)
    if prerelease and any(
        item.isdigit() and len(item) > 1 and item.startswith("0")
        for item in prerelease.split(".")
    ):
        raise ValueError("numeric SemVer prerelease identifiers cannot have leading zeroes")

    project = tomllib.loads(read("pyproject.toml"))["project"]
    lock = tomllib.loads(read("uv.lock"))
    package_name = project["name"]
    lock_entries = [item for item in lock["package"] if item["name"] == package_name]
    if project["version"] != version or len(lock_entries) != 1 or lock_entries[0]["version"] != version:
        raise ValueError("VERSION, pyproject.toml, and uv.lock must have the same release version")
    return version, project


def validate_release(tag: str) -> str:
    """Validate SemVer and consistency across VERSION, pyproject, lock and tag."""

    version, project = validate_package_version(
        lambda name: (ROOT / name).read_text(encoding="utf-8")
    )
    if tag != f"v{version}" or SNAPSHOT_NAMESPACE.match(version[CORE_VERSION.match(version).end():]):
        raise ValueError("Git tag must be v<SemVer>, match VERSION, and use the release namespace")
    validate_identity(project)
    return version


def git(*arguments):
    return subprocess.check_output(
        ["git", "--no-replace-objects", *arguments], cwd=ROOT, text=True,
        env={**os.environ, "GIT_GRAFT_FILE": ""},
    ).strip()


def build_snapshot(target, revision):
    if not CORE_VERSION.fullmatch(target) or tuple(map(int, target.split("."))) <= (0, 1, 7):
        raise ValueError("snapshot target must be a release version newer than 0.1.7")
    if git("status", "--porcelain", "--untracked-files=no", "--ignore-submodules=none"):
        raise ValueError("snapshot builds require clean tracked files and index")
    if git("rev-parse", "--is-shallow-repository") != "false":
        raise ValueError("snapshot builds require complete Git history")
    commit = git("rev-parse", "--verify", "--end-of-options", f"{revision}^{{commit}}")
    if not re.fullmatch(r"[0-9a-f]{40}", commit):
        raise ValueError("snapshot builds require a full SHA-1 Git commit")

    identity = f"{target}-snapshot.g{commit[:12]}"
    prefix = f"{PROJECT_SLUG}-{identity}"
    output = ROOT / "dist" / "snapshots" / identity
    output.parent.mkdir(parents=True, exist_ok=True)
    if output.exists() or output.is_symlink():
        raise ValueError(f"snapshot assets already exist: {output.relative_to(ROOT)}")

    with tempfile.TemporaryDirectory(prefix=".snapshot-build.", dir=output.parent) as directory:
        work = Path(directory)
        object_directory = git("rev-parse", "--path-format=absolute", "--git-path", "objects")
        # Share objects only. The fresh bare repository has no refs, grafts,
        # info attributes, or local config from the source checkout.
        repository = work / "git"
        env = {key: value for key, value in os.environ.items() if not key.startswith("GIT_")}
        env.update(GIT_CONFIG_NOSYSTEM="1", GIT_CONFIG_GLOBAL=os.devnull, GIT_ATTR_NOSYSTEM="1")
        isolated_git = [
            "git", "--no-replace-objects", f"--git-dir={repository}",
            "-c", f"core.attributesFile={os.devnull}",
        ]
        subprocess.run(
            [*isolated_git, "init", "--quiet", "--bare", "--template=", "--object-format=sha1"],
            cwd=work, env=env, check=True,
        )
        (repository / "objects/info/alternates").write_text(f"{object_directory}\n", encoding="utf-8")
        history = subprocess.check_output(
            [*isolated_git, "rev-list", commit], cwd=work, env=env, text=True,
        )
        # Exclude the candidate itself while retaining ancestry through all merge parents.
        ancestors = sorted(ancestor for ancestor in history.splitlines() if ancestor != commit)
        tar_path = work / "snapshot.tar"
        subprocess.run(
            [*isolated_git, "archive", "--format=tar", f"--prefix={prefix}/",
             f"--output={tar_path}", commit],
            cwd=work, env=env, check=True,
        )
        installer = work / "install.sh"
        with tarfile.open(tar_path, "r:") as archive:
            members = {member.name: member for member in archive}
            if any(f"{prefix}/{name}" in members for name in (SNAPSHOT_METADATA, ".release.sha256")):
                raise ValueError("tracked snapshot or installer metadata is reserved")
            for name in SNAPSHOT_REQUIRED_FILES:
                member = members.get(f"{prefix}/{name}")
                if member is None or not member.isfile():
                    raise ValueError(f"snapshot archive requires a regular file: {name}")

            def read(name):
                with archive.extractfile(members[f"{prefix}/{name}"]) as source:
                    return source.read().decode("utf-8")

            version, project = validate_package_version(read)
            if read("VERSION").rstrip("\n") != version:
                raise ValueError("snapshot VERSION must match the source package version exactly")
            if "readonly PROJECT_SNAPSHOT_FORMAT=1" not in read("scripts/project.sh").splitlines():
                raise ValueError("the selected revision must support snapshot format 1")
            with archive.extractfile(members[f"{prefix}/install.sh"]) as source, installer.open("wb") as destination:
                shutil.copyfileobj(source, destination)
        core_end = CORE_VERSION.match(version).end()
        if (project["name"] != PROJECT_SLUG or SNAPSHOT_NAMESPACE.match(version[core_end:])
                or tuple(map(int, version[:core_end].split("."))) > tuple(map(int, target.split(".")))):
            raise ValueError("the source package identity is incompatible with the snapshot target")
        contents = ("\n".join(["1", target, version, commit, *ancestors]) + "\n").encode("ascii")
        metadata = tarfile.TarInfo(f"{prefix}/{SNAPSHOT_METADATA}")
        metadata.size = len(contents)
        with tarfile.open(tar_path, "a") as archive:
            archive.addfile(metadata, io.BytesIO(contents))

        asset = work / f"{prefix}.tar.gz"
        with tar_path.open("rb") as source, asset.open("wb") as destination:
            with gzip.GzipFile(filename="", fileobj=destination, mode="wb", mtime=0) as compressed:
                shutil.copyfileobj(source, compressed)
        with asset.open("rb") as source:
            digest = hashlib.file_digest(source, "sha256").hexdigest()
        manifest = work / "SHA256SUMS"
        manifest.write_text(f"{digest}  {asset.name}\n", encoding="ascii")
        output.mkdir()
        try:
            for artifact in (asset, manifest, installer):
                artifact.rename(output / artifact.name)
        except OSError:
            shutil.rmtree(output)
            raise
    return output.relative_to(ROOT)


def validate_publish_asset(version, directory):
    archive_name = f"{PROJECT_SLUG}-{version}.tar.gz"
    legacy = version == "0.1.6"
    prefix = f"home-pi-infra-{version}" if legacy else f"{PROJECT_SLUG}-{version}"
    assets = {"SHA256SUMS": archive_name}
    if legacy:
        assets = {"SHA256SUMS": f"{prefix}.tar.gz", "SHA256SUMS.edge": archive_name}
    for manifest, expected in assets.items():
        contents = (directory / manifest).read_text(encoding="ascii")
        if not re.fullmatch(rf"[0-9a-fA-F]{{64}}  {re.escape(expected)}\n", contents):
            raise ValueError(f"{manifest} must name exactly {expected}")
    with tarfile.open(directory / archive_name, "r:gz") as archive:
        members = archive.getmembers()
        if (not any(item.isdir() and item.name.rstrip("/") == prefix for item in members)
                or any(item.name.rstrip("/") != prefix and not item.name.startswith(f"{prefix}/") for item in members)
                or any(item.name == f"{prefix}/{SNAPSHOT_METADATA}" for item in members)):
            raise ValueError("published assets must have the release archive root and no snapshot metadata")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--tag", help="release tag such as v0.1.0")
    mode.add_argument("--snapshot", metavar="TARGET", help="build a local snapshot for TARGET")
    parser.add_argument("--revision", default="HEAD")
    parser.add_argument("--publish-assets", type=Path)
    args = parser.parse_args()
    try:
        if args.snapshot is not None:
            print(build_snapshot(args.snapshot, args.revision))
            return 0
        version = validate_release(args.tag)
        if args.publish_assets is not None:
            validate_publish_asset(version, args.publish_assets)
    except (OSError, KeyError, ValueError, tarfile.TarError, subprocess.CalledProcessError) as error:
        print(f"Release version validation failed: {error}", file=sys.stderr)
        return 1
    print(f"Release version {version} matches {args.tag}, pyproject.toml, and uv.lock.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
