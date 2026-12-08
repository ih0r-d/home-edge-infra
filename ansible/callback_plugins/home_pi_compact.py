"""Compact Ansible callback that preserves failures and warnings."""

DOCUMENTATION = r"""
  name: home_pi_compact
  type: stdout
  short_description: Compact Home Pi Infra task output
  version_added: '1.0'
  description:
    - Displays changed tasks, warnings, failures, and a concise execution summary.
  extends_documentation_fragment:
    - default_callback
    - result_format_callback
"""

import os
import stat
from datetime import datetime, timezone
from pathlib import Path

from ansible.plugins.callback.default import CallbackModule as DefaultCallback


class CallbackModule(DefaultCallback):
    CALLBACK_VERSION = 2.0
    CALLBACK_TYPE = "stdout"
    CALLBACK_NAME = "home_pi_compact"
    CALLBACK_NEEDS_WHITELIST = False

    def __init__(self):
        super().__init__()
        self.verbose_mode = os.environ.get("HOME_PI_INFRA_VERBOSE", "0") == "1"
        self.set_options(direct={
            "display_ok_hosts": self.verbose_mode,
            "display_skipped_hosts": self.verbose_mode,
        })
        self.warning_count = 0
        self.log_path = os.environ.get("HOME_PI_INFRA_LOG_PATH")
        if not self.log_path:
            log_dir = Path("/var/log/home-pi-infra")
            if log_dir.is_symlink():
                raise RuntimeError("Home Pi Infra log directory cannot be a symbolic link")
            log_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
            metadata = log_dir.lstat()
            if not stat.S_ISDIR(metadata.st_mode) or metadata.st_uid != 0 or metadata.st_mode & 0o022:
                raise RuntimeError("Home Pi Infra log directory must be root-owned and protected")
            os.chmod(log_dir, 0o711)
            cutoff = datetime.now(timezone.utc).timestamp() - 30 * 86400
            for old_log in log_dir.glob("ansible-*.log"):
                if old_log.stat().st_mtime < cutoff:
                    old_log.unlink()
            self.log_path = str(log_dir / f"ansible-{datetime.now(timezone.utc):%Y%m%dT%H%M%SZ}-{os.getpid()}.log")
        self._log("Ansible controller started")

    def _log(self, message):
        path = Path(self.log_path)
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600)
        with os.fdopen(fd, "a", encoding="utf-8") as log_file:
            log_file.write(f"{datetime.now(timezone.utc).isoformat()} {message}\n")

    @staticmethod
    def _result_data(result):
        return result.result if hasattr(result, "result") else result._result

    @staticmethod
    def _task_name(result):
        return result.task_name if hasattr(result, "task_name") else result._task.get_name()

    @staticmethod
    def _is_no_log(result, data):
        return bool(getattr(getattr(result, "task", None), "no_log", False) or data.get("_ansible_no_log", False))

    @staticmethod
    def _count_messages(result, data, name):
        messages = getattr(result, name, None) or data.get(name, [])
        return len(messages)

    def v2_playbook_on_task_start(self, task, is_conditional):
        self._log(f"TASK: {task.get_name().strip()}")
        if self.verbose_mode:
            return super().v2_playbook_on_task_start(task, is_conditional)

    def v2_runner_on_ok(self, result):
        data = self._result_data(result)
        if not self._is_no_log(result, data):
            self._log(f"OK changed={bool(data.get('changed', False))}: {self._task_name(result).strip()}")
        self.warning_count += self._count_messages(result, data, "warnings")
        self.warning_count += self._count_messages(result, data, "deprecations")
        if self.verbose_mode:
            return super().v2_runner_on_ok(result)
        self._handle_warnings_and_exception(result)
        if data.get("changed", False) and not self._is_no_log(result, data):
            host = result._host.get_name()
            self._display.display(f"changed: [{host}] {self._task_name(result).strip()}")

    def v2_runner_on_skipped(self, result):
        data = self._result_data(result)
        if not self._is_no_log(result, data):
            self._log(f"SKIPPED: {self._task_name(result).strip()}")
        if self.verbose_mode:
            return super().v2_runner_on_skipped(result)
        self.warning_count += self._count_messages(result, data, "warnings")
        self.warning_count += self._count_messages(result, data, "deprecations")
        self._handle_warnings_and_exception(result)

    def v2_playbook_on_stats(self, stats):
        if self.verbose_mode:
            return super().v2_playbook_on_stats(stats)
        hosts = stats.processed.keys()
        changed = sum(stats.summarize(host).get("changed", 0) for host in hosts)
        failures = sum(stats.summarize(host).get("failures", 0) for host in hosts)
        unreachable = sum(stats.summarize(host).get("unreachable", 0) for host in hosts)
        warnings = self.warning_count
        self._log(f"SUMMARY changed={changed} warnings={warnings} failed={failures + unreachable}")
        self._display.display(
            f"Changed: {changed}  Warnings: {warnings}  Failed: {failures + unreachable}",
        )

    def v2_runner_on_failed(self, result, ignore_errors=False):
        data = self._result_data(result)
        if not self._is_no_log(result, data):
            details = self._dump_results(data).replace("\n", " ")
            self._log(f"FAILED: {self._task_name(result).strip()} {details}")
        return super().v2_runner_on_failed(result, ignore_errors=ignore_errors)
