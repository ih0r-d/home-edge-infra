"""Exercise the installed dispatcher and completion without a managed host."""

import fcntl
import os
import pty
import select
import shlex
import termios
import time
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
PRIMARY = "apply doctor status logs update rollback login backup".split()


class HeiCompletionTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory(prefix="hei-completion-")
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()
        self.release = self.root / "releases/0.1.7"
        self.release.mkdir(parents=True)
        self.active = self.root / "current"
        self.active.symlink_to(self.release)
        shutil.copytree(ROOT / "scripts", self.release / "scripts")
        shutil.copytree(ROOT / "installer", self.release / "installer")
        shutil.copy(ROOT / "VERSION", self.release)
        shutil.copy(ROOT / "install.sh", self.release)
        (self.release / "justfile").touch()
        (self.release / ".release.sha256").touch()
        self.marker = self.root / "just-called"
        native = self.root / "just"
        native.write_text(f'#!/bin/sh\nprintf "%s\\n" "$@" > "{self.marker}"\n')
        native.chmod(0o755)
        self.hei = self.root / "hei"
        self.hei.write_text((ROOT / "scripts/hei.sh").read_text()
                            .replace("/opt/home-edge-infra/current", str(self.active))
                            .replace("/usr/local/bin/just", str(native))
                            .replace('TRUST_ROOT="/"', f'TRUST_ROOT="{self.root}"')
                            .replace("TRUST_UID=0", f"TRUST_UID={os.geteuid()}"))
        self.hei.chmod(0o755)
        self.bash_file = self.root / "hei.bash"
        self.zsh_file = self.root / "_hei"
        for path in (self.bash_file, self.zsh_file):
            path.write_text((ROOT / "scripts" / path.name).read_text()
                            .replace("/opt/home-edge-infra/current", str(self.active))
                            .replace("/usr/local/bin/hei", str(self.hei)))
        self.env = {**os.environ, "PATH": f"{self.root}:{os.environ['PATH']}"}

    def invoke(self, *args):
        return subprocess.run([str(self.hei), *args], env=self.env,
                              capture_output=True, text=True, timeout=8, check=False)

    def bash(self, *words):
        script = (
            'source "$1"; shift; COMP_WORDS=("$@"); COMP_CWORD=$(($# - 1)); '
            '_hei_complete; printf "%s\\n" "${COMPREPLY[@]}"'
        )
        result = subprocess.run(["bash", "-c", script, "fixture", str(self.bash_file), *words],
                                env=self.env, capture_output=True, text=True, timeout=8)
        self.assertEqual(result.returncode, 0, result.stderr)
        return result.stdout.split()

    def test_help_and_rejection_without_just(self):
        for command in [(), ("--help",), ("--list",)]:
            output = self.invoke(*command)
            self.assertEqual(output.returncode, 0, output.stderr)
            commands = output.stdout.split("Commands:\n")[1].split("\n\n")[0]
            self.assertEqual([line.split()[0] for line in commands.splitlines()], PRIMARY)
        for command in PRIMARY:
            result = self.invoke(command, "--help")
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertIn(f"Usage: hei {command}", result.stdout)
            self.assertIn("Privileges:", result.stdout)
        self.assertEqual(self.invoke("--version").stdout.strip(), (ROOT / "VERSION").read_text().strip())
        for args in [("apply",), ("update",), ("apply", "unknown"), ("check",), ("deploy-tasks",),
                     ("release-publish",), ("status", "docker"), ("doctor", "docker"),
                     ("logs", "backup", "--lines", '5"; touch unexpected'), ("--help", "apply"),
                     ("update", "1.0.0-01"), ("login", "samba", "--username", "-x")]:
            self.assertEqual(self.invoke(*args).returncode, 2, args)
        if os.geteuid() != 0:
            for args in [("apply", "cockpit"), ("doctor",), ("bootstrap",), ("deploy",),
                         ("update", "0.1.7"), ("rollback", "0.1.6"), ("login", "samba"), ("backup", "run")]:
                result = self.invoke(*args)
                self.assertEqual(result.returncode, 1, args)
                self.assertIn("requires root privileges", result.stderr)
                self.assertIn(f"sudo hei {' '.join(args)}", result.stderr)
        self.assertFalse(self.marker.exists())

    def test_rejects_unsafe_bootstrap_before_loading_deployment_metadata(self):
        installer = self.release / "install.sh"
        installer.chmod(0o666)
        result = self.invoke("version")
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn("deployment metadata", result.stderr)

    def test_version_does_not_load_rollback_policy(self):
        (self.release / "installer/lifecycle.sh").unlink()
        result = self.invoke("--version")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.strip(), (ROOT / "VERSION").read_text().strip())

    def test_bash_completion_and_active_release_compatibility(self):
        self.assertEqual(self.bash("hei", ""), PRIMARY)
        self.assertEqual(self.bash("hei", "apply", ""), "all docker cockpit tailscale samba backup security".split())
        self.assertEqual(self.bash("hei", "logs", "backup", "--"), ["--help", "--lines"])
        self.assertEqual(self.bash("hei", "logs", "backup", "--lines", ""), [])
        self.assertEqual(self.bash("hei", "login", "samba", "--u"), ["--username"])
        self.assertEqual(self.bash("sudo", "-n", "hei", "login", ""), ["tailscale", "samba"])
        older = self.release.with_name("0.1.6")
        older.mkdir()
        (older / "VERSION").write_text("0.1.6\n")
        (older / ".release.sha256").touch()
        self.assertEqual(self.bash("hei", "rollback", ""), [])
        self.active.unlink()
        self.active.symlink_to(older)
        self.assertEqual(self.bash("hei", ""), [])
        self.active.unlink()
        self.active.symlink_to(self.release)
        self.assertEqual(self.bash("hei", "backup", ""), ["run"])
        self.assertFalse(self.marker.exists())

    def test_malformed_arguments_stop_before_just(self):
        for args in [
            ("",), ("doctor", ""), ("status", "cockpit tailscale"), ("apply", "all docker"),
            ("apply", "docker", "--verbose", "--verbose"),
            ("update", "0.1.7", "verbose=false", "--verbose"),
            ("logs", "cockpit", "--lines", "10", "--lines", "20"),
            ("cockpit-logs", ""), ("samba-password", ""),
            ("login", "samba", "--username", ""), ("status", "cockpit", "tail"),
        ]:
            with self.subTest(args=args):
                self.assertEqual(self.invoke(*args).returncode, 2)
                self.assertFalse(self.marker.exists())

    def assert_interactive_completion(self, shell, options, init):
        master, slave = pty.openpty()
        def attach_terminal():
            os.setsid()
            fcntl.ioctl(0, termios.TIOCSCTTY, 0)

        proc = subprocess.Popen([shell, *options], env={**self.env, "TERM": "xterm"},
                                stdin=slave, stdout=slave, stderr=slave, preexec_fn=attach_terminal)
        try:
            def expect(marker):
                output = b""
                deadline = time.monotonic() + 7
                while marker not in output and time.monotonic() < deadline:
                    if select.select([master], [], [], 0.1)[0]:
                        output += os.read(master, 4096)
                self.assertIn(marker, output)

            os.write(master, (init + r"; printf '\nHEI-READY\n'" + "\n").encode())
            expect(b"\r\nHEI-READY\r\n")
            os.write(master, b"hei apply cock\t")
            expect(b"pit")
            self.assertFalse(self.marker.exists())
        finally:
            if proc.poll() is None:
                proc.terminate()
                try:
                    proc.wait(timeout=3)
                except subprocess.TimeoutExpired:
                    proc.kill()
                    proc.wait(timeout=3)
            os.close(master)
            os.close(slave)

    def test_bash_interactive_tab_completion(self):
        init = f"source {shlex.quote(str(self.bash_file))}"
        self.assert_interactive_completion("bash", ["--noprofile", "--norc", "-i"], init)

    @unittest.skipUnless(shutil.which("zsh"), "Zsh is unavailable")
    def test_zsh_interactive_tab_completion(self):
        init = f"fpath=({shlex.quote(str(self.zsh_file.parent))} $fpath); autoload -Uz compinit; compinit -D -i"
        self.assert_interactive_completion("zsh", ["-f", "-i"], init)

    @unittest.skipUnless(shutil.which("zsh"), "Zsh is unavailable")
    def test_zsh_registered_completion_function(self):
        result = subprocess.run(
            ["zsh", "-f", "-c",
             'fpath=("$1" $fpath); autoload -Uz compinit; compinit -D -i; '
             '[[ "$_comps[hei]" == _hei ]] || exit 3; '
             'words=(hei login ""); CURRENT=3; PREFIX=""; '
             'compadd() { [[ "$1" == -a ]] && print -rl -- "${candidates[@]}"; }; _hei',
             "fixture", str(self.zsh_file.parent)],
            env=self.env, capture_output=True, text=True, timeout=12,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(result.stdout.splitlines(), ["tailscale", "samba"])
        self.assertFalse(self.marker.exists())
