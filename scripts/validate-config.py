#!/usr/bin/env python3

"""Validate modular infrastructure configuration."""

import argparse
import re
import stat
import sys
from pathlib import Path

import yaml


ROOT = Path(__file__).resolve().parents[1]
DEFAULTS_DIR = ROOT / "config" / "defaults"
EXAMPLE_FILE = ROOT / "config" / "config.example.yaml"
UUID_PATTERN = re.compile(r"[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}")


class UniqueKeyLoader(yaml.SafeLoader):
    """Reject duplicate YAML mapping keys."""

    def construct_mapping(self, node, deep=False):
        self.flatten_mapping(node)
        mapping = {}

        for key_node, value_node in node.value:
            key = self.construct_object(key_node, deep=deep)

            if not isinstance(key, str):
                raise ValueError("Configuration keys must be strings")

            if key in mapping:
                raise ValueError(f"Duplicate YAML key: {key!r}")

            mapping[key] = self.construct_object(
                value_node, deep=deep
            )

        return mapping


def load_mapping(path: Path) -> dict:
    """Load a YAML configuration mapping."""

    with path.open(encoding="utf-8") as stream:
        data = yaml.load(stream, Loader=UniqueKeyLoader)

    if not isinstance(data, dict):
        raise ValueError(
            f"{path.name}: expected a YAML mapping"
        )

    return data


def validate_defaults(*, verbose: bool) -> dict[str, object]:
    """Validate configuration keys across all defaults."""

    files = sorted(DEFAULTS_DIR.glob("*.yaml"))

    if not files:
        raise ValueError("No configuration defaults found")

    defaults: dict[str, object] = {}
    key_sources: dict[str, Path] = {}

    for path in files:
        data = load_mapping(path)

        for key in data:
            if key in key_sources:
                raise ValueError(
                    f"Duplicate key '{key}': "
                    f"{key_sources[key].name} and {path.name}"
                )

            key_sources[key] = path

        defaults.update(data)
        if verbose:
            print(f"  OK  {path.name} ({len(data)} keys)")

    return defaults


def validate_types(
    types: dict[str, list[str]],
    defaults: dict[str, object],
    source: str,
) -> None:
    """Check type names without requiring the effective configuration values."""

    for key, (kind, *item_types) in types.items():
        expected = type(defaults[key]).__name__
        if kind != expected:
            raise ValueError(f"{source}: {key} must be of type {expected}")

        if kind == "list" and any(item != "str" for item in item_types):
            raise ValueError(f"{source}: {key} must be a list of strings")


def validate_overrides(
    path: Path,
    defaults: dict[str, object],
    *,
    allow_empty_uuid: bool = False,
) -> int:
    """Validate override keys and types against the modular defaults."""

    overrides = load_mapping(path)
    unknown = sorted(overrides.keys() - defaults.keys())

    if unknown:
        raise ValueError(
            f"{path.name}: unknown configuration keys: "
            f"{', '.join(map(repr, unknown))}"
        )

    types = {}
    for key, value in overrides.items():
        items = [type(item).__name__ for item in value] if isinstance(value, list) else []
        types[key] = [type(value).__name__, *items]
    validate_types(types, defaults, path.name)

    if "storage_device_uuid" in overrides:
        storage_uuid = overrides["storage_device_uuid"]
        if not (allow_empty_uuid and storage_uuid == "") and not UUID_PATTERN.fullmatch(storage_uuid):
            raise ValueError(f"{path.name}: storage_device_uuid must be a filesystem UUID in 8-4-4-4-12 form")

    return len(overrides)


def trusted_host_config_exists(path: Path) -> bool:
    """Validate the host file and its existing path components without following links."""

    if path.anchor != "/" or ".." in path.parts:
        raise ValueError("Host configuration must use an absolute path without parent traversal")

    for component in [*reversed(path.parents), path]:
        try:
            metadata = component.lstat()
        except FileNotFoundError:
            return False

        if stat.S_ISLNK(metadata.st_mode):
            raise ValueError(f"{component}: symbolic links are not allowed")

        if component == path:
            if not stat.S_ISREG(metadata.st_mode):
                raise ValueError(f"{component}: expected a regular file")
        elif not stat.S_ISDIR(metadata.st_mode):
            raise ValueError(f"{component}: expected a directory")

        if metadata.st_uid != 0 or metadata.st_mode & (stat.S_IWGRP | stat.S_IWOTH):
            raise ValueError(f"{component}: must be owned by root and writable only by its owner")

    return True


def physical_host_config(path: Path) -> Path:
    """Accept only the exact root-owned directory bridge used by the legacy upgrade."""
    canonical = Path("/etc/home-edge-infra")
    legacy = Path("/etc/home-pi-infra")
    if path == canonical / "config.yaml" and canonical.is_symlink():
        if canonical.lstat().st_uid != 0 or canonical.readlink() != legacy:
            raise ValueError("Untrusted Home Edge Infra configuration bridge")
        return legacy / path.name
    return path


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--host-config", type=Path, help="validate the controller's host configuration and its path")
    mode.add_argument("--disabled-optional", type=Path, help="print disabled optional services from a host configuration")
    mode.add_argument("--resolve-host-config", type=Path, help="validate and print the physical host configuration path")
    mode.add_argument("--effective-types", action="store_true", help="validate Ansible type names from standard input")
    parser.add_argument("overrides", nargs="*", type=Path, help="validate additional configuration files")
    args = parser.parse_args()
    host_config = args.host_config or args.resolve_host_config
    static_check = host_config is None and args.disabled_optional is None and not args.effective_types
    if not static_check and args.overrides:
        parser.error("validation modes cannot be combined with positional configuration files")

    try:
        defaults = validate_defaults(verbose=static_check)

        if args.effective_types:
            types = yaml.load(sys.stdin, Loader=UniqueKeyLoader)
            if not isinstance(types, dict) or types.keys() != defaults.keys():
                raise ValueError("Effective configuration types must cover all keys in the modular defaults")
            for key, kinds in types.items():
                if not isinstance(kinds, list) or not kinds or any(not isinstance(kind, str) for kind in kinds):
                    raise ValueError(f"Effective configuration: invalid type information for {key}")
            validate_types(types, defaults, "Effective configuration")
            return 0

        if args.disabled_optional is not None:
            path = physical_host_config(args.disabled_optional)
            if not trusted_host_config_exists(path):
                raise ValueError("Host configuration is absent")
            validate_overrides(path, defaults)
            effective = defaults | load_mapping(path)
            optional = {
                "Tailscale": "tailscale_enabled",
                "Samba": "samba_enabled",
                "Cockpit": "cockpit_enabled",
                "Restic": "backup_enabled",
            }
            print(",".join(label for label, key in optional.items() if not effective[key]))
            return 0

        if host_config is not None:
            path = physical_host_config(host_config)
            try:
                if not trusted_host_config_exists(path):
                    print("absent")
                    return 0
                validate_overrides(path, defaults)
            except PermissionError as error:
                raise ValueError(
                    f"{host_config}: the Ansible controller user must be able to traverse its parents and read it"
                ) from error
            print(path if args.resolve_host_config is not None else "present")
            return 0

        for path in [EXAMPLE_FILE, *args.overrides]:
            count = validate_overrides(path, defaults, allow_empty_uuid=path.resolve() == EXAMPLE_FILE)
            print(f"  OK  {path.name} ({count} overrides)")

    except yaml.YAMLError as error:
        mark = getattr(error, "problem_mark", None)
        location = f" at line {mark.line + 1}, column {mark.column + 1}" if mark else ""
        print(f"ERROR: Invalid YAML{location}", file=sys.stderr)
        return 1
    except (OSError, ValueError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1

    print(f"\nValidated {len(defaults)} unique configuration keys.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
