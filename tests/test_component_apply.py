"""Verify native tag selection and real UFW rules in isolated fixtures."""

from pathlib import Path
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
ANSIBLE = Path(sys.executable).with_name("ansible-playbook")
ROLES = ("base", "storage", "security", "docker", "tailscale", "samba", "cockpit", "backup")
REPOSITORY_VARIABLES = {
    "docker": ("docker_repository_url", "docker_repository_architecture"),
    "tailscale": ("tailscale_repository_url",),
}


class ComponentApplyTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="hei-component-", dir="/tmp")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.ansible = self.root / "ansible"
        self.environment = {
            **os.environ,
            "ANSIBLE_HOME": str(self.root / "ansible-home"),
            "ANSIBLE_LOCAL_TEMP": str(self.root / "temp"),
            "ANSIBLE_ROLES_PATH": str(self.ansible / "roles"),
            "ANSIBLE_CONFIG": str(self.ansible / "ansible.cfg"),
            "ANSIBLE_STDOUT_CALLBACK": "default",
            "ANSIBLE_NOCOLOR": "1",
        }

    def play(self, filename, *arguments):
        return subprocess.run(
            [str(ANSIBLE), "-i", "localhost,", filename, *arguments],
            cwd=self.ansible, env=self.environment, text=True, capture_output=True, timeout=60,
        )

    def prepare_bootstrap(self):
        shutil.copytree(ROOT / "ansible/playbooks", self.ansible / "playbooks")
        (self.ansible / "ansible.cfg").write_text("[defaults]\nroles_path = roles\n")
        bootstrap = self.ansible / "playbooks/bootstrap.yaml"
        bootstrap.write_text(bootstrap.read_text().replace("hosts: home_edge_infra", "hosts: localhost\n  connection: local").replace("become: true", "become: false"))
        tasks = self.ansible / "playbooks/tasks"
        # Substitute host identity and configuration inputs while keeping the
        # actual detector, preflight, bootstrap and role selection.
        release = self.root / "os-release"
        release.write_text('ID=ubuntu\nVERSION_ID="24.04"\n')
        dpkg = self.root / "dpkg"
        dpkg.write_text("#!/bin/sh\necho arm64\n")
        dpkg.chmod(0o755)
        uname = self.root / "uname"
        uname.write_text('#!/bin/sh\nif [ "$1" = "-s" ]; then echo Linux; else echo aarch64; fi\n')
        uname.chmod(0o755)
        (self.root / "scripts").mkdir()
        for name in ("project.sh", "run-stage.sh"):
            shutil.copy2(ROOT / "scripts" / name, self.root / "scripts")
        shutil.copytree(ROOT / "installer", self.root / "installer")
        platform = (self.root / "installer/platform.sh").read_text()
        for host_path, fixture_file in (
            ("/etc/os-release", release), ("/etc/rpi-issue", self.root / "rpi-issue"),
            ("/usr/bin/dpkg", dpkg), ("/usr/bin/uname", uname),
        ):
            platform = platform.replace(host_path, str(fixture_file))
        # The temporary parent directory is writable on the test host.
        (self.root / "installer/platform.sh").write_text(platform)
        installer = (ROOT / "install.sh").read_text().replace('root=${3:-/}', f'root=${{3:-{self.root}}}')
        (self.root / "install.sh").write_text(installer)
        (tasks / "configuration.yaml").write_text(
            "---\n- name: Fixture configuration validation\n  ansible.builtin.assert:\n"
            "    that: fixture_config_valid | default(true) | bool\n"
            "    fail_msg: Invalid fixture configuration\n",
        )
        (tasks / "summary.yaml").write_text("---\n[]\n")
        (tasks / "deployment-preflight.yaml").write_text("---\n[]\n")
        for role in ROLES:
            directory = self.ansible / "roles" / role / "tasks"
            directory.mkdir(parents=True)
            message = f"fixture-{role}"
            if role in REPOSITORY_VARIABLES:
                shutil.copytree(ROOT / "ansible/roles" / role / "defaults", directory.parent / "defaults")
                message = [message, *(f"{{{{ {name} }}}}" for name in REPOSITORY_VARIABLES[role])]
            (directory / "main.yaml").write_text(
                f"---\n- name: Reconcile fixture {role}\n  ansible.builtin.debug:\n    msg: {json.dumps(message)}\n",
            )
        (self.ansible / "roles/security/tasks/firewall-services.yaml").write_text("---\n[]\n")
        return release

    def test_native_tags_preserve_preflight_and_skip_unselected_roles(self):
        release = self.prepare_bootstrap()
        defaults = '{"security_enabled": false, "cockpit_enabled": true}'
        result = self.play("playbooks/bootstrap.yaml", "--tags", "cockpit", "-e", defaults)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        for expected in ("Validate operating system", "Fixture configuration validation", "fixture-cockpit"):
            self.assertIn(expected, result.stdout)
        for role in ("base", "storage", "security", "docker", "tailscale", "samba", "backup"):
            self.assertNotIn(f"fixture-{role}", result.stdout)
        skipped = self.play("playbooks/bootstrap.yaml", "--tags", "cockpit", "-e", '{"security_enabled": false, "cockpit_enabled": false}')
        self.assertEqual(skipped.returncode, 0, skipped.stdout + skipped.stderr)
        self.assertIn("skipping: [localhost]", skipped.stdout)
        self.assertNotIn('"msg": "fixture-cockpit"', skipped.stdout)
        invalid_config = self.play(
            "playbooks/bootstrap.yaml", "--tags", "cockpit", "-e", defaults, "-e", '{"fixture_config_valid":false}',
        )
        self.assertNotEqual(invalid_config.returncode, 0, invalid_config.stdout)
        self.assertNotIn("fixture-cockpit", invalid_config.stdout)

        full_config = json.dumps({
            "security_enabled": False, "tailscale_enabled": True, "samba_enabled": True,
            "cockpit_enabled": True, "backup_enabled": True,
        })
        baseline = {
            "docker": ("https://download.docker.com/linux/ubuntu", "arm64"),
            "tailscale": ("https://pkgs.tailscale.com/stable/ubuntu",),
        }
        overrides = {
            "docker": ("https://docker.example.invalid/ubuntu", "amd64"),
            "tailscale": ("https://tailscale.example.invalid/ubuntu",),
        }
        inventory_vars = {
            name: value
            for role, names in REPOSITORY_VARIABLES.items()
            for name, value in zip(names, overrides[role], strict=True)
        }
        inventory = self.ansible / "inventory.yaml"
        inventory.write_text(json.dumps({"all": {"hosts": {"localhost": inventory_vars}}}))

        for tags, selected in (((), ROLES), (("--tags", "docker"), ("docker",)), (("--tags", "tailscale"), ("tailscale",))):
            for inventory_args, values in (((), baseline), (("-i", str(inventory)), overrides)):
                with self.subTest(tags=tags, inventory_overrides=bool(inventory_args)):
                    result = self.play("playbooks/bootstrap.yaml", *tags, *inventory_args, "-e", full_config)
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                    for role in ROLES:
                        if role in selected and role != "security":
                            self.assertIn(f'"fixture-{role}"', result.stdout)
                            for value in values.get(role, ()):
                                self.assertIn(f'"{value}"', result.stdout)
                        else:
                            self.assertNotIn(f'"fixture-{role}"', result.stdout)

        release.write_text('ID=debian\nVERSION_ID="13"\nVERSION_CODENAME=trixie\n')
        for arguments in (("--tags", "cockpit"), ("--tags", "cockpit", "--check")):
            rejected = self.play("playbooks/bootstrap.yaml", *arguments, "-e", defaults)
            self.assertNotEqual(rejected.returncode, 0, rejected.stdout + rejected.stderr)
            self.assertIn("Detected target platform debian 13 arm64. Provisioning", rejected.stdout)
            self.assertNotIn("Fixture configuration validation", rejected.stdout)
            self.assertNotIn("fixture-cockpit", rejected.stdout)

    def test_managed_firewall_prerequisite_for_targeted_services(self):
        self.prepare_bootstrap()
        bootstrap = self.ansible / "playbooks/bootstrap.yaml"
        ufw = self.root / "ufw"
        bootstrap.write_text(bootstrap.read_text().replace("/usr/sbin/ufw", str(ufw)))
        services = ("samba", "cockpit", "tailscale")
        config = json.dumps({
            "security_enabled": True, "security_firewall_enabled": True, "backup_enabled": False,
            **{f"{service}_enabled": True for service in services},
        })
        failure_message = "The managed firewall is unavailable or inactive. Run sudo hei apply security first."

        for status in ("active", "inactive", "unavailable"):
            if status == "unavailable":
                ufw.unlink()
            else:
                ufw.write_text(
                    "#!/bin/sh\n"
                    '[ "$#" -eq 1 ] && [ "$1" = status ] && [ "$LC_ALL" = C ] || exit 1\n'
                    f'printf "Status: {status}\\n\\n"\n',
                )
                ufw.chmod(0o755)
            for service in services:
                with self.subTest(status=status, service=service):
                    result = self.play("playbooks/bootstrap.yaml", "--tags", service, "-e", config)
                    output = result.stdout + result.stderr
                    self.assertIn("Inspect the managed firewall", output)
                    if status == "active":
                        self.assertEqual(result.returncode, 0, output)
                        self.assertIn(f'"fixture-{service}"', output)
                        self.assertIn("Checking managed service rules", output)
                        for other_role in set(ROLES) - {service}:
                            self.assertNotIn(f'"fixture-{other_role}"', output)
                    else:
                        self.assertNotEqual(result.returncode, 0, output)
                        self.assertIn(failure_message, output)
                        for role in ROLES:
                            self.assertNotIn(f'"fixture-{role}"', output)
                        self.assertNotIn("Checking managed service rules", output)

        # Full apply runs security first, even if UFW is initially unavailable.
        systemctl = self.root / "systemctl"
        systemctl.write_text('#!/bin/sh\n[ "$#" -eq 2 ] && [ "$*" = "is-active ssh.service" ]\n')
        systemctl.chmod(0o755)
        self.environment["PATH"] = f"{self.root}:{self.environment['PATH']}"
        result = self.play("playbooks/bootstrap.yaml", "-e", config)
        output = result.stdout + result.stderr
        self.assertEqual(result.returncode, 0, output)
        self.assertIn('"fixture-security"', output)
        self.assertIn("Verify that SSH remains active", output)
        self.assertIn("Checking managed service rules", output)
        for service in services:
            self.assertIn(f'"fixture-{service}"', output)
            self.assertLess(output.index("Verify that SSH remains active"), output.index(f'"fixture-{service}"'))

    def test_docker_storage_prerequisites_before_runtime_changes(self):
        self.ansible.mkdir()
        (self.ansible / "ansible.cfg").write_text("[defaults]\n")
        volume = self.root / "ssd"
        volume.mkdir()
        (volume / "docker").mkdir()
        (volume / "containerd").mkdir()
        commands = self.root / "bin"
        commands.mkdir()
        self.environment["PATH"] = f"{commands}:{self.environment['PATH']}"
        uuid = "12345678-1234-1234-1234-123456789abc"
        for command, body in (
            ("findmnt", f"print('other-disk' if os.getenv('WRONG_RUNTIME_DISK') and sys.argv[-1].endswith('/docker') else '{uuid}')"),
            ("realpath", "print(pathlib.Path(sys.argv[-1]).resolve())"),
        ):
            shim = commands / command
            shim.write_text(f"#!{sys.executable}\nimport os, pathlib, sys\n{body}\n")
            shim.chmod(0o755)
        validation = (ROOT / "ansible/roles/docker/tasks/validate.yaml").read_text()
        (self.ansible / "validate.yaml").write_text(validation.replace("/var/lib/", f"{self.root}/legacy-runtime/"))
        (self.ansible / "docker.yaml").write_text(
            f"""---
- hosts: localhost
  connection: local
  gather_facts: false
  vars:
    storage_device_uuid: "{uuid}"
    storage_mount_point: "{volume}"
    docker_data_root: "{volume}/docker"
    containerd_data_root: "{volume}/containerd"
    ansible_python_interpreter: "{sys.executable}"
  tasks:
    - name: Validate actual Docker prerequisites
      ansible.builtin.import_tasks: validate.yaml
      tags: [docker]
    - name: Reach the runtime modification boundary
      ansible.builtin.debug: msg=fixture-runtime-allowed
      tags: [docker]
""",
        )
        eligible = self.play("docker.yaml", "--tags", "docker")
        self.assertEqual(eligible.returncode, 0, eligible.stdout + eligible.stderr)
        self.assertIn("fixture-runtime-allowed", eligible.stdout)
        self.environment["WRONG_RUNTIME_DISK"] = "1"
        rejected = self.play("docker.yaml", "--tags", "docker")
        self.assertNotEqual(rejected.returncode, 0)
        self.assertIn("Verify runtime directories are on the configured SSD", rejected.stdout)
        self.assertNotIn("fixture-runtime-allowed", rejected.stdout)

    @unittest.skipUnless(
        sys.platform == "linux" and Path("/.dockerenv").is_file() and os.environ.get("HEI_TEST_UFW") == "1",
        "Requires the explicitly enabled disposable Linux UFW fixture",
    )
    def test_ufw_ownership_and_targeted_changes(self):
        subprocess.run(["ufw", "--force", "enable"], check=True, capture_output=True, timeout=10)
        self.ansible.mkdir()
        (self.ansible / "ansible.cfg").write_text("[defaults]\n")
        shutil.copy(ROOT / "ansible/roles/security/tasks/firewall-services.yaml", self.ansible / "firewall-services.yaml")
        (self.ansible / "firewall.yaml").write_text(
            """---
- name: Reconcile container firewall
  hosts: localhost
  connection: local
  gather_facts: false
  vars:
    security_enabled: true
    security_firewall_enabled: true
    samba_enabled: true
    samba_allowed_networks:
      - 192.0.2.0/24
      - "2001:db8::/64"
    cockpit_enabled: true
    cockpit_port: 9090
    cockpit_allowed_networks:
      - 198.51.100.0/24
      - "2001:db8:1::/64"
    tailscale_enabled: true
    security_ssh_port: 22
  tasks:
    - name: Reconcile the selected service rules
      ansible.builtin.import_tasks: firewall-services.yaml
      tags:
        - cockpit
        - samba
        - tailscale
        - security
""",
        )

        def rule(*arguments):
            result = subprocess.run(["ufw", "allow", *arguments], capture_output=True, text=True, timeout=8)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

        def state():
            paths = (Path("/etc/ufw/user.rules"), Path("/etc/ufw/user6.rules"))
            return [path.read_text() for path in paths]

        def reconcile(tag, *args):
            result = self.play("firewall.yaml", "--tags", tag, *args)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            return result

        def marker(text):
            return text.encode().hex()

        rule("22/tcp", "comment", "Administrator SSH")
        rule("from", "192.0.2.0/24", "to", "any", "port", "445", "proto", "tcp", "comment", "Home Pi Infra SEC-03 Samba")
        rule("from", "203.0.113.0/24", "to", "any", "port", "9091", "proto", "tcp", "comment", "Administrator Cockpit")
        rule("from", "203.0.113.0/24", "to", "any", "port", "9092", "proto", "tcp", "comment", "Home Edge Infra SEC-03 Cockpit")
        reconcile("cockpit")
        ipv4, ipv6 = state()
        self.assertIn(marker("Home Pi Infra SEC-03 Samba"), ipv4)
        self.assertIn(marker("Home Edge Infra SEC-03 Cockpit"), ipv4)
        self.assertIn(marker("Home Edge Infra SEC-03 Cockpit"), ipv6)
        self.assertNotIn("tcp 9092", ipv4)
        self.assertIn(marker("Administrator Cockpit"), ipv4)
        self.assertIn(marker("Administrator SSH"), ipv4)
        self.assertRegex(reconcile("cockpit").stdout, r"changed=0\s+unreachable=0\s+failed=0")
        reconcile("samba")
        ipv4, ipv6 = state()
        self.assertIn(marker("Home Pi Infra SEC-03 Samba"), ipv4)
        self.assertEqual(sum("tcp 445" in tuple_line and "192.0.2.0" in tuple_line for tuple_line in ipv4.splitlines()
                             if tuple_line.startswith("### tuple ###")), 1)
        self.assertIn(marker("Home Edge Infra SEC-03 Samba"), ipv6)
        without_tailnet = [tuple_line for rules in state() for tuple_line in rules.splitlines()
                           if tuple_line.startswith("### tuple ###") and "tailscale0" not in tuple_line]
        reconcile("tailscale", "-e", '{"tailscale_enabled":false,"cockpit_port":9080}')
        self.assertNotIn("in_tailscale0", "".join(state()))
        remaining = [tuple_line for rules in state() for tuple_line in rules.splitlines()
                     if tuple_line.startswith("### tuple ###")]
        self.assertEqual(remaining, without_tailnet)
        reconcile("samba", "-e", '{"samba_enabled":false}')
        self.assertNotIn(marker("Home Pi Infra SEC-03 Samba"), "".join(state()))
        self.assertNotIn(marker("Home Edge Infra SEC-03 Samba"), "".join(state()))
        self.assertIn(marker("Administrator SSH"), "".join(state()))
        self.assertIn(marker("Administrator Cockpit"), "".join(state()))

        wrapper_dir = self.root / "fault-bin"
        wrapper_dir.mkdir()
        wrapper = wrapper_dir / "ufw"
        wrapper.write_text(
            """#!/bin/bash
case " $* " in
    *' --dry-run '*|*' delete '*) exec /usr/sbin/ufw "$@" ;;
esac
if [[ " $* " == *" $FIXTURE_UFW_PORT "* ]]; then
    case "$FIXTURE_UFW_FAULT: $* " in
        ipv4:*' from 198.51.100.0/24 '*|ipv6:*' from 2001:db8:1::/64 '*|interface:*' on tailscale0 '*)
            printf 'Injected replacement write failure\\n' >&2
            exit 65 ;;
    esac
fi
exec /usr/sbin/ufw "$@"
"""
        )
        wrapper.chmod(0o755)
        old_port = 9090
        for new_port, fault in ((9091, "ipv4"), (9092, "ipv6"), (9093, "interface")):
            with self.subTest(fault=fault):
                extra_vars = f'{{"cockpit_port":{new_port}}}'
                previous = [
                    line for family in state() for line in family.splitlines()
                    if line.startswith(f"### tuple ### allow tcp {old_port} ")
                    and marker("Home Edge Infra SEC-03 Cockpit") in line
                ]
                self.assertTrue(previous)
                original_path = self.environment["PATH"]
                self.environment.update({
                    "PATH": f"{wrapper_dir}:{original_path}", "FIXTURE_UFW_PORT": str(new_port),
                    "FIXTURE_UFW_FAULT": fault,
                })
                try:
                    failed = self.play("firewall.yaml", "--tags", "cockpit", "-e", extra_vars)
                finally:
                    self.environment["PATH"] = original_path
                self.assertEqual(failed.returncode, 2, failed.stdout + failed.stderr)
                self.assertIn("Injected replacement write failure", failed.stdout + failed.stderr)
                for line in previous:
                    self.assertIn(line, "".join(state()))
                reconcile("cockpit", "-e", extra_vars)
                self.assertRegex(reconcile("cockpit", "-e", extra_vars).stdout, r"changed=0\s+unreachable=0\s+failed=0")
                for line in previous:
                    self.assertNotIn(line, "".join(state()))
                self.assertIn(marker("Administrator SSH"), "".join(state()))
                self.assertIn(marker("Administrator Cockpit"), "".join(state()))
                old_port = new_port
