"""Isolated regression tests for the CLI presentation and Just launcher."""

from __future__ import annotations

import json
import fcntl
import os
import pty
import re
import select
import signal
import struct
import subprocess
import termios
import tempfile
import time
import unittest
from unittest import mock
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
RUNNER = ROOT / "scripts" / "run-stage.sh"
WRAPPER = ROOT / "scripts" / "just-wrapper.sh"


class StageRunnerTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory(prefix="hpi-cli-test-")
        self.root = Path(self.temp.name)
        self.logs = self.root / "logs"
        self.logs.mkdir(mode=0o700)

    def tearDown(self) -> None:
        self.temp.cleanup()

    def run_stage(self, *args: str, env: dict[str, str] | None = None) -> subprocess.CompletedProcess[str]:
        environment = os.environ.copy()
        environment.update({"CI": "1", "NO_COLOR": "1"})
        if env:
            environment.update(env)
        return subprocess.run(
            [str(RUNNER), "test", "false", str(ROOT), "--plan", "System,Bootstrap,Readiness,Tailscale", "--disabled", "Tailscale", "--log-root", str(self.logs), *args],
            text=True,
            capture_output=True,
            env=environment,
            check=False,
        )

    def test_stage_progress_logging_and_exit_status(self) -> None:
        result = self.run_stage(
            "--completed", "System",
            "--run", "Bootstrap", "--", "bash", "-c", "sleep .15; printf '[CHANGED] fixture\\n'",
            "--run", "Readiness", "--", "bash", "-c", "printf 'readiness passed\\n'",
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("[RUN] Bootstrap", result.stdout)
        self.assertNotIn("[PENDING] Bootstrap Readiness", result.stdout)
        self.assertIn("Tailscale disabled", result.stdout)
        self.assertIn("100% | 4/4 stages processed", result.stdout)
        self.assertIn("[CHANGED] fixture", result.stdout)
        self.assertIn("[OK] Readiness", result.stdout)
        self.assertNotIn("\x1b[", result.stdout + result.stderr)
        log_path = Path(re.search(r"Log: (\S+)", result.stdout).group(1))  # type: ignore[union-attr]
        self.assertEqual(log_path.stat().st_mode & 0o777, 0o600)
        self.assertIn("readiness passed", log_path.read_text())

    def test_failure_is_marked_and_exit_code_is_preserved(self) -> None:
        result = self.run_stage("--run", "Bootstrap", "--", "bash", "-c", "printf 'safe failure\\n' >&2; exit 23")
        self.assertEqual(result.returncode, 23)
        self.assertIn("Bootstrap failed", result.stdout + result.stderr)
        self.assertIn("exit 23", result.stderr)
        self.assertIn("safe failure", next(self.logs.glob("*.log")).read_text())

    def test_malformed_progress_events_preserve_command_output_and_status(self) -> None:
        result = self.run_stage(
            "--run", "Bootstrap", "--", "bash", "-c",
            'printf \'%s\\n\' \'["task",\' \'["task", 12]\' \'["stats", [-1, 0, 0]]\' '
            '>>"$HOME_EDGE_INFRA_PROGRESS_EVENTS"; printf "[WARN] underlying command failed\\n"; exit 19',
        )
        self.assertEqual(result.returncode, 19)
        output = result.stdout + result.stderr
        self.assertIn("underlying command failed", output)
        self.assertIn("Malformed Ansible progress event", output)
        self.assertNotIn("Traceback", output)

    def test_compact_dependencies_preserve_native_diagnostics(self) -> None:
        result = self.run_stage(
            "--run", "Bootstrap", "--", "bash", "-c",
            "printf '%s\\n' 'warning: fixture warning' 'error: cannot resolve fixture dependency' 'ERROR! fixture collection failure' 'routine informational line' >&2; exit 17",
        )
        self.assertEqual(result.returncode, 17)
        self.assertIn("warning: fixture warning", result.stderr)
        self.assertIn("error: cannot resolve fixture dependency", result.stderr)
        self.assertIn("ERROR! fixture collection failure", result.stderr)
        self.assertNotIn("routine informational line", result.stdout + result.stderr)
        self.assertIn("routine informational line", next(self.logs.glob("*.log")).read_text())

    def test_log_retention_removes_only_expired_log_files(self) -> None:
        expired = self.logs / "expired.log"
        retained = self.logs / "keep.txt"
        expired.write_text("old")
        retained.write_text("not an operation log")
        old_time = time.time() - 40 * 86400
        os.utime(expired, (old_time, old_time))
        result = self.run_stage("--run", "Bootstrap", "--", "true")
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse(expired.exists())
        self.assertTrue(retained.exists())

    def test_non_root_ci_uses_private_temporary_logs_without_sudo(self) -> None:
        result = subprocess.run(
            [str(RUNNER), "dependencies", "false", str(ROOT), "--plan", "Python", "--run", "Python", "--", "true"],
            text=True,
            capture_output=True,
            env={**os.environ, "CI": "1", "TMPDIR": str(self.root)},
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        log_path = Path(re.search(r"Log: (\S+)", result.stdout).group(1))  # type: ignore[union-attr]
        self.assertEqual(log_path.parent.stat().st_mode & 0o777, 0o700)
        self.assertEqual(log_path.parent.stat().st_uid, os.getuid())

    def test_failed_readiness_never_runs_release_activation_stage(self) -> None:
        active_pointer = self.root / "current"
        result = subprocess.run(
            [str(RUNNER), "update", "false", str(ROOT), "--plan", "Bootstrap,Readiness,Activation",
             "--log-root", str(self.logs), "--run", "Bootstrap", "--", "true",
             "--run", "Readiness", "--", "bash", "-c", "exit 19",
             "--run", "Activation", "--", "touch", str(active_pointer)],
            text=True,
            capture_output=True,
            env={**os.environ, "CI": "1"},
            check=False,
        )
        self.assertEqual(result.returncode, 19)
        self.assertIn("Readiness failed", result.stdout + result.stderr)
        self.assertFalse(active_pointer.exists())

    def test_arguments_with_spaces_and_verbose_output(self) -> None:
        result = subprocess.run(
            [str(RUNNER), "test", "true", str(ROOT), "--plan", "Bootstrap", "--log-root", str(self.logs),
             "--run", "Bootstrap", "--", "python3", "-c", "import sys; print(sys.argv[1])", "arg with spaces"],
            text=True,
            capture_output=True,
            env={**os.environ, "CI": "1"},
            check=False,
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("arg with spaces", result.stdout)

    def test_ascii_status_encoding_under_both_locales(self) -> None:
        for locale in ("C", "en_US.UTF-8"):
            with self.subTest(locale=locale):
                result = self.run_stage("--run", "Bootstrap", "--", "true",
                                        env={"TERM": "dumb", "LC_ALL": locale})
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertTrue(result.stdout.isascii(), result.stdout)
                self.assertNotIn("\033[", result.stdout + result.stderr)

    def test_terminal_cursor_is_restored_after_interrupt(self) -> None:
        for received, status in [(signal.SIGINT, 130), (signal.SIGTERM, 143), (signal.SIGHUP, 129)]:
            with self.subTest(received=received):
                self.assert_terminal_interrupt(received, status)

    def assert_terminal_interrupt(self, received, status) -> None:
        master, slave = pty.openpty()
        child_terminated = self.root / f"child-terminated-{received.name}"
        os.set_blocking(master, False)
        flags = fcntl.fcntl(master, fcntl.F_GETFL)
        fcntl.fcntl(master, fcntl.F_SETFL, flags | os.O_NONBLOCK)
        proc = subprocess.Popen(
            [str(RUNNER), "test", "false", str(ROOT), "--plan", "Bootstrap", "--log-root", str(self.logs),
             "--run", "Bootstrap", "--", "bash", "-c",
             'trap \'printf terminated > "$1"; exit 130\' TERM; printf "[WARN] child-ready\\n"; while :; do sleep .1; done',
             "child", str(child_terminated)],
            stdin=slave,
            stdout=slave,
            stderr=slave,
            env={**os.environ, "TERM": "xterm", "CI": "", "TMPDIR": str(self.root)},
            start_new_session=True,
        )
        os.close(slave)
        output = b""

        def read_output(timeout: float) -> bytes:
            if select.select([master], [], [], timeout)[0]:
                try:
                    return os.read(master, 4096)
                except (BlockingIOError, OSError):
                    return b""
            return b""

        try:
            deadline = time.monotonic() + 5
            while (b"child-ready" not in output or b"Elapsed" not in output) and proc.poll() is None and time.monotonic() < deadline:
                output += read_output(0.1)
            self.assertIn(b"child-ready", output)
            self.assertIn(b"Elapsed", output)
            proc.send_signal(received)
            deadline = time.monotonic() + 5
            while proc.poll() is None and time.monotonic() < deadline:
                output += read_output(0.1)
            proc.wait(timeout=max(0, deadline - time.monotonic()))
            while chunk := read_output(0):
                output += chunk
        finally:
            if proc.poll() is None:
                proc.kill()
                proc.wait()
            os.close(master)
        self.assertEqual(proc.returncode, status)
        self.assertNotIn(b"\x1b[?25l", output)
        self.assertIn(b"\r\x1b[K", output)
        self.assertNotIn(b"[0/1]", output)
        self.assertEqual(child_terminated.read_text(), "terminated")
        self.assertEqual(list(self.root.glob("hei-stage.*")), [])


    def test_live_progress_survives_a_narrow_resize_without_new_spinner_lines(self) -> None:
        master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 26, 90, 0, 0))
        gate = self.root / "complete-stage"
        program = """printf '%s\\n' '["task", "Checking fixture readiness"]' > "$HOME_EDGE_INFRA_PROGRESS_EVENTS"
while [[ ! -f "$1" ]]; do sleep .05; done"""
        proc = subprocess.Popen(
            ["bash", "-c", 'for ((i=0; i<30; i++)); do printf "Existing scrollback %d\\n" "$i"; done; exec "$@"', "_",
             str(RUNNER), "test", "false", str(ROOT), "--plan", "Readiness", "--log-root", str(self.logs),
             "--run", "Readiness", "--", "bash", "-c", program, "fixture", str(gate)],
            stdin=slave, stdout=slave, stderr=slave,
            env={**os.environ, "TERM": "xterm", "CI": "", "NO_COLOR": "1", "TMPDIR": str(self.root)},
        )
        self.addCleanup(os.close, master)
        self.addCleanup(os.close, slave)
        self.addCleanup(lambda: proc.kill() if proc.poll() is None else None)

        def read_until(needle: bytes) -> bytes:
            result = b""
            deadline = time.monotonic() + 8
            while needle not in result and time.monotonic() < deadline:
                if select.select([master], [], [], 0.1)[0]:
                    result += os.read(master, 4096)
            self.assertIn(needle, result)
            return result

        before_resize = read_until(b"Checking fixture readiness")
        self.assertIn(b"Existing scrollback 0\r\n", before_resize)
        self.assertIn(b"Existing scrollback 29\r\n", before_resize)
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack("HHHH", 12, 24, 0, 0))
        compact = read_until(b"% 00:")
        self.assertNotIn(b"\r\n", compact)
        self.assertNotIn(b"100%", compact)
        gate.touch()
        self.assertEqual(proc.wait(timeout=8), 0)
        final = read_until(b"100%")
        self.assertNotIn(b"\x1b[32m", final)
        output = before_resize + compact + final
        for control in (b"\x1b[2J", b"\x1b[3J", b"\x1b[?1049h", b"\x1bc"):
            self.assertNotIn(control, output)
        self.assertEqual(list(self.root.glob("hei-stage.*")), [])


class GlobalJustLauncherTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory(prefix="hpi-just-test-")
        self.root = Path(self.temp.name)
        self.native = self.root / "just-native"
        self.global_file = self.root / "global.just"
        self.capture = self.root / "args.json"
        self.native.write_text(
            "#!/usr/bin/env python3\n"
            "import json, os, pathlib, re, sys\n"
            "args=sys.argv[1:]\n"
            "if '--summary' in args:\n"
            " p=pathlib.Path(args[args.index('--justfile')+1])\n"
            " print(' '.join(re.findall(r'^([A-Za-z0-9_-]+)(?: [^:]*)?:$', p.read_text(), re.M)))\n"
            " raise SystemExit(0)\n"
            "pathlib.Path(os.environ['CAPTURE']).write_text(json.dumps(args))\n"
            "raise SystemExit(int(os.environ.get('NATIVE_EXIT','0')))\n"
        )
        self.native.chmod(0o755)
        self.global_file.write_text("bootstrap:\n    @true\ndeploy:\n    @true\n")
        wrapper_text = WRAPPER.read_text().replace(
            'readonly NATIVE_JUST="/usr/local/libexec/home-pi-infra/just-native"',
            f'readonly NATIVE_JUST="{self.native}"',
        ).replace(
            'readonly GLOBAL_JUSTFILE="/opt/home-pi-infra/current/justfile"',
            f'readonly GLOBAL_JUSTFILE="{self.global_file}"',
        )
        self.wrapper = self.root / "just"
        self.wrapper.write_text(wrapper_text)
        self.wrapper.chmod(0o755)
        self.env = {**os.environ, "CAPTURE": str(self.capture)}

    def tearDown(self) -> None:
        self.temp.cleanup()

    def invoke(self, cwd: Path, *args: str, exit_code: int = 0) -> list[str]:
        result = subprocess.run([str(self.wrapper), *args], cwd=cwd, env={**self.env, "NATIVE_EXIT": str(exit_code)}, check=False)
        self.assertEqual(result.returncode, exit_code)
        return json.loads(self.capture.read_text())

    def test_global_resolution_and_native_argument_exit_preservation(self) -> None:
        other = self.root / "other"
        other.mkdir()
        args = self.invoke(other, "bootstrap", "verbose=true", exit_code=37)
        self.assertEqual(args[:2], ["--justfile", str(self.global_file)])
        self.assertEqual(args[-2:], ["bootstrap", "verbose=true"])

    def test_local_priority_and_explicit_justfile(self) -> None:
        project = self.root / "project"
        project.mkdir()
        (project / "justfile").write_text("bootstrap:\n    @true\n")
        args = self.invoke(project, "bootstrap", "verbose=true")
        self.assertEqual(args, ["bootstrap", "verbose=true"])
        custom = self.root / "custom.just"
        custom.write_text("custom:\n    @true\n")
        args = self.invoke(project, "--justfile", str(custom), "custom")
        self.assertEqual(args, ["--justfile", str(custom), "custom"])

    def test_working_directory_option_selects_local_file(self) -> None:
        project = self.root / "selected"
        project.mkdir()
        (project / "Justfile").write_text("deploy:\n    @true\n")
        args = self.invoke(self.root, "--working-directory", str(project), "deploy")
        self.assertEqual(args, ["--working-directory", str(project), "deploy"])

    def test_global_recipes_are_declared_and_installer_orders_activation_last(self) -> None:
        justfile = (ROOT / "just/infrastructure.just").read_text()
        wrapper = WRAPPER.read_text()
        installer = (ROOT / "installer/main.sh").read_text()
        updater = (ROOT / "scripts/update.sh").read_text()
        for recipe in ("bootstrap", "deploy"):
            self.assertRegex(justfile, rf"(?m)^{recipe} verbose=\"false\":")
            self.assertIn(recipe, wrapper)
        bootstrap = installer.index("--run Bootstrap")
        readiness = installer.index("--run Readiness")
        activation = installer.index("--run Activation")
        self.assertLess(bootstrap, readiness)
        self.assertLess(readiness, activation)
        self.assertIn('installer_arguments+=(--reuse-installed-release)', updater)
        self.assertIn('installer_arguments+=(--verbose)', updater)
        self.assertIn('installer="$release_directory/install.sh"', updater)


class AnsibleCallbackTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory(prefix="hpi-ansible-test-")
        self.root = Path(self.temp.name)
        self.log = self.root / "ansible.log"
        self.log.touch(mode=0o600)

    def tearDown(self) -> None:
        self.temp.cleanup()

    def test_warning_no_log_failure_and_compact_summary_callbacks(self) -> None:
        os.environ["ANSIBLE_LOCAL_TEMP"] = str(self.root)
        os.environ["HOME_EDGE_INFRA_LOG_PATH"] = str(self.log)
        os.environ["HOME_EDGE_INFRA_VERBOSE"] = "0"
        os.environ["ANSIBLE_CALLBACK_PLUGINS"] = str(ROOT / "ansible/callback_plugins")
        from ansible.plugins.loader import callback_loader

        callback = callback_loader.get("home_edge_infra_compact")
        self.assertFalse(callback.get_option("display_ok_hosts"))
        self.assertFalse(callback.get_option("display_skipped_hosts"))
        callback._dump_results = lambda value: str(value)
        displayed: list[str] = []
        callback._display = mock.Mock()
        callback._display.display.side_effect = lambda line, **kwargs: displayed.append(line)

        class Task:
            def __init__(self, name="fixture unchanged task", no_log: bool = False) -> None:
                self.name = name
                self.no_log = no_log

            def get_name(self) -> str:
                return self.name

        class Result:
            task = Task()
            task_name = property(lambda self: self.task.get_name())
            result = {"changed": False, "warnings": ["fixture warning"]}
            warnings = ["fixture warning"]

            def is_changed(self):
                return bool(self.result.get("changed"))
            deprecations: list[str] = []

        handled: list[object] = []
        callback._handle_warnings_and_exception = handled.append
        callback.v2_runner_on_ok(Result())
        self.assertEqual(len(handled), 1)
        self.assertIsInstance(handled[0], Result)
        self.assertEqual(callback.warning_count, 1)
        callback.v2_runner_item_on_ok(Result())
        self.assertEqual(callback.warning_count, 1)
        self.assertIn("fixture unchanged task", self.log.read_text())

        class Host:
            @staticmethod
            def get_name() -> str:
                return "fixture-pi"

        class ChangedResult(Result):
            result = {"changed": True}
            _host = Host()
            task = Task("create fixture directory")

        callback.v2_runner_on_ok(ChangedResult())
        self.assertEqual(displayed, ["[CHANGED] create fixture directory"])
        callback.v2_playbook_on_task_start(Task(), False)
        self.assertEqual(displayed, ["[CHANGED] create fixture directory"])

        class SecretResult(Result):
            task = Task("secret task", no_log=True)
            result = {"changed": False, "secret": "CALLBACK_PRIVATE_SECRET"}
            warnings = []

        callback.v2_runner_on_ok(SecretResult())
        self.assertNotIn("CALLBACK_PRIVATE_SECRET", self.log.read_text())
        self.assertNotIn("secret task", self.log.read_text())

        class FailedResult(SecretResult):
            task = Task("fixture failure task")
            result = {"failed": True, "msg": "fixture failure diagnostics"}

        callback.v2_runner_on_failed(FailedResult())
        self.assertTrue(any("fixture failure diagnostics" in line for line in displayed))
        self.assertIn("fixture failure diagnostics", self.log.read_text())

        class SecretFailure(FailedResult):
            task = Task("redacted failure task", no_log=True)
            result = {"failed": True, "msg": "CALLBACK_PRIVATE_SECRET"}

        with mock.patch.object(type(callback).__mro__[1], "v2_runner_on_failed", return_value=None):
            callback.v2_runner_on_failed(SecretFailure())
        self.assertNotIn("CALLBACK_PRIVATE_SECRET", self.log.read_text())

        output: list[str] = []
        callback._display.display.side_effect = lambda line, **kwargs: output.append(line)

        class Stats:
            processed = {"localhost": None}

            @staticmethod
            def summarize(host: str) -> dict[str, int]:
                return {"changed": 2, "failures": 0, "unreachable": 0}

        callback.v2_playbook_on_stats(Stats())
        self.assertIn("Changed tasks: 2 | Warnings: 1 | Failed: 0", output)


if __name__ == "__main__":
    unittest.main()
