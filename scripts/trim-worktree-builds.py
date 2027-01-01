"""Bound the inactive SwiftPM output directories left by local validation."""

import fcntl
import os
from pathlib import Path
import shutil
import sys
import time


RETAIN = 3
# The export and port commands return paths that callers use after the build.
GRACE_SECONDS = 6 * 60 * 60


def trim(common, current):
    worktrees = common.resolve() / "worktrees"
    if worktrees.is_symlink() or not worktrees.is_dir():
        return
    cutoff = time.time() - GRACE_SECONDS
    candidates = []
    for entry in worktrees.iterdir():
        build = entry / "swifttla-product-cache" / ".build"
        out = build / "out"
        lock = entry / "swifttla-product-cache.advisory.lock"
        try:
            if not out.is_dir() or out.resolve(strict=True) != out or not (entry / "gitdir").is_file():
                continue
            tag = build / "CACHEDIR.TAG"
            if not tag.is_file() or tag.is_symlink() or not lock.is_file() or lock.is_symlink():
                continue
            with tag.open("rb") as marker:
                if marker.readline(64).strip() != b"Signature: 8a477f597d28d172789f06886806bc55":
                    continue
            candidates.append((max(lock.stat().st_mtime, out.stat().st_mtime), lock, out))
        except OSError:
            continue  # Another worktree can disappear during the scan.

    for last_use, lock, out in sorted(candidates, reverse=True)[RETAIN:]:
        if last_use >= cutoff or lock.parent == current:
            continue
        try:
            with os.fdopen(os.open(lock, os.O_RDONLY | os.O_NOFOLLOW), "rb") as handle:
                fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
                # Recheck after locking. A peer may have started and finished since the scan.
                if (os.fstat(handle.fileno()).st_mtime >= cutoff or out.stat().st_mtime >= cutoff
                        or out.resolve(strict=True) != out):
                    continue
                shutil.rmtree(out)
                print(f"local-validation: removed inactive build outputs at {out}", file=sys.stderr)
        except (FileNotFoundError, BlockingIOError):
            continue
        except OSError as error:
            print(f"local-validation: could not trim {out}: {error}", file=sys.stderr)


if __name__ == "__main__":
    trim(Path(sys.argv[1]), Path(sys.argv[2]).resolve())
