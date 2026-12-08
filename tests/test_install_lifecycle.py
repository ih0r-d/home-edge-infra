"""Isolated installer lifecycle tests with controlled host-command substitutes."""

from __future__ import annotations

import hashlib
import os
import select
import signal
import shutil
import subprocess
import sys
import tempfile
import time
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


class InstallerLifecycleTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory(prefix="hpi-install-test-")
        self.root = Path(self.temp.name).resolve()
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.logs = self.root / "var/log/home-pi-infra"
        self.logs.mkdir(parents=True, mode=0o700)
        (self.root / "run").mkdir()
        self.releases = self.root / "opt/home-pi-infra/releases"
        self.releases.mkdir(parents=True)
        self.config_root = self.root / "etc/home-pi-infra"
        self.config_root.mkdir(parents=True)
        self.config = self.root / "host.yaml"
        self.config.write_text("system_hostname: fixture-pi\nstorage_device_uuid: fixture-uuid\n")
        self.data = self.root / "ssd/srv/apps/fixture/data.txt"
        self.data.parent.mkdir(parents=True)
        self.data.write_text("persistent application data\n")
        self.release_tree = self.root / "release-tree"
        self._make_release_tree("0.1.5")
        self.archive = self.root / "fixture-release.tar.gz"
        self.archive.write_bytes(b"isolated archive payload")
        self.digest = hashlib.sha256(self.archive.read_bytes()).hexdigest()
        self._install_shims()
        self.env = {
            **os.environ,
            "PATH": f"{self.bin}:{Path(sys.executable).parent}:/usr/bin:/bin",
            "FIXTURE_ROOT": str(self.root),
            "FIXTURE_BIN": str(self.bin),
            "FIXTURE_RELEASE_TREE": str(self.release_tree),
            "FIXTURE_ARCHIVE": str(self.archive),
            "FIXTURE_DIGEST": self.digest,
            "FIXTURE_LOG": str(self.root / "commands.log"),
            "CI": "1",
            "TERM": "dumb",
        }
        self.installer = self._prepare_installer((ROOT / "install.sh").read_text(), "install.sh")

    def tearDown(self) -> None:
        self.temp.cleanup()

    def _make_release_tree(self, version: str) -> None:
        if self.release_tree.exists():
            shutil.rmtree(self.release_tree)
        (self.release_tree / "scripts").mkdir(parents=True)
        (self.release_tree / "ansible/playbooks").mkdir(parents=True)
        (self.release_tree / "VERSION").write_text(version + "\n")
        shutil.copy(ROOT / "pyproject.toml", self.release_tree / "pyproject.toml")
        shutil.copy(ROOT / "uv.lock", self.release_tree / "uv.lock")
        shutil.copy(ROOT / "scripts/release.py", self.release_tree / "scripts/release.py")
        shutil.copy(ROOT / "scripts/run-stage.sh", self.release_tree / "scripts/run-stage.sh")
        (self.release_tree / "scripts/run-stage.sh").chmod(0o755)
        (self.release_tree / "scripts/validate-config.py").write_text("raise SystemExit(0)\n")
        (self.release_tree / "ansible/playbooks/bootstrap.yaml").write_text("---\n- hosts: localhost\n")
        (self.release_tree / "ansible/playbooks/deploy.yaml").write_text("---\n- hosts: localhost\n")

    def _prepare_installer(self, source: str, name: str) -> Path:
        replacements = {
            '"/opt/home-pi-infra/releases"': f'"{self.releases}"',
            '"/opt/home-pi-infra"': f'"{self.root / "opt/home-pi-infra"}"',
            '"/opt/home-pi-infra/current"': f'"{self.root / "opt/home-pi-infra/current"}"',
            '"/etc/home-pi-infra"': f'"{self.config_root}"',
            '"/etc/home-pi-infra/config.yaml"': f'"{self.config_root / "config.yaml"}"',
            '"/run/home-pi-infra"': f'"{self.root / "run/home-pi-infra"}"',
            '"/run/home-pi-infra/tailscale.auth-key"': f'"{self.root / "run/home-pi-infra/tailscale.auth-key"}"',
            '"/run/lock/home-pi-infra-install.lock"': f'"{self.root / "run/home-pi-infra-install.lock"}"',
            '[[ "$EUID" -eq 0 ]] || fail "run the installer through sudo as root"': ': # isolated test fixture',
            '[[ -r /etc/os-release ]]': f'[[ -r "{self.root / "os-release"}" ]]',
            '. /etc/os-release': f'. "{self.root / "os-release"}"',
            'export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"': f'export PATH="{self.bin}:{Path(sys.executable).parent}:/usr/bin:/bin"',
            '/usr/local/bin/just': str(self.bin / "just"),
            '/var/log/home-pi-infra': str(self.logs),
            'ensure_root_directory /opt': f'ensure_root_directory "{self.root / "opt"}"',
            'ensure_root_directory /etc': f'ensure_root_directory "{self.root / "etc"}"',
        }
        for old, new in replacements.items():
            source = source.replace(old, new)
        path = self.root / name
        path.write_text(source)
        path.chmod(0o755)
        return path

    def _script(self, name: str, body: str) -> None:
        path = self.bin / name
        path.write_text("#!/usr/bin/env python3\n" + body)
        path.chmod(0o755)

    def _install_shims(self) -> None:
        (self.root / "os-release").write_text('ID=ubuntu\nVERSION_ID="24.04"\n')
        self._script("dpkg", "import sys\nprint('arm64')\n")
        self._script("uname", "print('aarch64')\n")
        self._script(
            "flock",
            "import sys\nraise SystemExit(0)\n",
        )
        self._script(
            "apt-get",
            "import os,sys\n"
            "with open(os.environ['FIXTURE_LOG'],'a') as f: f.write('apt-get '+' '.join(sys.argv[1:])+'\\n')\n"
            "print('apt-get '+' '.join(sys.argv[1:]), flush=True)\n"
            "if os.environ.get('FIXTURE_WARNING'): print('WARNING: fixture package warning',flush=True)\n"
            "raise SystemExit(int(os.environ.get('FIXTURE_FAIL_APT','0')))\n",
        )
        self._script(
            "uv",
            "import os,sys,time\n"
            "args=sys.argv[1:]\n"
            "if args == ['--version']: print('uv 0.11.6'); raise SystemExit(0)\n"
            "with open(os.environ['FIXTURE_LOG'],'a') as f: f.write('uv '+' '.join(args)+'\\n')\n"
            "if '--disabled-optional' in args: raise SystemExit(0)\n"
            "if 'ansible-playbook' in args:\n"
            " playbook=args[args.index('ansible-playbook')+1]\n"
            " if os.environ.get('FIXTURE_DELAY_STAGE') == playbook: time.sleep(15)\n"
            " key='FIXTURE_FAIL_BOOTSTRAP' if 'bootstrap.yaml' in playbook else 'FIXTURE_FAIL_READINESS'\n"
            " if os.environ.get('FIXTURE_UNCHANGED'):\n"
            "  print('ok: [fixture-pi]', flush=True); print('Changed: 0  Warnings: 0  Failed: 0', flush=True)\n"
            " else:\n"
            "  print('changed: [fixture-pi]', flush=True); print('Changed: 1  Warnings: 0  Failed: 0', flush=True)\n"
            " raise SystemExit(int(os.environ.get(key,'0')))\n"
            "raise SystemExit(0)\n",
        )
        self._script(
            "just",
            "import os,sys\n"
            "if sys.argv[1:] == ['--version']: print('just 1.59.0'); raise SystemExit(0)\n"
            "with open(os.environ['FIXTURE_LOG'],'a') as f: f.write('just '+' '.join(sys.argv[1:])+'\\n')\n"
            "raise SystemExit(int(os.environ.get('FIXTURE_FAIL_DEPENDENCIES','0')))\n",
        )
        self._script(
            "curl",
            "import os,shutil,sys\n"
            "args=sys.argv[1:]\n"
            "url=next((x for x in args if x.startswith('http')), '')\n"
            "if '--output' in args:\n"
            " target=args[args.index('--output')+1]\n"
            " if url.endswith('SHA256SUMS'):\n"
            "  digest='0'*64 if os.environ.get('FIXTURE_BAD_SUM') else os.environ['FIXTURE_DIGEST']\n"
            "  open(target,'w').write(digest+'  home-pi-infra-0.1.5.tar.gz\\n')\n"
            " else: shutil.copyfile(os.environ['FIXTURE_ARCHIVE'],target)\n"
            "else: sys.stdout.write('exit 0\\n')\n",
        )
        self._script(
            "sha256sum",
            "import hashlib,os,sys\n"
            "manifest=sys.argv[-1]\n"
            "entry=open(manifest).read().split()\n"
            "path=os.path.join(os.path.dirname(manifest),entry[-1])\n"
            "actual=hashlib.sha256(open(path,'rb').read()).hexdigest()\n"
            "if actual != entry[0]: print(path+': FAILED'); raise SystemExit(1)\n"
            "print(path+': OK')\n",
        )
        self._script(
            "tar",
            "import os,shutil,sys\n"
            "args=sys.argv[1:]\n"
            "tree=os.environ['FIXTURE_RELEASE_TREE']\n"
            "root='home-pi-infra-0.1.5'\n"
            "paths=[root+'/']+[root+'/'+str(p.relative_to(tree)) for p in sorted(__import__('pathlib').Path(tree).rglob('*'))]\n"
            "if '-tzf' in args: print('\\n'.join(paths)); raise SystemExit(0)\n"
            "if '-tvzf' in args:\n"
            " for p in paths: print(('drwxr-xr-x' if p.endswith('/') else '-rw-r--r--')+' user/group 0 2026-01-01 00:00 '+p)\n"
            " raise SystemExit(0)\n"
            "if '-xzf' in args:\n"
            " dest=args[args.index('-C')+1]\n"
            " shutil.copytree(tree,dest,dirs_exist_ok=True); raise SystemExit(0)\n"
            "raise SystemExit(2)\n",
        )
        self._script(
            "stat",
            "import os,stat,sys\n"
            "fmt=sys.argv[sys.argv.index('-c')+1]; path=sys.argv[-1]\n"
            "st=os.stat(path,follow_symlinks=False)\n"
            "print('0' if fmt=='%u' else format(stat.S_IMODE(st.st_mode),'o'))\n",
        )
        self._script(
            "install",
            "import os,shutil,sys\n"
            "args=sys.argv[1:]; directory='-d' in args; mode=None; paths=[]; i=0\n"
            "while i<len(args):\n"
            " x=args[i]\n"
            " if x in ('-o','-g','-m'): \n"
            "  if x=='-m': mode=args[i+1]\n"
            "  i+=2; continue\n"
            " if x=='-d': i+=1; continue\n"
            " if x=='--': i+=1; continue\n"
            " paths.append(x); i+=1\n"
            "if directory:\n"
            " for p in paths: os.makedirs(p,exist_ok=True); os.chmod(p,int(mode or '755',8))\n"
            "else:\n"
            " src,dst=paths[-2:]; os.makedirs(os.path.dirname(dst),exist_ok=True)\n"
            " if src=='/dev/null': open(dst,'ab').close()\n"
            " else: shutil.copyfile(src,dst)\n"
            " os.chmod(dst,int(mode or '644',8))\n",
        )
        self._script(
            "mv",
            "import os,sys\n"
            "args=[x for x in sys.argv[1:] if x not in ('-T','-f','--')]\n"
            "os.replace(args[-2],args[-1])\n",
        )
        self._script(
            "chmod",
            "import os,sys\n"
            "args=[x for x in sys.argv[1:] if x!='--']; mode=int(args[0],8)\n"
            "for path in args[1:]: os.chmod(path,mode)\n",
        )

    def _run(self, script: Path, *args: str, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
        return subprocess.run(
            ["bash", str(script), *args],
            env={**self.env, **(env or {})},
            text=True,
            capture_output=True,
            timeout=30,
            check=False,
        )

    def _seed_active_release(self, version: str = "0.1.4") -> Path:
        release = self.releases / version
        release.mkdir(parents=True, exist_ok=True)
        (release / "VERSION").write_text(version + "\n")
        (release / ".release.sha256").write_text("a" * 64 + "\n")
        (release / "scripts").mkdir(exist_ok=True)
        (release / "ansible").mkdir(exist_ok=True)
        self._make_release_tree(version)
        shutil.copytree(self.release_tree, release, dirs_exist_ok=True)
        (release / "VERSION").write_text(version + "\n")
        (release / ".release.sha256").write_text("a" * 64 + "\n")
        active = self.root / "opt/home-pi-infra/current"
        active.parent.mkdir(parents=True, exist_ok=True)
        active.symlink_to(release)
        self._make_release_tree("0.1.5")
        return release

    def _assert_pointer(self, version: str) -> None:
        self.assertEqual((self.root / "opt/home-pi-infra/current").resolve().name, version)

    def test_fresh_install_preserves_data_and_creates_protected_log(self) -> None:
        result = self._run(self.installer, "--version", "0.1.5", "--config", str(self.config))
        self.assertEqual(result.returncode, 0, result.stderr)
        self._assert_pointer("0.1.5")
        self.assertEqual(self.data.read_text(), "persistent application data\n")
        installed_config = self.config_root / "config.yaml"
        self.assertEqual(installed_config.read_text(), self.config.read_text())
        log = next(self.logs.glob("install-*.log"))
        self.assertEqual(log.stat().st_mode & 0o777, 0o600)
        self.assertIn("Bootstrap completed", result.stdout)
        self.assertIn("Readiness completed", result.stdout)
        self.assertIn("Activation completed", result.stdout)
        self.assertEqual(result.stdout.count("Log: "), 1)
        self.assertEqual(result.stdout.count("Install v0.1.5 completed"), 1)

    def test_update_from_v014_tag_uses_legacy_lifecycle_and_activates_target(self) -> None:
        old_release = self._seed_active_release()
        old_installer_source = subprocess.check_output(["git", "show", "v0.1.4:install.sh"], cwd=ROOT, text=True)
        old_updater_source = subprocess.check_output(["git", "show", "v0.1.4:scripts/update.sh"], cwd=ROOT, text=True)
        old_installer = self._prepare_installer(old_installer_source, "legacy-install.sh")
        # The real v0.1.4 updater resolves install.sh beside itself; stage both historical files there.
        legacy = old_release / "scripts"
        (legacy / "update.sh").write_text(old_updater_source.replace(
            '[[ "$EUID" -eq 0 ]] || fail "run through the Just recipe with sudo"',
            ": # isolated test fixture",
        ).replace('/etc/home-pi-infra/config.yaml', str(self.config_root / "config.yaml")))
        (legacy / "update.sh").chmod(0o755)
        (old_release / "install.sh").write_text(old_installer.read_text())
        (old_release / "install.sh").chmod(0o755)
        (self.config_root / "config.yaml").write_text(self.config.read_text())
        result = self._run(legacy / "update.sh", "update", "0.1.5")
        self.assertEqual(result.returncode, 0, result.stderr)
        self._assert_pointer("0.1.5")
        self.assertEqual(self.data.read_text(), "persistent application data\n")
        self.assertIn("Home Pi Infra updated to 0.1.5", result.stdout)

    def test_repeat_update_keeps_existing_configuration_and_data(self) -> None:
        active = self._seed_active_release("0.1.5")
        (self.config_root / "config.yaml").write_text(self.config.read_text())
        (active / ".release.sha256").write_text(self.digest + "\n")
        for _ in range(2):
            result = self._run(self.installer, "--version", "0.1.5", "--config", str(self.config),
                               "--lifecycle-operation", "update", env={"FIXTURE_UNCHANGED": "1"})
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("Changed: 0  Warnings: 0  Failed: 0", result.stdout)
            self.assertNotIn("changed: [fixture-pi]", result.stdout)
        self._assert_pointer("0.1.5")
        self.assertEqual((self.config_root / "config.yaml").read_text(), self.config.read_text())
        self.assertEqual(self.data.read_text(), "persistent application data\n")

    def test_rollback_reuses_installed_release(self) -> None:
        active = self._seed_active_release("0.1.5")
        self._make_release_tree("0.1.4")
        previous = self.releases / "0.1.4"
        shutil.copytree(self.release_tree, previous, dirs_exist_ok=True)
        (previous / "VERSION").write_text("0.1.4\n")
        (previous / ".release.sha256").write_text("b" * 64 + "\n")
        (self.config_root / "config.yaml").write_text(self.config.read_text())
        result = self._run(self.installer, "--version", "0.1.4", "--config", str(self.config_root / "config.yaml"),
                           "--lifecycle-operation", "rollback", "--reuse-installed-release")
        self.assertEqual(result.returncode, 0, result.stderr)
        self._assert_pointer("0.1.4")
        self.assertTrue(active.exists())
        self.assertEqual(self.data.read_text(), "persistent application data\n")

    def test_failed_release_verification_preserves_pointer_and_configuration(self) -> None:
        self._seed_active_release()
        (self.config_root / "config.yaml").write_text(self.config.read_text())
        result = self._run(self.installer, "--version", "0.1.5", "--config", str(self.config), env={"FIXTURE_BAD_SUM": "1"})
        self.assertNotEqual(result.returncode, 0)
        self._assert_pointer("0.1.4")
        self.assertEqual((self.config_root / "config.yaml").read_text(), self.config.read_text())
        self.assertEqual(self.data.read_text(), "persistent application data\n")

    def test_dependency_bootstrap_and_readiness_failures_preserve_active_pointer(self) -> None:
        for failure, code in (("FIXTURE_FAIL_DEPENDENCIES", "31"), ("FIXTURE_FAIL_BOOTSTRAP", "32"),
                              ("FIXTURE_FAIL_READINESS", "33")):
            with self.subTest(failure=failure):
                current = self.root / "opt/home-pi-infra/current"
                current.unlink(missing_ok=True)
                shutil.rmtree(self.releases / "0.1.4", ignore_errors=True)
                shutil.rmtree(self.releases / "0.1.5", ignore_errors=True)
                self._seed_active_release()
                (self.config_root / "config.yaml").write_text(self.config.read_text())
                result = self._run(self.installer, "--version", "0.1.5", "--config", str(self.config),
                                   env={failure: code})
                self.assertEqual(result.returncode, int(code), result.stderr)
                self._assert_pointer("0.1.4")
                self.assertEqual((self.config_root / "config.yaml").read_text(), self.config.read_text())
                self.assertEqual(self.data.read_text(), "persistent application data\n")
                if failure == "FIXTURE_FAIL_DEPENDENCIES":
                    self.assertTrue((self.releases / "0.1.5/.release.sha256").is_file())
                    retry = self._run(self.installer, "--version", "0.1.5", "--config", str(self.config))
                    self.assertEqual(retry.returncode, 0, retry.stderr)
                    self._assert_pointer("0.1.5")
                    self.assertEqual(self.data.read_text(), "persistent application data\n")
                shutil.rmtree(self.releases / "0.1.5", ignore_errors=True)

    def test_verbose_output_is_forwarded_and_logs_remain_protected(self) -> None:
        result = self._run(self.installer, "--version", "0.1.5", "--config", str(self.config), "--verbose")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("apt-get update", result.stdout)
        self.assertIn("changed: [fixture-pi]", result.stdout)
        self.assertEqual(next(self.logs.glob("install-*.log")).stat().st_mode & 0o777, 0o600)

    def test_default_mode_forwards_warnings_and_keeps_diagnostics_in_log(self) -> None:
        result = self._run(self.installer, "--version", "0.1.5", "--config", str(self.config),
                           env={"FIXTURE_WARNING": "1"})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("WARNING: fixture package warning", result.stderr)
        self.assertIn("WARNING: fixture package warning", next(self.logs.glob("install-*.log")).read_text())

    def test_failed_bootstrap_cleans_staging_files_and_key_material(self) -> None:
        key = self.root / "tailscale.auth-key"
        key.write_text("fixture-private-auth-key\n")
        (self.root / "run/home-pi-infra").mkdir(parents=True, mode=0o700)
        result = self._run(self.installer, "--version", "0.1.5", "--config", str(self.config),
                           "--tailscale-auth-key-file", str(key), env={"FIXTURE_FAIL_BOOTSTRAP": "34"})
        self.assertEqual(result.returncode, 34)
        self.assertFalse((self.root / "run/home-pi-infra/tailscale.auth-key").exists())
        self.assertFalse(any(self.releases.glob(".staging-*")))
        self.assertNotIn("fixture-private-auth-key", "\n".join(p.read_text(errors="ignore") for p in self.logs.glob("*.log")))

    def test_signal_during_bootstrap_stops_runner_and_preserves_active_release(self) -> None:
        self._seed_active_release()
        command = ["bash", str(self.installer), "--version", "0.1.5", "--config", str(self.config)]
        process = subprocess.Popen(
            command,
            env={**self.env, "FIXTURE_DELAY_STAGE": "playbooks/bootstrap.yaml"},
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
        )
        output = b""
        deadline = time.monotonic() + 20
        while b"Bootstrap running" not in output and time.monotonic() < deadline:
            ready, _, _ = select.select([process.stdout], [], [], 0.2)
            if ready:
                output += os.read(process.stdout.fileno(), 4096)
        self.assertIn(b"Bootstrap running", output)
        process.send_signal(signal.SIGTERM)
        process.wait(timeout=10)
        output += process.stdout.read()
        process.stdout.close()
        self.assertEqual(process.returncode, 143, output.decode(errors="replace"))
        self._assert_pointer("0.1.4")
        self.assertFalse(any(self.releases.glob(".staging-*")))


if __name__ == "__main__":
    unittest.main()
