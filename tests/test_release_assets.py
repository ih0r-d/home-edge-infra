"""Test the Just packaging and checksum steps without a tag or publication."""

from __future__ import annotations

import hashlib
import os
import shutil
import subprocess
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


class ReleaseAssetTests(unittest.TestCase):
    def test_transition_archive_names_checksums_and_no_overwrites(self) -> None:
        with tempfile.TemporaryDirectory(prefix="hei-release-") as name:
            root = Path(name)
            (root / "scripts").mkdir()
            metadata_files = (
                "VERSION", "pyproject.toml", "uv.lock", "scripts/release.py", "scripts/project.sh",
                "install.sh", "scripts/hei.sh", "ansible/roles/base/tasks/just.yaml",
                "config/defaults/system.yaml", "config/config.example.yaml",
            )
            for path in metadata_files:
                destination = root / path
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy(ROOT / path, destination)
            shutil.copy(ROOT / "just/release.just", root / "justfile")
            bin_dir = root / "bin"
            bin_dir.mkdir()
            git = bin_dir / "git"
            # Only the Git tag/object lookup is substituted. The recipe still
            # runs the version checker, gzip, SHA256 and asset creation.
            git.write_text(
                '#!/bin/sh\n'
                'case "$1" in\n'
                'rev-parse) printf "fixture-commit\\n";;\n'
                'archive) tar -cf - "${3#--prefix=}/";;\n'
                '*) exit 2;;\n'
                'esac\n',
            )
            git.chmod(0o755)
            archive_root = root / "home-pi-infra-0.1.6"
            archive_root.mkdir()
            for path in metadata_files:
                destination = archive_root / path
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy(root / path, destination)
            uv = bin_dir / "uv"
            uv.write_text(f'#!/bin/sh\nshift 3\nexec "{sys.executable}" "$@"\n')
            uv.chmod(0o755)
            env = {**os.environ, "PATH": f"{bin_dir}:{os.environ['PATH']}"}
            result = subprocess.run(["just", "release-build", "v0.1.6"], cwd=root, env=env,
                                    text=True, capture_output=True, check=False)
            self.assertEqual(result.returncode, 0, result.stderr)
            legacy = root / "dist/home-pi-infra-0.1.6.tar.gz"
            canonical = root / "dist/home-edge-infra-0.1.6.tar.gz"
            self.assertEqual(legacy.read_bytes(), canonical.read_bytes())
            digest = hashlib.sha256(legacy.read_bytes()).hexdigest()
            for manifest, archive in (("SHA256SUMS", legacy), ("SHA256SUMS.edge", canonical)):
                self.assertEqual((root / "dist" / manifest).read_text(), f"{digest}  {archive.name}\n")
            with tarfile.open(canonical) as archive:
                self.assertIn("home-pi-infra-0.1.6/scripts/release.py", archive.getnames())
            result = subprocess.run(["just", "release-build", "v0.1.6"], cwd=root, env=env,
                                    text=True, capture_output=True, check=False)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Release asset already exists", result.stderr)
            self.assertEqual(hashlib.sha256(legacy.read_bytes()).hexdigest(), digest)
            metadata = subprocess.run(
                [sys.executable, str(archive_root / "scripts/release.py"), "--tag", "v0.1.6"],
                cwd=archive_root, env={**env, "PROJECT_SLUG": "untrusted-override"},
                capture_output=True, text=True, check=False,
            )
            self.assertEqual(metadata.returncode, 0, metadata.stderr)
            (archive_root / "config/defaults/system.yaml").write_text("system_hostname: incompatible\n")
            metadata = subprocess.run(
                [sys.executable, str(archive_root / "scripts/release.py"), "--tag", "v0.1.6"],
                cwd=archive_root, env=env, capture_output=True, text=True, check=False,
            )
            self.assertNotEqual(metadata.returncode, 0)
            self.assertIn("project identity does not match", metadata.stderr)

