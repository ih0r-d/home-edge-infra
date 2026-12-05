
#!/usr/bin/env python3

"""Validate modular infrastructure configuration."""

import sys
from pathlib import Path

import yaml


ROOT = Path(__file__).resolve().parents[1]
DEFAULTS_DIR = ROOT / "config" / "defaults"
EXAMPLE_FILE = ROOT / "config" / "config.example.yaml"


class UniqueKeyLoader(yaml.SafeLoader):
    """Reject duplicate YAML mapping keys."""

    def construct_mapping(self, node, deep=False):
        self.flatten_mapping(node)
        mapping = {}

        for key_node, value_node in node.value:
            key = self.construct_object(key_node, deep=deep)

            if not isinstance(key, str):
                raise ValueError(
                    f"Invalid configuration key: {key!r}"
                )

            if key in mapping:
                raise ValueError(f"Duplicate YAML key: {key}")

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


def validate_defaults() -> dict[str, Path]:
    """Validate configuration keys across all defaults."""

    files = sorted(DEFAULTS_DIR.glob("*.yaml"))

    if not files:
        raise ValueError("No configuration defaults found")

    keys: dict[str, Path] = {}

    for path in files:
        data = load_mapping(path)

        for key in data:
            if key in keys:
                raise ValueError(
                    f"Duplicate key '{key}': "
                    f"{keys[key].name} and {path.name}"
                )

            keys[key] = path

        print(f"  OK  {path.name} ({len(data)} keys)")

    return keys


def validate_overrides(
    path: Path,
    defaults: dict[str, Path],
) -> None:
    """Reject unknown override keys."""

    overrides = load_mapping(path)
    unknown = sorted(overrides.keys() - defaults.keys())

    if unknown:
        raise ValueError(
            f"{path.name}: unknown configuration keys: "
            f"{', '.join(unknown)}"
        )

    print(f"  OK  {path.name} ({len(overrides)} overrides)")


def main() -> int:
    try:
        defaults = validate_defaults()

        validate_overrides(EXAMPLE_FILE, defaults)

        for argument in sys.argv[1:]:
            validate_overrides(Path(argument), defaults)

    except (OSError, ValueError, yaml.YAMLError) as error:
        print(f"ERROR: {error}", file=sys.stderr)
        return 1

    print(f"\nValidated {len(defaults)} unique configuration keys.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
