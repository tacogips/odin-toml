#!/usr/bin/env python3
"""Run `raven verify --jobs 1` with a hard per-part timeout.

A timeout stops Raven and all of its descendants (including Lean in its own
process group), prints a clear 'no verdict' line, and exits 3.
"""

import os
import select
import shutil
import signal
import subprocess
import sys
import time


def resolve_raven() -> str:
    env_bin = os.environ.get("RAVEN_BIN", "").strip()
    if env_bin:
        if os.path.isfile(env_bin) and os.access(env_bin, os.X_OK):
            return env_bin
        print(f"error: RAVEN_BIN is not an executable file: {env_bin}", file=sys.stderr)
        sys.exit(2)
    found = shutil.which("raven")
    if found:
        return found
    print("error: raven not found; set RAVEN_BIN or put raven on PATH", file=sys.stderr)
    sys.exit(2)


def descendants(pid: int) -> list[int]:
    """Collect pid and all descendant pids (Raven spawns some children in new process groups)."""
    res = subprocess.run(
        ["ps", "-axo", "pid=,ppid="],
        capture_output=True,
        text=True,
    )
    children: dict[int, list[int]] = {}
    for line in res.stdout.splitlines():
        parts = line.split()
        if len(parts) == 2 and parts[0].isdigit() and parts[1].isdigit():
            c, p = int(parts[0]), int(parts[1])
            children.setdefault(p, []).append(c)
    todo, seen = [pid], []
    while todo:
        cur = todo.pop()
        seen.append(cur)
        todo.extend(children.get(cur, ()))
    return seen


def main() -> int:
    if len(sys.argv) < 2:
        print("usage: formal.py LIMIT_SECONDS [raven verify args...]", file=sys.stderr)
        return 2
    limit = float(sys.argv[1])
    raven_bin = resolve_raven()

    env = dict(os.environ)
    env.setdefault("RAVEN_VERIFY_SLOT_DIR", os.path.expanduser("~/.cache/raven/verify-slots"))
    env.setdefault("RAVEN_VEIL_CACHE_GB", "8")

    # Ensure .raven output storage and the gitignored quint-odin/ replay import directory exist.
    init_run = subprocess.Popen(
        [raven_bin, "init"],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        start_new_session=True,
        env=env,
    )
    assert init_run.stdout is not None
    init_deadline = time.monotonic() + limit
    init_chunks: list[bytes] = []
    while True:
        left = init_deadline - time.monotonic()
        ready = left > 0 and bool(select.select([init_run.stdout], [], [], left)[0])
        if not ready:
            pids = descendants(init_run.pid)
            for p in pids:
                try:
                    os.kill(p, signal.SIGKILL)
                except ProcessLookupError:
                    pass
            init_run.wait()
            print(f"no verdict: raven init took longer than {limit:.0f} s ({len(pids)} processes stopped)", flush=True)
            return 3
        chunk = os.read(init_run.stdout.fileno(), 65536)
        if not chunk:
            init_rc = init_run.wait()
            if init_rc != 0:
                sys.stdout.write(b"".join(init_chunks).decode(errors="replace"))
                sys.stdout.flush()
                return init_rc
            break
        init_chunks.append(chunk)

    run = subprocess.Popen(
        [raven_bin, "verify", "--jobs", "1", *sys.argv[2:]],
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
        start_new_session=True,
        env=env,
    )
    assert run.stdout is not None

    last = time.monotonic()
    while True:
        left = last + limit - time.monotonic()
        ready = left > 0 and bool(select.select([run.stdout], [], [], left)[0])
        if not ready:
            pids = descendants(run.pid)
            for p in pids:
                try:
                    os.kill(p, signal.SIGKILL)
                except ProcessLookupError:
                    pass
            run.wait()
            print(
                f"no verdict: the part after the last line took longer than {limit:.0f} s "
                f"({len(pids)} processes stopped)",
                flush=True,
            )
            return 3
        data = os.read(run.stdout.fileno(), 65536)
        if not data:
            return run.wait()
        sys.stdout.write(data.decode(errors="replace"))
        sys.stdout.flush()
        last = time.monotonic()


if __name__ == "__main__":
    sys.exit(main())
