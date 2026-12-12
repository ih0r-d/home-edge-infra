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

    def test_snapshot_build_from_committed_merge_preserves_package_metadata(self) -> None:
        with tempfile.TemporaryDirectory(prefix="hei-snapshot-") as name:
            root = Path(name)
            (root / "scripts").mkdir()
            shutil.copy(ROOT / "scripts/release.py", root / "scripts")
            shutil.copy(ROOT / "scripts/project.sh", root / "scripts")
            shutil.copy(ROOT / "just/release.just", root / "justfile")
            package_files = ("VERSION", "pyproject.toml", "uv.lock")
            required_files = (
                "install.sh", "scripts/run-stage.sh", "scripts/hei-activation.py", "scripts/hei.sh",
                "scripts/hei-cli.sh", "scripts/stage-progress.py", "scripts/update.sh",
                "ansible/playbooks/bootstrap.yaml", "ansible/playbooks/deploy.yaml",
                "ansible/roles/base/tasks/just.yaml", "config/defaults/system.yaml", "config/config.example.yaml",
            )
            for path in (*package_files, *required_files):
                (root / path).parent.mkdir(parents=True, exist_ok=True)
                shutil.copy(ROOT / path, root / path)
            (root / ".gitignore").write_text("dist/\n")
            (root / ".gitattributes").write_text("excluded export-ignore\n")
            (root / "excluded").touch()

            env = {key: value for key, value in os.environ.items() if not key.startswith("GIT_")}

            def git(*args):
                return subprocess.check_output(
                    ["git", "-c", "user.name=Fixture", "-c", "user.email=fixture@example.invalid", *args],
                    cwd=root, env=env, text=True, stderr=subprocess.PIPE,
                ).strip()

            git("init", "--quiet")
            git("add", ".")
            git("commit", "--quiet", "-m", "Fixture")
            base = git("rev-parse", "HEAD")
            tree = git("rev-parse", "HEAD^{tree}")
            parents = [git("commit-tree", tree, "-p", base, "-m", message) for message in ("left", "right")]
            merge = git("commit-tree", tree, "-p", parents[0], "-p", parents[1], "-m", "merge")
            (root / "untracked").touch()
            bin_dir = root / "bin"
            bin_dir.mkdir()
            uv = bin_dir / "uv"
            uv.write_text(f'#!/bin/sh\nshift 4\nexec "{sys.executable}" "$@"\n')
            uv.chmod(0o755)
            env["PATH"] = f"{bin_dir}:{env['PATH']}"

            def build(*revision):
                return subprocess.run(
                    ["just", "snapshot-build", "0.2.0", *revision], cwd=root, env=env,
                    capture_output=True, text=True, check=False,
                )

            for revision in ((), (merge,)):
                result = build(*revision)
                self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            identity = f"0.2.0-snapshot.g{merge[:12]}"
            prefix = f"home-edge-infra-{identity}"
            output = root / "dist" / "snapshots" / identity
            asset = output / f"{prefix}.tar.gz"
            installer = (root / "install.sh").read_bytes()
            with tarfile.open(asset) as archive:
                for path in package_files:
                    self.assertEqual(archive.extractfile(f"{prefix}/{path}").read(), (root / path).read_bytes())
                metadata = archive.extractfile(f"{prefix}/.hei-snapshot").read().decode().splitlines()
                self.assertEqual(metadata, ["1", "0.2.0", (root / "VERSION").read_text().strip(),
                                            merge, *sorted([base, *parents])])
                self.assertNotIn(f"{prefix}/untracked", archive.getnames())
                self.assertNotIn(f"{prefix}/excluded", archive.getnames())
                self.assertEqual(archive.extractfile(f"{prefix}/install.sh").read(), installer)
            self.assertEqual((output / "install.sh").read_bytes(), installer)
            contents = asset.read_bytes()
            self.assertEqual((output / "SHA256SUMS").read_text(),
                             f"{hashlib.sha256(contents).hexdigest()}  {asset.name}\n")
            self.assertIn("already exist", build(merge).stderr)
            self.assertEqual(asset.read_bytes(), contents)
            shutil.move(output, root / "original")

            def assert_build_isolated(label, grafted_parent=None):
                with self.subTest(override=label):
                    if grafted_parent is not None:
                        self.assertEqual(git("rev-parse", f"{merge}^1"), grafted_parent)
                    rebuilt = build(merge)
                    self.assertEqual(rebuilt.returncode, 0, rebuilt.stdout + rebuilt.stderr)
                    self.assertEqual(asset.read_bytes(), contents)
                    self.assertEqual((output / "install.sh").read_bytes(), installer)
                    shutil.move(output, root / label)
                    if grafted_parent is not None:
                        parent = build(f"{merge}^1")
                        self.assertEqual(parent.returncode, 0, parent.stdout + parent.stderr)
                        parent_output = root / "dist" / "snapshots" / f"0.2.0-snapshot.g{parents[0][:12]}"
                        self.assertEqual(parent.stdout.strip(), str(parent_output.relative_to(root)))
                        shutil.move(parent_output, root / f"{label}-parent")

            unrelated = git("commit-tree", tree, "-m", "Unrelated")
            replacement_installer = b"# replacement installer\n"
            (root / "install.sh").write_bytes(replacement_installer)
            git("add", "install.sh")
            replacement_tree = git("write-tree")
            (root / "install.sh").write_bytes(installer)
            git("add", "install.sh")
            replacement = git("commit-tree", replacement_tree, "-p", unrelated, "-m", "Replacement")
            git("replace", merge, replacement)
            self.assertEqual(git("show", f"{merge}:install.sh"), replacement_installer.decode().strip())
            assert_build_isolated("replacement", unrelated)
            git("replace", "-d", merge)

            default_grafts = root / ".git/info/grafts"
            default_grafts.write_text(f"{merge} {unrelated}\n")
            assert_build_isolated("default-grafts", unrelated)
            default_grafts.unlink()

            grafts = root / "other-grafts"
            grafts.write_text(f"{merge} {base}\n")
            env["GIT_GRAFT_FILE"] = str(grafts)
            assert_build_isolated("environment-grafts", base)
            del env["GIT_GRAFT_FILE"]

            (root / ".git/info/attributes").write_text("excluded -export-ignore\n")
            attributes = root / "global-attributes"
            attributes.write_text("justfile export-ignore\n")
            git("config", "core.attributesFile", str(attributes))
            git("config", "tar.umask", "002")
            assert_build_isolated("attributes-and-config")
            self.assertEqual(git("tag"), "")
            self.assertEqual(git("rev-parse", "HEAD"), base)

            (root / ".gitattributes").write_text("excluded export-ignore\njustfile export-ignore\n")
            git("add", ".gitattributes")
            git("commit", "--quiet", "-m", "Omit required file")
            self.assertIn("snapshot archive requires a regular file: justfile", build().stderr)

            with (root / "VERSION").open("a") as version:
                version.write("\n")
            self.assertIn("clean tracked files", build(merge).stderr)
            git("add", "VERSION")
            self.assertIn("clean tracked files", build(merge).stderr)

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
                'archive) tar -cf - "${3#--prefix=}";;\n'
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
            env = {**os.environ, "PATH": f"{bin_dir}:{os.environ['PATH']}", "COPYFILE_DISABLE": "1"}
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
            checker = [sys.executable, str(root / "scripts/release.py"), "--tag", tag,
                       "--publish-assets", str(root / "dist")]
            result = subprocess.run(checker, cwd=root, capture_output=True, text=True, check=False)
            self.assertEqual(result.returncode, 0, result.stderr)
            (archive_root / ".hei-snapshot").touch()
            with tarfile.open(canonical, "w:gz") as archive:
                archive.add(archive_root, arcname=prefix)
            result = subprocess.run(checker, cwd=root, capture_output=True, text=True, check=False)
            self.assertNotEqual(result.returncode, 0)
            self.assertIn("no snapshot metadata", result.stderr)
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

