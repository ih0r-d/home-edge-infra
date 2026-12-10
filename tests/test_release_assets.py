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
        self.verify_assets("0.1.6")

    def test_canonical_archive_contains_the_operator_assets(self) -> None:
        self.verify_assets((ROOT / "VERSION").read_text().strip())

    def verify_assets(self, version: str) -> None:
        tag = f"v{version}"
        transition = version == "0.1.6"
        with tempfile.TemporaryDirectory(prefix="hei-release-") as name:
            root = Path(name)
            (root / "scripts").mkdir()
            metadata_files = (
                "VERSION", "pyproject.toml", "uv.lock", "scripts/release.py", "scripts/project.sh",
                "install.sh", "scripts/hei.sh", "ansible/roles/base/tasks/just.yaml",
                "config/defaults/system.yaml", "config/config.example.yaml",
                "scripts/hei-cli.sh", "scripts/hei.bash", "scripts/_hei", "scripts/stage-progress.py",
                "scripts/hei-activation.py",
            )
            for path in metadata_files:
                destination = root / path
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy(ROOT / path, destination)
            if transition:
                for version_file in ("VERSION", "pyproject.toml", "uv.lock"):
                    historical = subprocess.check_output(["git", "show", f"{tag}:{version_file}"], cwd=ROOT)
                    (root / version_file).write_bytes(historical)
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
            prefix = f"{'home-pi-infra' if transition else 'home-edge-infra'}-{version}"
            archive_root = root / prefix
            archive_root.mkdir()
            for path in metadata_files:
                destination = archive_root / path
                destination.parent.mkdir(parents=True, exist_ok=True)
                shutil.copy(root / path, destination)
            uv = bin_dir / "uv"
            uv.write_text(f'#!/bin/sh\nshift 3\nexec "{sys.executable}" "$@"\n')
            uv.chmod(0o755)
            env = {**os.environ, "PATH": f"{bin_dir}:{os.environ['PATH']}"}
            result = subprocess.run(["just", "release-build", tag], cwd=root, env=env,
                                    text=True, capture_output=True, check=False)
            self.assertEqual(result.returncode, 0, result.stderr)
            canonical = root / f"dist/home-edge-infra-{version}.tar.gz"
            digest = hashlib.sha256(canonical.read_bytes()).hexdigest()
            manifests = (("SHA256SUMS", canonical),)
            if transition:
                legacy = root / f"dist/home-pi-infra-{version}.tar.gz"
                self.assertEqual(legacy.read_bytes(), canonical.read_bytes())
                manifests = (("SHA256SUMS", legacy), ("SHA256SUMS.edge", canonical))
            for manifest, archive in manifests:
                self.assertEqual((root / "dist" / manifest).read_text(), f"{digest}  {archive.name}\n")
            with tarfile.open(canonical) as archive:
                for filename in (
                    "scripts/release.py", "scripts/hei-cli.sh", "scripts/hei.bash", "scripts/_hei",
                    "scripts/stage-progress.py", "scripts/hei-activation.py",
                ):
                    self.assertIn(f"{prefix}/{filename}", archive.getnames())
            result = subprocess.run(["just", "release-build", tag], cwd=root, env=env,
                                    text=True, capture_output=True, check=False)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("Release asset already exists", result.stderr)
            self.assertEqual(hashlib.sha256(canonical.read_bytes()).hexdigest(), digest)
            if transition:
                self.assertEqual(hashlib.sha256(legacy.read_bytes()).hexdigest(), digest)
            metadata = subprocess.run(
                [sys.executable, str(archive_root / "scripts/release.py"), "--tag", tag],
                cwd=archive_root, env={**env, "PROJECT_SLUG": "untrusted-override"},
                capture_output=True, text=True, check=False,
            )
            self.assertEqual(metadata.returncode, 0, metadata.stderr)
            (archive_root / "config/defaults/system.yaml").write_text("system_hostname: incompatible\n")
            metadata = subprocess.run(
                [sys.executable, str(archive_root / "scripts/release.py"), "--tag", tag],
                cwd=archive_root, env=env, capture_output=True, text=True, check=False,
            )
            self.assertNotEqual(metadata.returncode, 0)
            self.assertIn("project identity does not match", metadata.stderr)

