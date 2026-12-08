"""Compact Ansible callback that preserves failures and warnings."""

DOCUMENTATION = r"""
  name: home_edge_infra_compact
  type: stdout
  short_description: Compact Home Edge Infra task output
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
    CALLBACK_NAME = "home_edge_infra_compact"
    CALLBACK_NEEDS_WHITELIST = False

    def __init__(self):
        super().__init__()
        self.verbose_mode = os.environ.get("HOME_EDGE_INFRA_VERBOSE", "0") == "1"
        self.set_options(direct={
            "display_ok_hosts": self.verbose_mode,
            "display_skipped_hosts": self.verbose_mode,
        })
        self.warning_count = 0
        self.log_path = os.environ.get("HOME_EDGE_INFRA_LOG_PATH")
        if not self.log_path:
            log_dir = Path("/var/log/home-edge-infra")
            if log_dir.is_symlink():
                raise RuntimeError("Home Edge Infra log directory cannot be a symbolic link")
            log_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
            metadata = log_dir.lstat()
            if not stat.S_ISDIR(metadata.st_mode) or metadata.st_uid != 0 or metadata.st_mode & 0o022:
                raise RuntimeError("Home Edge Infra log directory must be root-owned and protected")
            cutoff = datetime.now(timezone.utc).timestamp() - 30 * 86400
            for old_log in log_dir.glob("ansible-*.log"):
                if old_log.stat().st_mtime < cutoff:
                    old_log.unlink()
            self.log_path = str(log_dir / f"ansible-{datetime.now(timezone.utc):%Y%m%dT%H%M%SZ}-{os.getpid()}.log")
        self._log("Ansible controller started")

    def _log(self, message):
        path = Path(self.log_path)
        fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND | os.O_NOFOLLOW, 0o600)
        with os.fdopen(fd, "a", encoding="utf-8") as log_file:
            metadata = os.fstat(log_file.fileno())
            if not stat.S_ISREG(metadata.st_mode) or metadata.st_uid != os.geteuid() or metadata.st_mode & 0o077:
                raise RuntimeError("The operation log must be a trusted private file")
            log_file.write(f"{datetime.now(timezone.utc).isoformat()} {message}\n")

    def v2_playbook_on_start(self, playbook):
        if self.verbose_mode:
            super().v2_playbook_on_start(playbook)

    def v2_playbook_on_play_start(self, play):
        self._log(f"PLAY: {play.get_name()}")
        if self.verbose_mode:
            super().v2_playbook_on_play_start(play)

    def v2_playbook_on_task_start(self, task, is_conditional):
        self._log(f"TASK: {task.get_name().strip()}")
        if self.verbose_mode:
            super().v2_playbook_on_task_start(task, is_conditional)

    def v2_playbook_on_handler_task_start(self, task):
        self._log(f"HANDLER: {task.get_name().strip()}")
        if self.verbose_mode:
            super().v2_playbook_on_handler_task_start(task)

    def v2_playbook_on_include(self, included_file):
        if self.verbose_mode:
            super().v2_playbook_on_include(included_file)

    def v2_runner_on_start(self, host, task):
        if self.verbose_mode:
            super().v2_runner_on_start(host, task)

    def v2_on_file_diff(self, result):
        # Ansible handles no_log before supplying these events.
        if self.verbose_mode:
            super().v2_on_file_diff(result)

    def _report(self, event, result, native, *, item=False, ignored=False):
        data = result.result
        hidden = bool(result.task.no_log or data.get("_ansible_no_log") or "censored" in data)
        task = result.task_name.strip()
        # Ansible provides an already censored result dictionary. Never inspect a
        # censored item's original task arguments or its uncensored metadata.
        has_items = bool("results" in data and result.task.loop)
        if not hidden:
            self._log(f"{event}: {task} {self._dump_results(data)}")
            self.warning_count += len(result.warnings) + len(result.deprecations)
        if self.verbose_mode:
            native()
            return

        if not hidden:
            self._handle_warnings_and_exception(result)
        if event in {"FAILED", "UNREACHABLE", "RETRY"} and not has_items:
            label = self._label(data, item, hidden)
            message = data.get("msg")
            detail = "details censored by no_log" if hidden else (
                message if isinstance(message, str) else "see the diagnostic log"
            )
            suffix = " (ignored)" if ignored else ""
            self._display.display(
                f"[FAIL] {task}{label}{suffix}: {detail}", stderr=True,
            )
        if event == "OK" and result.is_changed() and not has_items:
            label = self._label(data, item, hidden)
            self._display.display(f"[CHANGED] {task}{label}")

    def _label(self, data, item, hidden):
        if not item or hidden:
            return ""
        label = self._get_item_label(data)
        if not isinstance(label, (str, int, bool)):
            return ""
        label = " ".join(str(label).split())
        return f" ({label[:120]})"

    def v2_runner_on_ok(self, result):
        self._report("OK", result, lambda: super(CallbackModule, self).v2_runner_on_ok(result))

    def v2_runner_on_skipped(self, result):
        self._report("SKIPPED", result, lambda: super(CallbackModule, self).v2_runner_on_skipped(result))

    def v2_runner_on_failed(self, result, ignore_errors=False):
        self._report("FAILED", result, lambda: super(CallbackModule, self).v2_runner_on_failed(result, ignore_errors),
                     ignored=ignore_errors)

    def v2_runner_on_unreachable(self, result):
        self._report("UNREACHABLE", result, lambda: super(CallbackModule, self).v2_runner_on_unreachable(result))

    def v2_runner_item_on_ok(self, result):
        self._report("OK", result, lambda: super(CallbackModule, self).v2_runner_item_on_ok(result), item=True)

    def v2_runner_item_on_skipped(self, result):
        self._report("SKIPPED", result, lambda: super(CallbackModule, self).v2_runner_item_on_skipped(result), item=True)

    def v2_runner_item_on_failed(self, result):
        self._report("FAILED", result, lambda: super(CallbackModule, self).v2_runner_item_on_failed(result), item=True)

    def v2_runner_retry(self, result):
        self._report("RETRY", result, lambda: super(CallbackModule, self).v2_runner_retry(result))

    def v2_playbook_on_stats(self, stats):
        results = [stats.summarize(host) for host in stats.processed]
        changed = sum(result["changed"] for result in results)
        failed = sum(result["failures"] + result["unreachable"] for result in results)
        summary = f"Changed: {changed} | Warnings: {self.warning_count} | Failed: {failed}"
        if self.verbose_mode:
            super().v2_playbook_on_stats(stats)
        self._display.display(summary)
