"""Exercise the installed launcher and callback with native Just and Ansible."""

from __future__ import annotations

import os
import re
import grp
import pwd
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
ANSIBLE = Path(sys.executable).with_name("ansible-playbook")


class InstalledAnsibleCliTests(unittest.TestCase):
    def setUp(self) -> None:
        temporary = tempfile.TemporaryDirectory(prefix="hei-", dir="/tmp")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name)
        self.release = self.root / "releases/0.1.6"
        self.release.mkdir(parents=True)
        self.active = self.root / "current"
        self.active.symlink_to(self.release)
        for subdirectory in ("just", "scripts"):
            shutil.copytree(ROOT / subdirectory, self.release / subdirectory)
        ansible = self.release / "ansible"
        (ansible / "playbooks").mkdir(parents=True)
        shutil.copy(ROOT / "ansible/ansible.cfg", ansible)
        shutil.copytree(ROOT / "ansible/callback_plugins", ansible / "callback_plugins")
        for name in ("bootstrap", "deploy"):
            shutil.copy(ROOT / "tests/fixtures/compact.yaml", ansible / f"playbooks/{name}.yaml")
        (ansible / "inventory.yaml").write_text("localhost ansible_connection=local\n")
        shutil.copy(ROOT / "justfile", self.release)
        shutil.copy(ROOT / "VERSION", self.release)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.logs = self.root / "logs"
        self.logs.mkdir(mode=0o700)
        module = self.root / "library"
        module.mkdir()
        (module / "fixture_diagnostic.py").write_text(
            "from ansible.module_utils.basic import AnsibleModule\n"
            "m = AnsibleModule(argument_spec=dict(mode=dict(type='str')))\n"
            "mode = m.params['mode']\n"
            "if mode == 'warning': m.warn('fixture warning'); m.deprecate('fixture deprecation', version='99.0')\n"
            "if mode == 'fail': m.fail_json(msg='fixture actionable failure')\n"
            "m.exit_json(msg='FIXTURE_SECRET_NEVER_PRINT' if mode == 'secret' else mode)\n",
        )
        runner = self.release / "scripts/run-stage.sh"
        runner.write_text(runner.read_text().replace('/var/log/home-edge-infra', str(self.logs)))
        uv = self.bin / "uv"
        uv.write_text(
            f'#!/bin/bash\nshift 4\nexec "{ANSIBLE}" "$1" '
            f'--extra-vars fixture_directory="{self.root}" '
            f'--extra-vars ansible_python_interpreter={sys.executable} --extra-vars ansible_become=false '
            '--extra-vars fixture_fail="${FIXTURE_FAIL:-false}"\n',
        )
        uv.chmod(0o755)
        self.hei = self.bin / "hei"
        source = (ROOT / "scripts/hei.sh").read_text()
        self.hei.write_text(source.replace("/opt/home-edge-infra/current", str(self.active))
                            .replace("/usr/local/bin/just", str(Path(shutil.which("just")).resolve()))
                            .replace("/usr/local/libexec/home-pi-infra/just-native", str(self.root / "legacy-just")))
        self.hei.chmod(0o755)
        self.environment = {
            **os.environ,
            "PATH": f"{self.bin}:{os.environ['PATH']}",
            "ANSIBLE_HOME": str(self.root / "ansible-home"),
            "ANSIBLE_LOCAL_TEMP": str(self.root / "ansible-tmp"),
            "ANSIBLE_LIBRARY": str(module),
            "ANSIBLE_INTERPRETER_PYTHON": sys.executable,
            "XDG_STATE_HOME": str(self.root),
            "TMPDIR": str(self.root),
            "CI": "1",
            "NO_COLOR": "1",
            "TERM": "dumb",
        }
        # The fixture deliberately provides its own Justfile selection.
        self.work = self.root / "unrelated"
        self.work.mkdir()
        (self.work / "justfile").write_text("bootstrap:\n    @echo local-bootstrap\n")

    def invoke(self, *args: str, **extra_env: str) -> subprocess.CompletedProcess:
        return subprocess.run(
            [str(self.hei), *args],
            cwd=self.work,
            env={**self.environment, **extra_env},
            capture_output=True, text=True, timeout=30, check=False,
        )

    def test_compact_loop_output_and_protected_diagnostics(self) -> None:
        result = self.invoke("bootstrap", JUST_JUSTFILE=str(self.work / "justfile"))
        self.assertEqual(result.returncode, 0, result.stderr)
        output = result.stdout + result.stderr
        self.assertEqual(output.count("Apply mixed mutations"), 1, output)
        self.assertIn("(changed-item)", output)
        self.assertIn("fixture warning", output)
        self.assertIn("fixture deprecation", output)
        self.assertIn("Changed: 2 | Warnings: 2 | Failed: 0", output)
        self.assertIn("[OK] Infrastructure reconciled", output)
        for unexpected in ("PLAY [", "TASK [", "successful-item", "skipped-item", '"stat"', "local-bootstrap",
                           "FIXTURE_SECRET_NEVER_PRINT", "\033[", "[0/1]"):
            self.assertNotIn(unexpected, output)
        log = Path(re.search(r"Log: (.+)", result.stdout)[1])
        self.assertEqual(log.stat().st_mode & 0o777, 0o600)
        diagnostics = log.read_text()
        for expected in ("Ordinary success", "skipped-item", '"stat"', "Assert fixture paths are files"):
            self.assertIn(expected, diagnostics)
        self.assertNotIn("FIXTURE_SECRET_NEVER_PRINT", diagnostics)

        repeat = self.invoke("deploy")
        self.assertEqual(repeat.returncode, 0, repeat.stderr)
        self.assertIn("Changed: 0 | Warnings: 2 | Failed: 0", repeat.stdout)
        self.assertIn("[OK] Platform readiness verified", repeat.stdout)

    def test_failed_loop_exit_code_and_native_verbose_output(self) -> None:
        result = self.invoke("bootstrap", FIXTURE_FAIL="true")
        self.assertEqual(result.returncode, 2, result.stderr)
        self.assertIn("(fail): fixture actionable failure", result.stderr)
        self.assertNotIn("TASK [", result.stdout + result.stderr)
        result = self.invoke("bootstrap", "verbose=true")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("TASK [Routine loop]", result.stdout)
        self.assertIn("successful-item", result.stdout)
        self.assertNotIn("FIXTURE_SECRET_NEVER_PRINT", result.stdout + result.stderr)

    def test_ansible_restores_only_the_known_legacy_launcher(self) -> None:
        active_just = self.bin / "installed-just"
        preserved_just = self.bin / "preserved-native-just"
        installed_hei = self.bin / "installed-hei"
        shutil.copy(ROOT / "scripts/just-wrapper.sh", active_just)
        shutil.copy(shutil.which("just"), preserved_just)
        self.assertTrue(os.access(preserved_just, os.X_OK))
        source = (ROOT / "ansible/roles/base/tasks/just.yaml").read_text()
        source = source.replace("/usr/local/libexec/home-pi-infra/just-native", str(preserved_just))
        source = source.replace("/usr/local/bin/just", str(active_just)).replace("/usr/local/bin/hei", str(installed_hei))
        source = source.replace("== 0", f"== {os.geteuid()}")
        source = source.replace("owner: root", f"owner: {pwd.getpwuid(os.geteuid()).pw_name}")
        source = source.replace("group: root", f"group: {grp.getgrgid(os.getegid()).gr_name}")
        if sys.platform != "linux":
            # The development host supplies Mach-O Just. Exercise the real ELF
            # check on Linux CI with its native binary.
            od = self.bin / "od"
            od.write_text("#!/bin/sh\nprintf ' 7f 45 4c 46\\n'\n")
            od.chmod(0o755)

        playbooks = self.release / "ansible/playbooks"
        (playbooks / "isolated-cli.yaml").write_text(source)
        (playbooks / "restore-just.yaml").write_text(
            "---\n- hosts: localhost\n  gather_facts: false\n  vars:\n"
            "    infra_legacy_layout: true\n    ansible_become: false\n"
            f"    ansible_python_interpreter: {sys.executable}\n"
            "  tasks:\n    - ansible.builtin.import_tasks: isolated-cli.yaml\n",
        )

        def run(*args: str) -> subprocess.CompletedProcess:
            return subprocess.run(
                [str(ANSIBLE), "playbooks/restore-just.yaml", *args],
                cwd=self.release / "ansible", env={**self.environment, "ANSIBLE_STDOUT_CALLBACK": "default"},
                capture_output=True, text=True, timeout=20, check=False,
            )

        result = run()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue(installed_hei.is_file())
        self.assertEqual(active_just.read_bytes(), (ROOT / "scripts/just-wrapper.sh").read_bytes())
        result = run("--tags", "hei-activate")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(active_just.read_bytes(), preserved_just.read_bytes())
        self.assertIn("just ", subprocess.check_output([str(active_just), "--version"], text=True))
        repeated = run("--tags", "hei-activate")
        self.assertEqual(repeated.returncode, 0, repeated.stdout + repeated.stderr)
        self.assertRegex(repeated.stdout, r"ok=\d+\s+changed=0")

    def test_hei_pins_the_physical_release_directory(self) -> None:
        with (self.release / "justfile").open("a", encoding="utf-8") as stream:
            stream.write("\naudit-release-dir:\n    @echo '{{ justfile_directory() }}'\n")
        result = self.invoke("audit-release-dir")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(Path(result.stdout.strip()), self.release.resolve())

        unrelated = self.root / "outside-releases"
        unrelated.mkdir()
        (unrelated / "justfile").write_text("audit-release-dir:\n    @echo unexpected\n")
        self.active.unlink()
        self.active.symlink_to(unrelated)
        result = self.invoke("audit-release-dir")
        self.assertEqual(result.returncode, 1)
        self.assertIn("the active release Justfile is unavailable", result.stderr)
        self.assertNotIn("unexpected", result.stdout)

    def test_native_local_project_and_conflicting_justfile(self) -> None:
        native = subprocess.run(["just", "bootstrap"], cwd=self.work, capture_output=True, text=True, check=True)
        self.assertEqual(native.stdout, "local-bootstrap\n")
        self.assertEqual(self.invoke("--list").returncode, 0)
        self.assertEqual(self.invoke("--help").returncode, 0)
        self.assertNotEqual(self.invoke("-f", str(self.work / "justfile"), "bootstrap").returncode, 0)
        self.assertNotEqual(self.invoke("--global-justfile", "bootstrap").returncode, 0)
        self.active.unlink()
        self.assertIn("active release Justfile is unavailable", self.invoke("version").stderr)
