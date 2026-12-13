#!/usr/bin/env python3

"""Build local snapshots and verify release assets before publication."""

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
from pathlib import Path

from scripts.release import CORE_VERSION, ROOT, SNAPSHOT_NAMESPACE, validate_package_version, validate_release


INSTALLER_MODULES = (
    "installer/main.sh", "installer/artifacts.sh", "installer/dependencies.sh",
    "installer/lifecycle.sh", "installer/platform.sh", "installer/progress.sh", "installer/trust.sh",
)
SNAPSHOT_METADATA = ".hei-snapshot"
SNAPSHOT_REQUIRED_FILES = (
    "VERSION", "pyproject.toml", "uv.lock", "install.sh", "justfile",
    "scripts/project.sh", "scripts/release.py", "scripts/run-stage.sh",
    "scripts/hei-activation.py", "scripts/hei.sh", "scripts/hei-cli.sh",
    "scripts/stage-progress.py", "scripts/update.sh",
    "ansible/playbooks/bootstrap.yaml", "ansible/playbooks/deploy.yaml",
    "ansible/roles/base/tasks/just.yaml", "config/defaults/system.yaml", "config/config.example.yaml",
)


def git_bytes(*arguments):
    return subprocess.check_output(
        ["git", "--no-replace-objects", *arguments], cwd=ROOT,
        env={**os.environ, "GIT_GRAFT_FILE": ""},
    )


def git(*arguments):
    return git_bytes(*arguments).decode("utf-8").strip()


def committed_installer_files(run_git, commit):
    def read(name):
        entry = run_git("ls-tree", "-z", commit, "--", name).partition(b"\t")[0].split()
        if not entry or entry[0] not in {b"100644", b"100755"}:
            raise ValueError(f"installer requires a regular committed file: {name}")
        return run_git("cat-file", "blob", entry[2].decode("ascii"))

    installer = read("install.sh")
    files = {"install.sh": installer}
    # Historical revisions carry their complete standalone installer.
    if b'installer/main.sh' in installer or run_git("ls-tree", "-z", commit, "--", "installer"):
        files.update((name, read(name)) for name in INSTALLER_MODULES)
    return files


def check_archive_installer(archive, members, prefix, expected):
    for name, contents in expected.items():
        matches = [member for member in members if member.name == f"{prefix}/{name}"]
        if len(matches) != 1 or not matches[0].isfile():
            raise ValueError(f"release archive requires exactly one regular {name}")
        with archive.extractfile(matches[0]) as source:
            if source.read() != contents:
                raise ValueError(f"archived {name} differs from the committed installer files")


def build_snapshot(target, revision, slug):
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
    prefix = f"{slug}-{identity}"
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

        def run_isolated(*arguments):
            return subprocess.check_output([*isolated_git, *arguments], cwd=work, env=env)

        expected_installer = committed_installer_files(run_isolated, commit)
        history = run_isolated("rev-list", commit).decode("ascii")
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
            archive_members = archive.getmembers()
            members = {member.name: member for member in archive_members}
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
            check_archive_installer(archive, archive_members, prefix, expected_installer)
            installer.write_bytes(expected_installer["install.sh"])
        core_end = CORE_VERSION.match(version).end()
        if (project["name"] != slug or SNAPSHOT_NAMESPACE.match(version[core_end:])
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


def validate_publish_asset(version, directory, slug, installer):
    archive_name = f"{slug}-{version}.tar.gz"
    legacy = version == "0.1.6"
    prefix = f"home-pi-infra-{version}" if legacy else f"{slug}-{version}"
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
        check_archive_installer(archive, members, prefix, installer)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--tag", help="verify a tagged installer and optional release assets")
    mode.add_argument("--snapshot", metavar="TARGET", help="build a local snapshot for TARGET")
    parser.add_argument("--revision", default="HEAD")
    parser.add_argument("--publish-assets", type=Path)
    args = parser.parse_args()
    try:
        identity = (ROOT / "scripts/project.sh").read_text(encoding="utf-8")
        slugs = re.findall(r'^readonly PROJECT_SLUG="([a-z0-9-]+)"$', identity, re.MULTILINE)
        if len(slugs) != 1:
            raise ValueError("scripts/project.sh requires one literal PROJECT_SLUG")
        slug = slugs[0]
        if args.snapshot is not None:
            print(build_snapshot(args.snapshot, args.revision, slug))
        else:
            version = validate_release(args.tag)
            commit = git("rev-parse", "--verify", "--end-of-options", f"{args.tag}^{{commit}}")
            installer = committed_installer_files(git_bytes, commit)
            if args.publish_assets is not None:
                validate_publish_asset(version, args.publish_assets, slug, installer)
    except (OSError, KeyError, ValueError, tarfile.TarError, subprocess.CalledProcessError) as error:
        print(f"Release asset validation failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
