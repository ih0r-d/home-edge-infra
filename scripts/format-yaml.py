from pathlib import Path
import subprocess


def main() -> None:
    result = subprocess.check_output(
        [
            "git", "ls-files",
            "--cached", "--others",
            "--exclude-standard", "-z",
        ]
    )

    for filename in sorted(set(result.decode().split("\0"))):
        path = Path(filename)

        if path.suffix not in {".yaml", ".yml"}:
            continue

        if not path.is_file() or path.is_symlink():
            continue

        original = path.read_bytes()
        lines = original.splitlines(keepends=True)

        while lines and not lines[0].strip():
            lines.pop(0)

        formatted = b"".join(lines)

        if original != formatted:
            path.write_bytes(formatted)
            print(f"Fixed: {path}")


if __name__ == "__main__":
    main()
