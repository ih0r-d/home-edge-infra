"""Isolated installer lifecycle tests with controlled host-command substitutes."""

from __future__ import annotations

import fcntl
import hashlib
import os
import re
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
        self.temp = tempfile.TemporaryDirectory(prefix="hei-install-test-")
        self.root = Path(self.temp.name).resolve()
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.logs = self.root / "var/log/home-edge-infra"
        self.logs.mkdir(parents=True, mode=0o700)
        self.legacy_logs = self.root / "var/log/home-pi-infra"
        self.legacy_install = self.root / "opt/home-pi-infra"
        self.legacy_config = self.root / "etc/home-pi-infra"
        (self.root / "run/lock").mkdir(parents=True)
        self.releases = self.root / "opt/home-edge-infra/releases"
        self.releases.mkdir(parents=True)
        self.config_root = self.root / "etc/home-edge-infra"
        self.config_root.mkdir(parents=True)
        self.config = self.root / "host.yaml"
        self.config.write_text("system_hostname: fixture-pi\nstorage_device_uuid: fixture-uuid\n")
        self.data = self.root / "ssd/srv/apps/fixture/data.txt"
        self.data.parent.mkdir(parents=True)
        self.data.write_text("persistent application data\n")
        self.release_tree = self.root / "release-tree"
        self._make_release_tree("0.1.6")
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
            "TMPDIR": str(self.root),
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
        for name in ("scripts/hei.sh", "ansible/roles/base/tasks/just.yaml",
                     "config/defaults/system.yaml", "config/config.example.yaml"):
            destination = self.release_tree / name
            destination.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy(ROOT / name, destination)
        (self.release_tree / "scripts/project.sh").write_text(
            self._fake_host_paths((ROOT / "scripts/project.sh").read_text()),
        )
        stage_runner = ROOT / "scripts/run-stage.sh"
        (self.release_tree / "scripts/run-stage.sh").write_text(self._fake_host_paths(stage_runner.read_text()))
        (self.release_tree / "ansible/callback_plugins").mkdir()
        shutil.copy(ROOT / "ansible/callback_plugins/home_edge_infra_compact.py", self.release_tree / "ansible/callback_plugins")
        shutil.copy(ROOT / "justfile", self.release_tree)
        shutil.copytree(ROOT / "just", self.release_tree / "just")
        just_recipe = self.release_tree / "just/infrastructure.just"
        just_recipe.write_text(self._fake_host_paths(just_recipe.read_text()))
        (self.release_tree / "scripts/update.sh").write_text(
            self._fake_host_paths((ROOT / "scripts/update.sh").read_text()),
        )
        (self.release_tree / "install.sh").write_text(self._fake_host_paths((ROOT / "install.sh").read_text()))
        (self.release_tree / "scripts/run-stage.sh").chmod(0o755)
        (self.release_tree / "scripts/validate-config.py").write_text(
            "import sys\nif '--host-config' in sys.argv: print('present')\n",
        )
        doctor = self.release_tree / "scripts/doctor.sh"
        doctor.write_text(self._fake_host_paths((ROOT / "scripts/doctor.sh").read_text()))
        (self.release_tree / "ansible/playbooks/bootstrap.yaml").write_text("---\n- hosts: localhost\n")
        (self.release_tree / "ansible/playbooks/deploy.yaml").write_text("---\n- hosts: localhost\n")

    def _fake_host_paths(self, source: str, *, previous: bool = False) -> str:
        paths = [
            "/opt/home-pi-infra", "/etc/home-pi-infra", "/run/home-pi-infra",
            "/var/log/home-pi-infra", "/run/lock/home-pi-infra-install.lock",
            "/opt/home-edge-infra", "/etc/home-edge-infra", "/run/home-edge-infra",
            "/var/log/home-edge-infra", "/run/lock/home-edge-infra-install.lock",
        ]
        replacements = {}
        for original in paths:
            destination = self.root / original.lstrip("/")
            if previous and "home-pi-infra" in original:
                # The v0.1.4 compatibility test uses the isolated canonical layout.
                destination = self.root / original.lstrip("/").replace("home-pi-infra", "home-edge-infra")
            replacements[original] = str(destination)
        source = re.sub("|".join(map(re.escape, paths)), lambda match: replacements[match[0]], source)
        for path in ("/opt/$PROJECT_SLUG", "/etc/$PROJECT_SLUG", "/run/$PROJECT_SLUG",
                     "/run/lock/$PROJECT_SLUG-install.lock", "/var/log/$PROJECT_SLUG"):
            source = source.replace(path, str(self.root / path.lstrip("/")))
        source = source.replace('[[ "$EUID" -eq 0 ]] || fail "run the installer through sudo as root"', ":")
        source = source.replace('[[ "$EUID" -eq 0 ]] || fail "run through the Just recipe with sudo"', ":")
        inherited_lock = self.root / "run/lock/home-pi-infra-install.lock"
        source = source.replace(
            f'[[ "$EUID" == 0 && /proc/$$/fd/9 -ef {inherited_lock} \\',
            "python3 -c 'import os,sys; raise SystemExit(not os.path.samestat(os.fstat(9), os.stat(sys.argv[1])))'"
            f' "{inherited_lock}" && [[ -n "$project_root" \\',
        )
        source = source.replace('"/etc/os-release"', f'"{self.root / "os-release"}"')
        source = source.replace(". /etc/os-release", f'. "{self.root / "os-release"}"')
        source = source.replace("-r /etc/os-release", f'-r "{self.root / "os-release"}"')
        source = source.replace('export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"',
                                f'export PATH="{self.bin}:{Path(sys.executable).parent}:/usr/bin:/bin"')
        source = source.replace("/usr/local/bin/just", str(self.bin / "just"))
        source = source.replace("ensure_root_directory /opt", f'ensure_root_directory "{self.root / "opt"}"')
        source = source.replace("ensure_root_directory /etc", f'ensure_root_directory "{self.root / "etc"}"')
        source = source.replace("in /opt /etc ", f'in "{self.root / "opt"}" "{self.root / "etc"}" ')
        return source

    def _prepare_installer(self, source: str, name: str, *, previous: bool = False) -> Path:
        path = self.root / name
        path.write_text(self._fake_host_paths(source, previous=previous))
        path.chmod(0o755)
        return path

    def _script(self, name: str, body: str) -> None:
        path = self.bin / name
        path.write_text("#!/usr/bin/env python3\n" + body)
        path.chmod(0o755)

    def _install_shims(self) -> None:
        (self.root / "os-release").write_text('ID=ubuntu\nVERSION_ID="24.04"\n')
        sudo = self.bin / "sudo"
        sudo.write_text('#!/bin/sh\nexec "$@"\n')
        sudo.chmod(0o755)
        self._script("dpkg", "import sys\nprint('arm64')\n")
        self._script("uname", "import sys\nprint('Linux' if '-s' in sys.argv else 'aarch64')\n")
        self._script(
            "flock",
            "import fcntl,sys\n"
            "try: fcntl.flock(int(sys.argv[-1]), fcntl.LOCK_EX|fcntl.LOCK_NB)\n"
            "except BlockingIOError: raise SystemExit(1)\n",
        )
        self._script("dpkg-query", "import sys\nraise SystemExit(1)\n")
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
            " if os.environ.get('FIXTURE_DELAY_STAGE') == playbook: print('[WARN] Fixture stage ready', flush=True); time.sleep(90)\n"
            " key='FIXTURE_FAIL_BOOTSTRAP' if 'bootstrap.yaml' in playbook else 'FIXTURE_FAIL_READINESS'\n"
            " if os.environ.get('FIXTURE_UNCHANGED'):\n"
            "  print('Changed: 0 | Warnings: 0 | Failed: 0', flush=True)\n"
            " else:\n"
            "  print('[CHANGED] fixture-pi', flush=True); print('Changed: 1 | Warnings: 0 | Failed: 0', flush=True)\n"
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
            "with open(os.environ['FIXTURE_LOG'],'a') as f: f.write('curl '+url+'\\n')\n"
            "if '--output' in args:\n"
            " target=args[args.index('--output')+1]\n"
            " if 'SHA256SUMS' in url:\n"
            "  digest='0'*64 if os.environ.get('FIXTURE_BAD_SUM') else os.environ['FIXTURE_DIGEST']\n"
            "  prefix='home-edge-infra' if url.endswith('.edge') else 'home-pi-infra'\n  open(target,'w').write(digest+'  '+prefix+'-'+os.environ.get('FIXTURE_TARGET_VERSION','0.1.6')+'.tar.gz\\n')\n"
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
            "root='home-pi-infra-'+os.environ.get('FIXTURE_TARGET_VERSION','0.1.6')\n"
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
            "ln",
            "import os,sys\n"
            "args=[x for x in sys.argv[1:] if x not in ('-s','-sT','-T','--')]\n"
            "link=os.symlink if '-s' in sys.argv or '-sT' in sys.argv else os.link\n"
            "link(args[-2],args[-1])\n",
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
        active = self.root / "opt/home-edge-infra/current"
        active.parent.mkdir(parents=True, exist_ok=True)
        active.symlink_to(release)
        self._make_release_tree("0.1.6")
        return release

    def _assert_pointer(self, version: str) -> None:
        self.assertEqual((self.root / "opt/home-edge-infra/current").resolve().name, version)

    def test_fresh_install_preserves_data_and_creates_protected_log(self) -> None:
        result = self._run(self.installer, "--version", "0.1.6", "--config", str(self.config))
        self.assertEqual(result.returncode, 0, result.stderr)
        self._assert_pointer("0.1.6")
        self.assertEqual(self.data.read_text(), "persistent application data\n")
        installed_config = self.config_root / "config.yaml"
        self.assertEqual(installed_config.read_text(), self.config.read_text())
        log = next(self.logs.glob("install-*.log"))
        self.assertEqual(log.stat().st_mode & 0o777, 0o600)
        self.assertIn("[OK] Bootstrap", result.stdout)
        self.assertIn("[OK] Readiness", result.stdout)
        self.assertIn("[OK] Activation", result.stdout)
        self.assertEqual(result.stdout.count("Log: "), 1)
        self.assertEqual(result.stdout.count("Install v0.1.6 successful"), 1)

    def test_update_from_v014_tag_uses_legacy_lifecycle_and_activates_target(self) -> None:
        old_release = self._seed_active_release()
        old_installer_source = subprocess.check_output(["git", "show", "v0.1.4:install.sh"], cwd=ROOT, text=True)
        old_updater_source = subprocess.check_output(["git", "show", "v0.1.4:scripts/update.sh"], cwd=ROOT, text=True)
        old_installer = self._prepare_installer(old_installer_source, "legacy-install.sh", previous=True)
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
        self._make_release_tree("0.1.5")
        for filename in ("pyproject.toml", "uv.lock", "scripts/release.py"):
            data = subprocess.check_output(["git", "show", f"v0.1.5:{filename}"], cwd=ROOT)
            (self.release_tree / filename).write_bytes(data)
        result = self._run(legacy / "update.sh", "update", "0.1.5", env={"FIXTURE_TARGET_VERSION": "0.1.5"})
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self._assert_pointer("0.1.5")
        self.assertEqual(self.data.read_text(), "persistent application data\n")
        self.assertIn("Home Pi Infra updated to 0.1.5", result.stdout)

    def _prepare_v015(self) -> Path:
        self.legacy_config.mkdir()
        legacy_data = self.legacy_config / "config.yaml"
        legacy_data.write_text(self.config.read_text())
        legacy_data.chmod(0o600)
        backup = self.legacy_config / "backup"
        backup.mkdir(mode=0o700)
        (backup / "repository.password").write_text("fixture-password\n")
        old = self.legacy_install / "releases/0.1.5"
        (old / "scripts").mkdir(parents=True)
        (old / "ansible").mkdir()
        (old / "VERSION").write_text("0.1.5\n")
        (old / ".release.sha256").write_text("a" * 64 + "\n")
        for filename in ["install.sh", "scripts/update.sh", "scripts/run-stage.sh"]:
            original = subprocess.check_output(["git", "show", f"v0.1.5:{filename}"], cwd=ROOT, text=True)
            target = old / filename
            target.write_text(self._fake_host_paths(original))
            target.chmod(0o755)
        (self.legacy_install / "current").symlink_to(old)
        self.releases.rmdir()
        self.releases.parent.rmdir()
        self.config_root.rmdir()
        return old

    def test_tagged_v015_migration_legacy_rollback_and_reupgrade(self) -> None:
        old = self._prepare_v015()
        config = self.legacy_config / "config.yaml"
        identity = config.stat().st_ino
        commands = self.root / "commands.log"
        failure = self._run(old / "scripts/update.sh", "update", "0.1.6", env={"FIXTURE_FAIL_READINESS": "41"})
        self.assertEqual(failure.returncode, 41, failure.stdout + failure.stderr)
        self.assertEqual((self.legacy_install / "current").resolve(), old)
        self.assertEqual(config.stat().st_ino, identity)
        canonical_pointer = self.releases.parent / "current"
        canonical_inode = canonical_pointer.lstat().st_ino
        legacy_lock = self.root / "run/lock/home-pi-infra-install.lock"
        lock_inode = legacy_lock.stat().st_ino
        result = self._run(old / "scripts/update.sh", "update", "0.1.6")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self._assert_pointer("0.1.6")
        self.assertTrue(self.config_root.is_symlink())
        self.assertEqual((self.config_root / "config.yaml").stat().st_ino, identity)
        self.assertEqual(config.stat().st_mode & 0o777, 0o600)
        self.assertIn("hei-activate", commands.read_text())
        self.assertIn("ih0r-d/home-pi-infra/releases/download/v0.1.6/home-pi-infra-0.1.6.tar.gz", commands.read_text())
        self.assertTrue(list(self.logs.glob("migration-*.log")))
        self.assertEqual((self.config_root / "backup/repository.password").read_text(), "fixture-password\n")
        self.assertEqual(self.data.read_text(), "persistent application data\n")
        # The new installer must run the old playbook but leave its release and
        # single active pointer readable by the original launcher and installer.
        active = self.releases / "0.1.6"
        launcher = (ROOT / "scripts/hei.sh").read_text().replace("/usr/local/bin/just", str(Path(shutil.which("just")).resolve()))
        hei = self._prepare_installer(launcher, "hei")
        result = self._run(hei, "update", "0.1.6", "verbose=true")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("ih0r-d/home-edge-infra/releases/download/v0.1.6/SHA256SUMS.edge", commands.read_text())
        self.assertTrue(active.is_dir())
        result = self._run(hei, "rollback", "0.1.5")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self._assert_pointer("0.1.5")
        result = self._run(old / "scripts/update.sh", "update", "0.1.6")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self._assert_pointer("0.1.6")
        self.assertEqual(config.stat().st_ino, identity)
        self.assertEqual(canonical_pointer.readlink(), self.legacy_install / "current")
        self.assertEqual(canonical_pointer.lstat().st_ino, canonical_inode)
        self.assertEqual(legacy_lock.stat().st_ino, lock_inode)
        self.assertFalse((self.root / "run/lock/home-edge-infra-install.lock").exists())

    def test_tagged_v015_migration_can_retry_after_interruption(self) -> None:
        old = self._prepare_v015()
        proc = subprocess.Popen(
            ["bash", str(old / "scripts/update.sh"), "update", "0.1.6"],
            env={**self.env, "FIXTURE_DELAY_STAGE": "playbooks/bootstrap.yaml"},
            stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
        )
        output = b""
        try:
            deadline = time.monotonic() + 20
            while b"Fixture stage ready" not in output and proc.poll() is None and time.monotonic() < deadline:
                if select.select([proc.stdout], [], [], 0.1)[0]:
                    output += os.read(proc.stdout.fileno(), 4096)
            self.assertIn(b"Fixture stage ready", output)
            proc.send_signal(signal.SIGTERM)
            remaining, _ = proc.communicate(timeout=8)
            self.assertEqual(proc.returncode, 143, (output + remaining).decode())
            self.assertEqual((self.legacy_install / "current").resolve(), old)
            self.assertEqual(list(self.root.glob("hei-stage.*")), [])
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.communicate()
            proc.stdout.close()
        result = self._run(old / "scripts/update.sh", "update", "0.1.6")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self._assert_pointer("0.1.6")

    def test_tagged_v015_migration_refuses_conflict_and_uses_same_lock(self) -> None:
        old = self._prepare_v015()
        self.config_root.mkdir()
        unrelated = self.config_root / "untouched"
        unrelated.touch()
        result = self._run(old / "scripts/update.sh", "update", "0.1.6")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("canonical destination is already in use", result.stderr)
        self.assertTrue(unrelated.exists())
        self.assertEqual((self.legacy_install / "current").resolve(), old)
        with (self.root / "run/lock/home-pi-infra-install.lock").open("w") as held:
            fcntl.flock(held, fcntl.LOCK_EX | fcntl.LOCK_NB)
            result = self._run(old / "scripts/update.sh", "update", "0.1.6")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("another Home Pi Infra installation is running", result.stderr)
        self.assertEqual((self.legacy_install / "current").resolve(), old)

    def test_repeat_update_keeps_existing_configuration_and_data(self) -> None:
        active = self._seed_active_release("0.1.6")
        (self.config_root / "config.yaml").write_text(self.config.read_text())
        (active / ".release.sha256").write_text(self.digest + "\n")
        for _ in range(2):
            result = self._run(self.installer, "--version", "0.1.6", "--config", str(self.config),
                               "--lifecycle-operation", "update", env={"FIXTURE_UNCHANGED": "1"})
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn("Changed: 0 | Warnings: 0 | Failed: 0", result.stdout)
            self.assertNotIn("[CHANGED] fixture-pi", result.stdout)
        self._assert_pointer("0.1.6")
        self.assertEqual((self.config_root / "config.yaml").read_text(), self.config.read_text())
        self.assertEqual(self.data.read_text(), "persistent application data\n")

    def test_rollback_reuses_installed_release(self) -> None:
        active = self._seed_active_release("0.1.6")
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
        result = self._run(self.installer, "--version", "0.1.6", "--config", str(self.config), env={"FIXTURE_BAD_SUM": "1"})
        self.assertNotEqual(result.returncode, 0)
        self._assert_pointer("0.1.4")
        self.assertEqual((self.config_root / "config.yaml").read_text(), self.config.read_text())
        self.assertEqual(self.data.read_text(), "persistent application data\n")

    def test_dependency_bootstrap_and_readiness_failures_preserve_active_pointer(self) -> None:
        for failure, code in (("FIXTURE_FAIL_DEPENDENCIES", "31"), ("FIXTURE_FAIL_BOOTSTRAP", "32"),
                              ("FIXTURE_FAIL_READINESS", "33")):
            with self.subTest(failure=failure):
                current = self.root / "opt/home-edge-infra/current"
                current.unlink(missing_ok=True)
                shutil.rmtree(self.releases / "0.1.4", ignore_errors=True)
                shutil.rmtree(self.releases / "0.1.6", ignore_errors=True)
                self._seed_active_release()
                (self.config_root / "config.yaml").write_text(self.config.read_text())
                result = self._run(self.installer, "--version", "0.1.6", "--config", str(self.config),
                                   env={failure: code})
                self.assertEqual(result.returncode, int(code), result.stderr)
                self._assert_pointer("0.1.4")
                self.assertEqual((self.config_root / "config.yaml").read_text(), self.config.read_text())
                self.assertEqual(self.data.read_text(), "persistent application data\n")
                if failure == "FIXTURE_FAIL_DEPENDENCIES":
                    self.assertTrue((self.releases / "0.1.6/.release.sha256").is_file())
                    retry = self._run(self.installer, "--version", "0.1.6", "--config", str(self.config))
                    self.assertEqual(retry.returncode, 0, retry.stderr)
                    self._assert_pointer("0.1.6")
                    self.assertEqual(self.data.read_text(), "persistent application data\n")
                shutil.rmtree(self.releases / "0.1.6", ignore_errors=True)

    def test_lock_rejects_unsafe_files_and_preserves_a_busy_inode(self) -> None:
        lock = self.root / "run/lock/home-edge-infra-install.lock"
        args = ("--version", "0.1.6", "--config", str(self.config))
        lock.write_text("original lock contents")
        lock.chmod(0o600)
        original_inode = lock.stat().st_ino
        with lock.open("rb") as held:
            fcntl.flock(held, fcntl.LOCK_EX | fcntl.LOCK_NB)
            busy = self._run(self.installer, *args)
        self.assertNotEqual(busy.returncode, 0)
        self.assertIn("another Home Edge Infra lifecycle operation is running", busy.stderr)
        self.assertEqual(lock.read_text(), "original lock contents")
        self.assertEqual(lock.stat().st_ino, original_inode)
        lock.chmod(0o622)
        unsafe = self._run(self.installer, *args)
        self.assertNotEqual(unsafe.returncode, 0)
        self.assertIn("cannot be group/world writable", unsafe.stderr)
        self.assertEqual(lock.read_text(), "original lock contents")
        lock.unlink()
        lock.symlink_to(self.config)
        unsafe = self._run(self.installer, *args)
        self.assertNotEqual(unsafe.returncode, 0)
        self.assertIn("the lifecycle lock must be a root-owned regular file", unsafe.stderr)
        self.assertEqual(self.config.read_text(), "system_hostname: fixture-pi\nstorage_device_uuid: fixture-uuid\n")

    def test_hei_doctor_and_tailscale_login_with_isolated_host_commands(self) -> None:
        active = self._seed_active_release("0.1.6")
        (self.config_root / "config.yaml").write_text(self.config.read_text())
        (active / "config/defaults/tailscale.yaml").write_text("tailscale_enabled: true\n")
        local_bin = active / ".venv/bin"
        local_bin.mkdir(parents=True)
        for command in ("python", "ansible-playbook"):
            path = local_bin / command
            path.write_text(f'#!/bin/sh\nexec "{sys.executable}" "$@"\n')
            path.chmod(0o755)
        for command in ("systemctl", "findmnt", "docker"):
            self._script(command, "raise SystemExit(0)\n")
        self._script("hostname", "print('fixture-node')\n")
        self._script("tailscale", "print('Fixture interactive login URL')\n")
        launcher = (ROOT / "scripts/hei.sh").read_text().replace("/usr/local/bin/just", str(Path(shutil.which("just")).resolve()))
        hei = self._prepare_installer(launcher, "hei")
        result = self._run(hei, "doctor")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("[OK] Active release: 0.1.6", result.stdout)
        self.assertIn("[OK] Enabled services", result.stdout)
        self.assertIn("All checks passed.", result.stdout)
        self.assertNotIn("tool findmnt available", result.stdout)
        verbose = self._run(hei, "doctor", "verbose=true")
        self.assertEqual(verbose.returncode, 0, verbose.stdout + verbose.stderr)
        self.assertIn("tool findmnt available", verbose.stdout)
        failed = self._run(hei, "doctor", env={"FIXTURE_FAIL_READINESS": "36"})
        self.assertEqual(failed.returncode, 1, failed.stdout + failed.stderr)
        self.assertIn("readiness check failed", failed.stderr)
        self.assertEqual((self.config_root / "config.yaml").read_text(), self.config.read_text())
        if os.geteuid() != 0:
            sudo = self.bin / "sudo"
            sudo.write_text('#!/bin/sh\nprintf "unexpected sudo invocation" >&2\nexit 88\n')
            denied = self._run(hei, "tailscale-login")
            self.assertEqual(denied.returncode, 1, denied.stdout + denied.stderr)
            self.assertIn("Run sudo hei tailscale-login", denied.stderr)
            self.assertNotIn("unexpected sudo invocation", denied.stderr)
            # Only substitute the UID check for the successful, isolated login case.
            recipe = active / "just/network.just"
            recipe.write_text(recipe.read_text().replace('[[ "$EUID" == 0 ]]', "[[ 0 == 0 ]]"))
        login = self._run(hei, "tailscale-login")
        self.assertEqual(login.returncode, 0, login.stdout + login.stderr)
        self.assertIn("[OK] Tailscale is up", login.stdout)
        self.assertIn("Fixture interactive login URL", login.stdout)
        self.assertNotIn("Fixture interactive login URL", "\n".join(log.read_text() for log in self.logs.glob("*.log")))

    def test_verbose_output_is_forwarded_and_logs_remain_protected(self) -> None:
        result = self._run(self.installer, "--version", "0.1.6", "--config", str(self.config), "--verbose")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("apt-get update", result.stdout)
        self.assertIn("[CHANGED] fixture-pi", result.stdout)
        self.assertEqual(next(self.logs.glob("install-*.log")).stat().st_mode & 0o777, 0o600)

    def test_default_mode_forwards_warnings_and_keeps_diagnostics_in_log(self) -> None:
        result = self._run(self.installer, "--version", "0.1.6", "--config", str(self.config),
                           env={"FIXTURE_WARNING": "1"})
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("WARNING: fixture package warning", result.stderr)
        self.assertIn("WARNING: fixture package warning", next(self.logs.glob("install-*.log")).read_text())

    def test_failed_bootstrap_cleans_staging_files_and_key_material(self) -> None:
        key = self.root / "tailscale.auth-key"
        key.write_text("fixture-private-auth-key\n")
        (self.root / "run/home-edge-infra").mkdir(parents=True, mode=0o700)
        result = self._run(self.installer, "--version", "0.1.6", "--config", str(self.config),
                           "--tailscale-auth-key-file", str(key), env={"FIXTURE_FAIL_BOOTSTRAP": "34"})
        self.assertEqual(result.returncode, 34)
        self.assertFalse((self.root / "run/home-edge-infra/tailscale.auth-key").exists())
        self.assertFalse(any(self.releases.glob(".staging-*")))
        self.assertNotIn("fixture-private-auth-key", "\n".join(p.read_text(errors="ignore") for p in self.logs.glob("*.log")))

    def test_signal_during_bootstrap_stops_runner_and_preserves_active_release(self) -> None:
        self._seed_active_release()
        command = ["bash", str(self.installer), "--version", "0.1.6", "--config", str(self.config)]
        process = subprocess.Popen(
            command,
            env={**self.env, "FIXTURE_DELAY_STAGE": "playbooks/bootstrap.yaml"},
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
        )
        output = b""
        deadline = time.monotonic() + 20
        while b"Fixture stage ready" not in output and time.monotonic() < deadline:
            ready, _, _ = select.select([process.stdout], [], [], 0.2)
            if ready:
                output += os.read(process.stdout.fileno(), 4096)
        self.assertIn(b"Fixture stage ready", output)
        process.send_signal(signal.SIGTERM)
        process.wait(timeout=10)
        output += process.stdout.read()
        process.stdout.close()
        self.assertEqual(process.returncode, 143, output.decode(errors="replace"))
        self._assert_pointer("0.1.4")
        self.assertFalse(any(self.releases.glob(".staging-*")))


if __name__ == "__main__":
    unittest.main()
