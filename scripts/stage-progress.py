"""Render the stage runner's command output and structured Ansible events."""

import argparse
import json
import os
import re
import selectors
import signal
import sys
import time
from pathlib import Path


PROVISIONING = {
    "platform": "Platform",
    "configuration": "Configuration",
    "base": "Base system",
    "storage": "Persistent storage",
    "security": "Security",
    "docker": "Docker",
    "tailscale": "Tailscale",
    "samba": "Samba",
    "cockpit": "Cockpit",
    "backup": "Backup",
    "firewall": "Service firewall",
    "readiness": "Runtime verification",
}
OLD_STATS = re.compile(r"^Changed(?: tasks)?: (\d+)\s+\|?\s*Warnings: (\d+)\s+\|?\s*Failed: (\d+)$")
DIAGNOSTIC = re.compile(
    r"^(?:\[(?:WARN(?:ING)?|DEPRECATION WARNING|FAIL|ERROR)\]|"
    r"(?:warning|error|fatal|failed):\s|ERROR!\s|[WE]:\s)", re.IGNORECASE
)
CONTROL = re.compile(r"[^\x20-\x7e]")


def provisioning_stages(component):
    if component == "all":
        return list(PROVISIONING)[:-1]
    stages = ["platform", "configuration", component]
    if component in {"security", "cockpit", "samba", "tailscale"}:
        stages.append("firewall")
    if component == "docker":
        stages.append("readiness")
    return stages


class Progress:
    def __init__(self, args):
        self.args = args
        self.plan = args.plan.split(",")
        self.plan = [part for part in self.plan if part]
        self.finished = dict.fromkeys(args.completed.split(",") if args.completed else (), "OK")
        self.skipped = set(args.disabled.split(",")) if args.disabled else set()
        self.names = {}
        self.expanded = args.component and "Bootstrap" in self.plan
        if self.expanded:
            self.names.update(PROVISIONING)
            index = self.plan.index("Bootstrap")
            self.plan[index:index + 1] = provisioning_stages(args.component)
            if "Bootstrap" in self.finished:
                self.finished.update(dict.fromkeys(provisioning_stages(args.component), "OK"))
        if args.state.exists():
            self.finished.update(json.loads(args.state.read_text(encoding="utf-8")))
        self.finished.update(dict.fromkeys(self.skipped, "SKIP"))
        self.current = None
        self.task = ""
        self.started_at = time.monotonic() - args.elapsed
        self.rows = 0
        self.size = None
        self.compact = False
        self.last_frame = ()
        self.stats = None
        self.legacy_stats = None
        self.interactive = (
            sys.stdout.isatty() and sys.stderr.isatty() and not args.verbose
            and not os.environ.get("CI") and os.environ.get("TERM", "dumb") not in {"dumb", "unknown"}
        )

    def elapsed(self):
        elapsed = int(time.monotonic() - self.started_at)
        minutes, seconds = divmod(elapsed, 60)
        return f"{minutes:02}:{seconds:02}"

    def label(self, stage):
        return self.names.get(stage, stage)

    def clear(self):
        if self.rows:
            sys.stdout.write("\r\033[K" + "\033[1A\r\033[K" * (self.rows - 1))
            sys.stdout.flush()
        self.rows = 0

    def message(self, message, *, error=False):
        self.clear()
        print(message, file=sys.stderr if error else sys.stdout, flush=True)
        self.last_frame = ()

    def draw(self):
        if not self.interactive or self.current is None:
            return
        try:
            size = os.get_terminal_size(sys.stdout.fileno())
            if size.columns == 0 or size.lines == 0:
                size = os.terminal_size((80, 24))
        except OSError:
            self.interactive = False
            return
        if self.size is not None and self.size != size:
            # Discard relative cursor positions after the terminal reflows rows.
            sys.stdout.write("\r\033[K")
            self.rows = 0
            self.compact = True
        self.size = size
        if size.columns < 8 or size.lines < 2:
            self.clear()
            return
        total = len(self.plan)
        done = sum(stage in self.finished for stage in self.plan)
        percent = min(99, 100 * done // max(1, total))
        frame = "|/-"[int(time.monotonic() * 5) % 3]
        stage = self.label(self.current)
        role, separator, task_name = self.task.partition(": ")
        activity = task_name if separator and role.casefold() == stage.casefold() else self.task
        task = f" {activity}" if activity else ""
        if self.compact or size.lines < total + 6 or size.columns < 42:
            prefix = f"{frame} {percent}% {self.elapsed()} "
            lines = [f"{prefix}{stage}{task}"]
        else:
            fill = percent // 5
            lines = [
                f"  [{self.finished.get(item, 'RUN' if item == self.current else '....'):4}] {self.label(item)}"
                for item in self.plan
            ]
            lines.extend((
                f"  {frame} {stage}{': ' + activity if activity else ''}",
                f"  [{'#' * fill}{'-' * (20 - fill)}] {percent}%  {done}/{total} stages  Elapsed {self.elapsed()}",
            ))
        frame_lines = tuple(line[: size.columns - 1] for line in lines)
        if self.last_frame != frame_lines:
            self.clear()
            sys.stdout.write("\n".join(frame_lines))
            sys.stdout.flush()
            self.rows = len(frame_lines)
            self.last_frame = frame_lines

    def start(self, stage):
        if stage == self.current or stage not in self.plan:
            return
        if self.current and self.current not in self.finished:
            self.complete(self.current)
        self.current = stage
        self.task = ""
        if not self.interactive:
            self.message(f"[RUN] {self.label(stage)}")

    def complete(self, stage, skipped=False):
        if stage in self.finished:
            return
        self.finished[stage] = "SKIP" if skipped else "OK"
        label = self.label(stage)
        if skipped:
            reason = "disabled or inapplicable"
            if stage in {"security", "tailscale", "samba", "cockpit", "backup"}:
                reason = "disabled in configuration; existing service state preserved"
            self.message(f"[SKIP] {label} - {reason}")
        elif not self.interactive or stage != self.args.stage:
            self.message(f"[OK] {label}")

    def event(self, record):
        if not isinstance(record, list) or len(record) != 2:
            raise ValueError("Invalid Ansible event envelope")
        kind, value = record
        if kind == "stats":
            if not isinstance(value, list) or len(value) != 3 or any(type(item) is not int or item < 0 for item in value):
                raise ValueError("Invalid Ansible statistics")
        elif kind not in ("stage", "skip", "task") or not isinstance(value, str):
            raise ValueError("Invalid Ansible event")
        if kind == "stage":
            self.start(value)
        elif kind == "skip" and value in self.plan:
            self.complete(value, skipped=True)
        elif kind == "task":
            self.task = CONTROL.sub("?", value)
        elif kind == "stats":
            self.stats = value

    def line(self, line, log):
        log.write(line + "\n")
        if match := OLD_STATS.match(line):
            self.legacy_stats = [int(value) for value in match.groups()]
            return
        error = bool(DIAGNOSTIC.match(line))
        if error or self.args.verbose or self.args.native or line.startswith(("[OK]", "[CHANGED]", "[SKIP]")):
            self.message(line, error=error)

    def run(self):
        args = self.args
        self.start(args.stage)
        with (
            args.events.open("rb") as events,
            args.log.open("a", encoding="utf-8", buffering=1) as log,
            selectors.DefaultSelector() as selector,
        ):
            selector.register(sys.stdin, selectors.EVENT_READ)
            buffer = b""
            event_buffer = b""
            warned_invalid_event = False
            os.set_blocking(sys.stdin.fileno(), False)
            while True:
                done = args.status.exists()
                if not done:
                    selector.select(0.1)
                while True:
                    try:
                        chunk = os.read(sys.stdin.fileno(), 65536)
                    except BlockingIOError:
                        break
                    if not chunk:
                        break
                    buffer += chunk
                    while b"\n" in buffer:
                        line, buffer = buffer.split(b"\n", 1)
                        self.line(line.decode("utf-8", errors="replace"), log)
                event_buffer += events.read()
                while b"\n" in event_buffer:
                    record, event_buffer = event_buffer.split(b"\n", 1)
                    try:
                        self.event(json.loads(record))
                    except (ValueError, RecursionError):
                        if not warned_invalid_event:
                            self.line("[WARN] Malformed Ansible progress event ignored.", log)
                            warned_invalid_event = True
                if done:
                    if event_buffer and not warned_invalid_event:
                        self.line("[WARN] Incomplete Ansible progress event ignored.", log)
                    break
                self.draw()
            if buffer:
                self.line(buffer.decode("utf-8", errors="replace"), log)
        status = int(args.status.read_text(encoding="ascii"))
        if status == 0 and self.current:
            if self.expanded and args.stage == "Bootstrap":
                self.complete(self.current)
            else:
                self.finished[self.current] = "OK"
        self.clear()
        args.state.write_text(json.dumps(self.finished), encoding="utf-8")
        if status == 0 and all(stage in self.finished for stage in self.plan):
            total = len(self.plan)
            args.state.with_name("progress").write_text(
                f"Progress: 100% | {total}/{total} stages processed\n", encoding="ascii",
            )
        statistics = self.stats or self.legacy_stats
        if statistics is not None:
            args.statistics.write_text(" ".join(map(str, statistics)) + "\n", encoding="ascii")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("events", "log", "status", "state", "statistics"):
        parser.add_argument(name, type=Path)
    for name in ("plan", "completed", "disabled", "stage", "component"):
        parser.add_argument(name)
    parser.add_argument("elapsed", type=int)
    parser.add_argument("--verbose", action="store_true")
    parser.add_argument("--native", action="store_true")
    progress = Progress(parser.parse_args())

    def interrupt(signum, _frame):
        raise SystemExit(128 + signum)

    for sig in (signal.SIGINT, signal.SIGTERM, signal.SIGHUP):
        signal.signal(sig, interrupt)
    try:
        progress.run()
    finally:
        progress.clear()


if __name__ == "__main__":
    main()
