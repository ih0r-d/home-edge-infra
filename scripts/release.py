#!/usr/bin/env python3

"""Validate SemVer release metadata shared by local Just commands and CI."""

import argparse
import re
import sys
import tomllib
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
VERSION_PATTERN = re.compile(
    r"(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)"
    r"(?:-([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?"
    r"(?:\+([0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*))?"
)


def validate_release(tag: str) -> str:
    """Validate SemVer and consistency across VERSION, pyproject, lock and tag."""

    version = (ROOT / "VERSION").read_text(encoding="utf-8").strip()
    match = VERSION_PATTERN.fullmatch(version)
    if match is None or tag != f"v{version}":
        raise ValueError("Git tag must be v<SemVer> and match VERSION")
    prerelease = match.group(4)
    if prerelease and any(
        item.isdigit() and len(item) > 1 and item.startswith("0")
        for item in prerelease.split(".")
    ):
        raise ValueError("numeric SemVer prerelease identifiers cannot have leading zeroes")

    project = tomllib.loads((ROOT / "pyproject.toml").read_text(encoding="utf-8"))
    lock = tomllib.loads((ROOT / "uv.lock").read_text(encoding="utf-8"))
    package_name = project["project"]["name"]
    lock_entries = [item for item in lock["package"] if item["name"] == package_name]
    if project["project"]["version"] != version or len(lock_entries) != 1 or lock_entries[0]["version"] != version:
        raise ValueError("VERSION, pyproject.toml, and uv.lock must have the same release version")
    return version


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tag", required=True, help="release tag such as v0.1.0")
    args = parser.parse_args()
    try:
        version = validate_release(args.tag)
    except (OSError, KeyError, ValueError, tomllib.TOMLDecodeError) as error:
        print(f"Release version validation failed: {error}", file=sys.stderr)
        return 1
    print(f"Release version {version} matches {args.tag}, pyproject.toml, and uv.lock.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
