#!/usr/bin/env python3
"""Run a local macOS parity command under the corpus resource limits."""

import argparse
import os
from pathlib import Path
import re
import shutil
import signal
import subprocess
import sys
import time

GIB = 1 << 30
MIN_DISK_BYTES = 24 * GIB


def available_disk_bytes(path):
    if sys.platform == "darwin":
        # Foundation includes space macOS can reclaim on the volume receiving the writes.
        query = """function run(argv) {
            ObjC.import('Foundation');
            const url = $.NSURL.fileURLWithPath(argv[0]), value = Ref();
            if (!url.getResourceValueForKeyError(value, $.NSURLVolumeAvailableCapacityForImportantUsageKey, null))
                throw Error("volume capacity unavailable");
            return ObjC.unwrap(value[0]).toString();
        }"""
        try:
            answer = subprocess.check_output(
                ["/usr/bin/osascript", "-l", "JavaScript", "-e", query, str(Path(path).resolve())],
                text=True, timeout=5).strip()
            if answer.isascii() and answer.isdecimal():
                return int(answer)
        except (OSError, subprocess.SubprocessError):
            pass
    return shutil.disk_usage(path).free


def process_tree(rows, root):
    children = {}
    for pid, parent, rss in rows:
        children.setdefault(parent, []).append(pid)
    found = set()
    pending = [root]
    while pending:
        pid = pending.pop()
        if pid not in found:
            found.add(pid)
            pending.extend(children.get(pid, []))
    return [(pid, rss) for pid, _, rss in rows if pid in found]


def process_snapshot():
    lines = subprocess.check_output(["ps", "-axo", "pid=,ppid=,rss="], text=True)
    return [tuple(map(int, line.split())) for line in lines.splitlines() if line.strip()]


def signal_members(members, sig):
    for pid, _ in reversed(members):
        try: os.kill(pid, sig)
        except ProcessLookupError: pass


def stop_child(child):
    if child.poll() is not None:
        return
    try:
        # Include descendants that run outside the process group.
        signal_members(process_tree(process_snapshot(), child.pid), signal.SIGTERM)
    finally:
        try:
            os.killpg(child.pid, signal.SIGTERM)
        except ProcessLookupError:
            pass
        try:
            child.wait(timeout=10)
        except subprocess.TimeoutExpired:
            try:
                signal_members(process_tree(process_snapshot(), child.pid), signal.SIGKILL)
            finally:
                try:
                    os.killpg(child.pid, signal.SIGKILL)
                except ProcessLookupError:
                    pass
                child.wait()


def physical_memory_bytes():
    return int(subprocess.check_output(["sysctl", "-n", "hw.memsize"]))


def guarded(args, log, cwd, env):
    with log.open("xb") as stream:
        if available_disk_bytes(cwd) < MIN_DISK_BYTES:
            raise TimeoutError("host disk capacity below 24 GiB")
        physical_memory = physical_memory_bytes()
        child = subprocess.Popen(args, cwd=cwd, env=env, stdout=stream,
                                 stderr=subprocess.STDOUT, start_new_session=True)
        deadline = time.monotonic() + 86400
        try:
            while child.poll() is None:
                members = process_tree(process_snapshot(), child.pid)
                rss = sum(kib for _, kib in members) * 1024
                pressure = subprocess.check_output(["memory_pressure", "-Q"], text=True)
                pct = int(re.search(r"free percentage: (\d+)%", pressure)[1])
                if rss > 32*GIB or pct * physical_memory // 100 < 768*(1<<20) or available_disk_bytes(cwd) < MIN_DISK_BYTES:
                    raise TimeoutError("host capacity guard")
                if time.monotonic() >= deadline:
                    raise TimeoutError("24-hour guard")
                try: child.wait(timeout=3)
                except subprocess.TimeoutExpired: pass
            if child.returncode:
                raise ChildProcessError(f"{args[0]} exited {child.returncode}: {log}")
        finally:
            stop_child(child)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--cwd", type=Path, default=Path.cwd())
    parser.add_argument("--log", type=Path, required=True)
    parser.add_argument("command", nargs=argparse.REMAINDER)
    options = parser.parse_args()
    command = options.command
    if command[:1] == ["--"]:
        command = command[1:]
    if not command:
        parser.error("provide a command after --")
    if sys.platform != "darwin":
        parser.error("the local parity resource guard requires macOS")
    try:
        guarded(command, options.log, options.cwd, os.environ)
    except (OSError, subprocess.SubprocessError) as error:
        parser.exit(1, f"{error}\n")


if __name__ == "__main__":
    main()
