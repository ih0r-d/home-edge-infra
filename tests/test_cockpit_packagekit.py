"""Exercise PackageKit reconciliation without touching host services or packages."""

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
VENDOR_UNIT = "/usr/lib/systemd/system/packagekit.service"


class CockpitPackageKitTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="hei-packagekit-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        role = self.root / "roles/cockpit"
        shutil.copytree(ROOT / "ansible/roles/cockpit", role)
        self.vendor_unit = self.root / "vendor.service"
        self.vendor_line = 'ExecStart=/usr/libexec/packagekitd --backend=apt "--example=two words"'
        self.vendor_unit.write_text(f"[Service]\n{self.vendor_line}\n")
        self.drop_in = self.root / "packagekit.service.d/60-hei-netlink.conf"
        self.state_path = self.root / "state.json"
        self.log = self.root / "calls"
        self.state = {
            "version": "1.2.8-2ubuntu1.5",
            "networkmanager_state": {"stdout": "u 20", "rc": 0},
            "networkmanager_service": "active",
            "packagekit_state": "u 1",
            "admin_drop_in": "",
            "route_source": "DHCPv4",
            "route_table": 254,
            "has_route": True,
            "architecture": "aarch64",
        }
        # Exercise real file operations in temporary storage as the test user.
        tasks = role / "tasks/packagekit.yaml"
        tasks.write_text(
            tasks.read_text().replace(VENDOR_UNIT, str(self.vendor_unit))
            .replace("            owner: root\n", "").replace("            group: root\n", "")
        )
        (self.root / "ansible.cfg").write_text("[defaults]\nroles_path = roles\n")
        (self.root / "play.yaml").write_text(
            """- hosts: localhost
  connection: local
  gather_facts: false
  tasks:
    - name: Run the PackageKit reconciliation tasks
      ansible.builtin.include_role:
        name: cockpit
        tasks_from: packagekit
"""
        )
        bin_dir = self.root / "bin"
        bin_dir.mkdir()
        fixture = bin_dir / "fixture"
        fixture.write_text(
            f"#!{sys.executable}\n"
            """from pathlib import Path
import json
import os
import sys

root = Path(os.environ["PACKAGEKIT_FIXTURE"])
state = json.loads((root / "state.json").read_text())
command = Path(sys.argv[0]).name
arguments = sys.argv[1:]
with (root / "calls").open("a") as log:
    print(command, *arguments, file=log)

if command == "dpkg-query" and arguments == ["--show", "--showformat=${Version}", "packagekit"]:
    print(state["version"])
elif command == "networkctl" and arguments == ["list", "--json=short"]:
    routes = []
    if state["has_route"]:
        routes.append({
            "Table": state["route_table"],
            "DestinationPrefixLength": 0,
            "TypeString": "unicast",
            "ConfigSource": state["route_source"],
        })
    print(json.dumps({"Interfaces": [{"AdministrativeState": "configured", "Routes": routes}]}))
elif command == "busctl" and arguments[-1] == "NetworkState":
    print(state["packagekit_state"])
elif command == "systemctl" and arguments[-1] == "NetworkManager.service":
    print(state["networkmanager_service"])
elif command == "systemctl" and arguments[-1] == "packagekit.service":
    print(f"FragmentPath={root / 'vendor.service'}")
    drop_ins = sorted((root / "packagekit.service.d").glob("*.conf"))
    print("DropInPaths=" + " ".join([*map(str, drop_ins), state["admin_drop_in"]]).strip())
elif command != "systemctl" or arguments != ["daemon-reload"]:
    sys.exit(f"Unexpected command: {command} {arguments}")
"""
        )
        fixture.chmod(0o755)
        for name in ("dpkg-query", "networkctl", "busctl", "systemctl"):
            (bin_dir / name).symlink_to(fixture)
        self.environment = {
            **os.environ,
            "PATH": f"{bin_dir}{os.pathsep}{os.environ['PATH']}",
            "PACKAGEKIT_FIXTURE": str(self.root),
            "ANSIBLE_HOME": str(self.root / "ansible-home"),
            "ANSIBLE_CONFIG": str(self.root / "ansible.cfg"),
            "ANSIBLE_STDOUT_CALLBACK": "default",
            "ANSIBLE_NOCOLOR": "1",
        }

    def reconcile(self, *arguments):
        self.state_path.write_text(json.dumps(self.state))
        extra_vars = json.dumps({
            "ansible_facts": {
                "distribution": "Ubuntu",
                "distribution_version": "24.04",
                "architecture": self.state["architecture"],
            },
            "ansible_python_interpreter": sys.executable,
            "cockpit_networkmanager_state": self.state["networkmanager_state"],
            "cockpit_packagekit_drop_in": str(self.drop_in),
        })
        result = subprocess.run(
            [str(ANSIBLE), "-i", "localhost,", "play.yaml", "-e", extra_vars, *arguments],
            cwd=self.root, env=self.environment, text=True, capture_output=True, timeout=45,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        return result.stdout

    def test_affected_host_keeps_vendor_arguments_and_recovers_without_restart(self):
        self.reconcile()
        self.assertIn("Environment=GIO_USE_NETWORK_MONITOR=netlink\n", self.drop_in.read_text())
        self.assertIn(f"\n{self.vendor_line} --keep-environment\n", self.drop_in.read_text())
        self.state["packagekit_state"] = "u 2"
        self.assertIn("changed=0", self.reconcile())
        self.state["has_route"] = False
        self.assertIn("changed=0", self.reconcile())
        self.assertTrue(self.drop_in.is_file())
        self.state["has_route"] = True
        self.assertIn("changed=0", self.reconcile())
        self.assertEqual(self.log.read_text().count("systemctl daemon-reload"), 1)
        self.assertEqual(self.log.read_text().count("NetworkState"), 1)
        self.assertNotIn("systemctl restart", self.log.read_text())

    def test_override_requires_a_confirmed_mismatch_on_the_supported_platform(self):
        original = self.state.copy()
        for reason, changes in {
            "working PackageKit": {"packagekit_state": "u 2"},
            "offline": {"has_route": False},
            "foreign default route": {"route_source": "foreign"},
            "policy route": {"route_table": 52},
            "NetworkManager-managed connection": {"networkmanager_state": {"stdout": "u 70", "rc": 0}},
            "no NetworkManager": {"networkmanager_state": {"stdout": "", "rc": 1}},
            "new PackageKit": {"version": "1.3.7-1"},
            "unsupported architecture": {"architecture": "x86_64"},
            "additional administrator drop-in": {"admin_drop_in": "/etc/systemd/system/custom.conf"},
        }.items():
            with self.subTest(reason=reason):
                self.state = {**original, **changes}
                self.assertIn("changed=0", self.reconcile())
                self.assertFalse(self.drop_in.exists())

    def test_removes_only_the_managed_file_when_no_longer_needed(self):
        self.reconcile()
        neighbor = self.drop_in.with_name("90-admin.conf")
        neighbor.write_text("[Service]\nNice=5\n")
        self.state["version"] = "1.3.7-1"
        self.reconcile()
        self.assertFalse(self.drop_in.exists())
        self.assertEqual(neighbor.read_text(), "[Service]\nNice=5\n")
        self.assertIn("changed=0", self.reconcile())
        self.assertEqual(self.log.read_text().count("systemctl daemon-reload"), 2)

        self.drop_in.write_text("[Service]\nNice=10\n")
        self.state["version"] = "1.2.8-2ubuntu1.5"
        self.assertIn("changed=0", self.reconcile())
        self.state["networkmanager_state"] = {"stdout": "u 70", "rc": 0}
        self.assertIn("changed=0", self.reconcile())
        self.assertEqual(self.drop_in.read_text(), "[Service]\nNice=10\n")

    def test_preserves_manual_unit_and_unfamiliar_vendor_command(self):
        self.vendor_unit.write_text("[Service]\nExecStart=/usr/libexec/packagekitd " + chr(92) + "\n  --backend=apt\n")
        self.assertIn("changed=0", self.reconcile())
        self.assertFalse(self.drop_in.exists())

        self.vendor_unit.write_text(f"[Service]\n{self.vendor_line}\n")
        self.drop_in.parent.mkdir()
        administrator_file = self.root / "administrator.conf"
        administrator_file.write_text("# Managed by HEI for PackageKit connectivity\n[Service]\nNice=5\n")
        self.drop_in.symlink_to(administrator_file)
        self.assertIn("changed=0", self.reconcile())
        self.state["networkmanager_state"] = {"stdout": "u 70", "rc": 0}
        self.assertIn("changed=0", self.reconcile())
        self.assertTrue(self.drop_in.is_symlink())
        self.assertIn("Nice=5", administrator_file.read_text())

    def test_inactive_networkmanager_makes_the_override_unnecessary(self):
        self.reconcile()
        self.state["networkmanager_state"] = {"stdout": "", "rc": 1}
        self.assertIn("changed=0", self.reconcile())
        self.assertTrue(self.drop_in.is_file())
        self.state["networkmanager_service"] = "inactive"
        self.reconcile()
        self.assertFalse(self.drop_in.exists())


if __name__ == "__main__":
    unittest.main()
