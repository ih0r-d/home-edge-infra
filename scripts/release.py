#!/usr/bin/env python3

"""Validate SemVer release metadata shared by local Just commands and CI."""

import argparse
import re
import subprocess
import sys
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


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tag", required=True, help="release tag such as v0.1.0")
    args = parser.parse_args()
    try:
        version = validate_release(args.tag)
    except (OSError, KeyError, ValueError, subprocess.CalledProcessError) as error:
        print(f"Release version validation failed: {error}", file=sys.stderr)
        return 1
    print(f"Release version {version} matches {args.tag}, pyproject.toml, and uv.lock.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
