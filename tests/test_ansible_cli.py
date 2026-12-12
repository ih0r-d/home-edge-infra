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
        self.root = Path(temporary.name).resolve()
        self.release = self.root / "releases/0.1.6"
        self.release.mkdir(parents=True)
        self.active = self.root / "current"
        self.active.symlink_to(self.release)
        for subdirectory in ("just", "scripts", "installer"):
            shutil.copytree(ROOT / subdirectory, self.release / subdirectory)
        ansible = self.release / "ansible"
        (ansible / "playbooks").mkdir(parents=True)
        shutil.copy(ROOT / "install.sh", self.release)
        (self.release / ".venv/bin").mkdir(parents=True)
        (self.release / ".venv/bin/ansible-playbook").symlink_to(ANSIBLE)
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
        runner.write_text(runner.read_text().replace('/var/log/home-edge-infra', str(self.logs))
                          .replace('[[ "$EUID" == 0 ]] || {', '[[ 0 == 0 ]] || {')
                          .replace('    acquire_lifecycle_lock "$lock_path"', '    : # Isolated lifecycle runner'))
        installer = self.release / "installer/platform.sh"
        installer.write_text(installer.read_text().replace(
            "detect_platform() {", "detect_platform() {\n    printf 'ubuntu 24.04 arm64\\n'\n    return",
        ))
        cli = self.release / "scripts/hei-cli.sh"
        cli.write_text(cli.read_text().replace('"$EUID" -ne 0', '${FIXTURE_UID:-0} -ne 0'))
        project = self.release / "scripts/project.sh"
        project.write_text(project.read_text().replace('/opt/$PROJECT_SLUG', str(self.root))
                           .replace('/var/log/$PROJECT_SLUG', str(self.logs))
                           .replace('[[ "$path" != / ]]', f'[[ "$path" != "{self.root}" ]]'))
        bootstrap = self.release / "install.sh"
        bootstrap.write_text(bootstrap.read_text().replace('root=${3:-/}', f'root=${{3:-{self.root}}}'))
        for library in (project, bootstrap):
            library.write_text(library.read_text()
                               .replace('[[ "$owner" == 0 ]]', f'[[ "$owner" == {os.geteuid()} ]]')
                               .replace("/usr/bin/stat -c '%u %a' -- \"$path\"",
                                        "/usr/bin/stat -c '%u %a' -- \"$path\" 2>/dev/null || "
                                        "/usr/bin/stat -f '%u %Lp' -- \"$path\""))
        uv = self.bin / "uv"
        uv.write_text(
            f'#!/bin/bash\nshift 4\nexec "{ANSIBLE}" "$@" '
            f'--extra-vars fixture_directory="{self.root}" '
            f'--extra-vars ansible_python_interpreter={sys.executable} --extra-vars ansible_become=false '
            '--extra-vars fixture_fail="${FIXTURE_FAIL:-false}"\n',
        )
        uv.chmod(0o755)
        self.hei = self.bin / "hei"
        self.native_just = self.bin / "native-just"
        shutil.copy2(shutil.which("just"), self.native_just)
        source = (ROOT / "scripts/hei.sh").read_text()
        source = source.replace('export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"',
                                f'export PATH="{self.bin}:{Path(sys.executable).parent}:/usr/bin:/bin"')
        source = source.replace('HOME_EDGE_INFRA_CLI=1 "$@"',
                                '"ANSIBLE_HOME=$ANSIBLE_HOME" "ANSIBLE_LOCAL_TEMP=$ANSIBLE_LOCAL_TEMP" '
                                '"ANSIBLE_LIBRARY=$ANSIBLE_LIBRARY" "CI=$CI" "TMPDIR=$TMPDIR" '
                                '"XDG_STATE_HOME=$XDG_STATE_HOME" "FIXTURE_FAIL=${FIXTURE_FAIL:-false}" '
                                'HOME_EDGE_INFRA_CLI=1 "$@"')
        self.hei.write_text(source.replace("/opt/home-edge-infra/current", str(self.active))
                            .replace("/usr/local/bin/just", str(self.native_just))
                            .replace('TRUST_ROOT="/"', f'TRUST_ROOT="{self.root}"')
                            .replace("TRUST_UID=0", f"TRUST_UID={os.geteuid()}")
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
        self.assertIn("Changed tasks: 2 | Warnings: 4 | Failed: 0", output)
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
        self.assertIn("Changed tasks: 0 | Warnings: 2 | Failed: 0", repeat.stdout)
        self.assertIn("[OK] Platform readiness verified", repeat.stdout)

    def test_installed_environment_cannot_override_execution(self) -> None:
        untrusted = self.root / "untrusted"
        untrusted.mkdir()
        marker = self.root / "unexpected-execution"
        for name in ("bash", "dotenv"):
            program = untrusted / name
            program.write_text(f'#!/bin/sh\ntouch "{marker}"\n')
            program.chmod(0o755)
        (self.release / "justfile").write_text('cockpit-status:\n    @echo actual-operation\n')
        result = self.invoke(
            "status", "cockpit", JUST_DRY_RUN="true", JUST_DOTENV_COMMAND=str(untrusted / "dotenv"),
            PATH=f"{untrusted}:{self.environment['PATH']}", BASH_ENV=str(untrusted / "bash"),
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout, "actual-operation\n")
        self.assertFalse(marker.exists())
        self.native_just.chmod(0o777)
        self.assertEqual(self.invoke("status", "cockpit").returncode, 127)
        self.native_just.chmod(0o755)
        self.bin.chmod(0o777)
        self.assertEqual(self.invoke("status", "cockpit").returncode, 127)

    def test_loop_diagnostics_are_counted_without_aggregate_duplicates(self) -> None:
        playbook = self.release / "ansible/playbooks/bootstrap.yaml"
        playbook.write_text(playbook.read_text().replace(
            "        mode: warning\n", '        mode: "{{ item }}"\n      loop:\n        - warning\n        - warning\n',
        ))
        result = self.invoke("apply", "all")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("Changed tasks: 2 | Warnings: 4 | Failed: 0", result.stdout)
        # Each of the two playbooks emits its own warning and deprecation.
        self.assertEqual(result.stderr.count("fixture warning"), 2, result.stderr)
        self.assertEqual(result.stderr.count("fixture deprecation"), 2, result.stderr)

    def test_interpolated_names_are_protected_in_each_output(self) -> None:
        playbook = self.release / "ansible/playbooks/private-names.yaml"
        playbook.write_text(
            """---
- name: Test protected operator output
  hosts: localhost
  gather_facts: false
  vars:
    synthetic_label: FIXTURE_DYNAMIC_NAME_SECRET
  tasks:
    - name: "Protected action {{ synthetic_label }}"
      ansible.builtin.fail:
        msg: "{{ synthetic_label }}"
      no_log: true
      ignore_errors: true
    - name: "Safe task prefix {{ synthetic_label }}"
      ansible.builtin.debug:
        msg: public fixture output
      changed_when: true
    - name: "Safe retry prefix {{ synthetic_label }}"
      ansible.builtin.command: /usr/bin/false
      changed_when: false
      until: false
      retries: 1
      delay: 0
      ignore_errors: true
"""
        )
        for verbosity in ("0", "1"):
            with self.subTest(verbosity=verbosity):
                log = self.logs / f"protected-{verbosity}.log"
                events = self.root / f"events-{verbosity}"
                result = subprocess.run(
                    [str(ANSIBLE), str(playbook)],
                    cwd=self.release / "ansible",
                    env={
                        **self.environment,
                        "HOME_EDGE_INFRA_LOG_PATH": str(log),
                        "HOME_EDGE_INFRA_PROGRESS_EVENTS": str(events),
                        "HOME_EDGE_INFRA_VERBOSE": verbosity,
                    },
                    capture_output=True, text=True, timeout=20,
                )
                output = result.stdout + result.stderr
                self.assertEqual(result.returncode, 0, output)
                for channel in (output, events.read_text(), log.read_text()):
                    self.assertNotIn("FIXTURE_DYNAMIC_NAME_SECRET", channel)
                    self.assertIn("Safe task prefix", channel)
                    self.assertIn("Safe retry prefix", channel)
                self.assertIn("Protected task", output)
                self.assertIn("details censored by no_log", output)

    def progress_fixture(self) -> None:
        playbooks = self.release / "ansible/playbooks"
        (playbooks / "tasks").mkdir()
        (playbooks / "tasks/provisioning.yaml").write_text("---\n[]\n")
        stages = (
            ("platform", "always"), ("configuration", "always"),
            ("base", "base"), ("storage", "storage"), ("security", "security"),
            ("docker", "docker"), ("tailscale", "tailscale"), ("samba", "samba"),
            ("cockpit", "cockpit"), ("backup", "backup"), ("firewall", "cockpit"),
        )
        parts = []
        for stage, selector in stages:
            parts.append(f"    - name: Begin fixture {stage}\n"
                         f"      ansible.builtin.debug: msg={stage}\n"
                         f"      tags: [{selector}, hei-stage-{stage}]\n")
            if stage == "samba":
                parts.append("      when: false\n")
            if stage == "cockpit":
                parts.append(
                    "    - name: Load Cockpit fixture tasks\n"
                    "      ansible.builtin.include_tasks: tasks/cockpit-fixture.yaml\n"
                    "      tags: [cockpit]\n",
                )
        (playbooks / "tasks/cockpit-fixture.yaml").write_text(
            "---\n- name: Install fixture packages\n  ansible.builtin.copy:\n"
            '    content: ready\n    dest: "{{ fixture_directory }}/cockpit-fixture"\n'
            '    mode: "0600"\n  notify: Verify fixture service\n  tags: [cockpit]\n'
            "- name: Apply pending fixture handlers\n  ansible.builtin.meta: flush_handlers\n  tags: [cockpit]\n",
        )
        (playbooks / "bootstrap.yaml").write_text(
            "---\n- name: Installed CLI progress fixture\n  hosts: localhost\n  gather_facts: false\n  tasks:\n"
            + "".join(parts)
            + "  handlers:\n    - name: Verify fixture service\n      ansible.builtin.debug: msg=ready\n",
        )
        (playbooks / "deploy.yaml").write_text(
            "---\n- hosts: localhost\n  gather_facts: false\n  tasks:\n"
            "    - name: Verify fixture deployment\n      ansible.builtin.debug: msg=ready\n",
        )

    def test_real_progress_events_for_full_and_targeted_apply(self) -> None:
        self.progress_fixture()
        result = self.invoke("apply", "all")
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertIn("[SKIP] Samba - disabled in configuration", result.stdout)
        self.assertIn("100% | 12/12 stages processed", result.stdout)
        self.assertEqual(result.stdout.count("Log: "), 1)
        path = Path(re.search(r"Log: (.+)", result.stdout)[1])
        self.assertIn("HANDLER: Verify fixture service", path.read_text())
        self.assertIn("TASK: Verify fixture deployment", path.read_text())
        targeted = self.invoke("apply", "cockpit")
        self.assertEqual(targeted.returncode, 0, targeted.stdout + targeted.stderr)
        self.assertIn("100% | 4/4 stages processed", targeted.stdout)
        self.assertIn("Changed tasks: 0", targeted.stdout)
        self.assertNotIn("Base system", targeted.stdout)
        self.assertNotIn("Persistent storage", targeted.stdout)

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
        for directory in ("/usr/share/bash-completion/completions", "/usr/local/share/zsh/site-functions"):
            source = source.replace(directory, str(self.root / directory.lstrip("/")))
        helper = self.release / "scripts/hei-activation.py"
        helper_source = helper.read_text()
        for destination in (
            "/usr/share/bash-completion/completions/hei", "/usr/local/share/zsh/site-functions/_hei",
        ):
            helper_source = helper_source.replace(destination, str(self.root / destination.lstrip("/")))
        helper.write_text(helper_source.replace('PATH_ROOT = Path("/")', f'PATH_ROOT = Path("{self.root}")')
                          .replace("TRUST_UID = 0", f"TRUST_UID = {os.geteuid()}")
                          .replace("/usr/local/bin/hei", str(installed_hei))
                          .replace("/usr/local/bin/just", str(active_just)))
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

        completion = self.root / "usr/share/bash-completion/completions/hei"
        completion.parent.mkdir(parents=True)
        completion.write_text("# Administrator completion\n")
        conflict = run()
        self.assertEqual(conflict.returncode, 2, conflict.stdout + conflict.stderr)
        self.assertIn("Existing file is not managed", conflict.stdout)
        self.assertFalse(installed_hei.exists())
        self.assertEqual(completion.read_text(), "# Administrator completion\n")
        completion.unlink()

        zsh_parent = self.root / "usr/local/share/zsh/site-functions"
        zsh_parent.parent.mkdir(parents=True)
        zsh_parent.symlink_to(self.root, target_is_directory=True)
        unsafe = run()
        self.assertEqual(unsafe.returncode, 2, unsafe.stdout + unsafe.stderr)
        self.assertIn("Unsafe installation path", unsafe.stdout)
        self.assertFalse(installed_hei.exists())
        self.assertFalse(completion.exists())
        zsh_parent.unlink()

        result = run()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertTrue(installed_hei.is_file())
        self.assertTrue((self.root / "usr/share/bash-completion/completions/hei").is_file())
        self.assertTrue((self.root / "usr/local/share/zsh/site-functions/_hei").is_file())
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
            stream.write("\ncockpit-fixture-dir:\n    @echo '{{ justfile_directory() }}'\n")
        recipe = self.release / "just/administration.just"
        recipe.write_text(recipe.read_text().replace("cockpit-status:", "cockpit-status: cockpit-fixture-dir")
                          .replace("systemctl status cockpit.socket --no-pager", "true"))
        result = self.invoke("status", "cockpit")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(Path(result.stdout.splitlines()[0]), self.release.resolve())

        unrelated = self.root / "outside-releases"
        unrelated.mkdir()
        (unrelated / "justfile").write_text("audit-release-dir:\n    @echo unexpected\n")
        self.active.unlink()
        self.active.symlink_to(unrelated)
        result = self.invoke("status", "cockpit")
        self.assertEqual(result.returncode, 1)
        self.assertIn("The active Home Edge Infra release is unavailable", result.stderr)
        self.assertNotIn("unexpected", result.stdout)

    def test_native_local_project_and_conflicting_justfile(self) -> None:
        native = subprocess.run(["just", "bootstrap"], cwd=self.work, capture_output=True, text=True, check=True)
        self.assertEqual(native.stdout, "local-bootstrap\n")
        self.assertEqual(self.invoke("--list").returncode, 0)
        self.assertEqual(self.invoke("--help").returncode, 0)
        self.assertNotEqual(self.invoke("-f", str(self.work / "justfile"), "bootstrap").returncode, 0)
        self.assertNotEqual(self.invoke("--global-justfile", "bootstrap").returncode, 0)
        self.active.unlink()
        self.assertIn("active Home Edge Infra release is unavailable", self.invoke("version").stderr)
