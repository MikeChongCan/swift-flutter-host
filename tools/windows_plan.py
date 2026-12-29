#!/usr/bin/env python3
"""Run swift build, restarting a Windows build that stops producing output while planning."""
import queue, re, subprocess, sys, threading, time

PLANNING = re.compile(rb"(?:^|[\r\n])\[(?:Computing dependencies|Provisioning|Pre-planning|Planning)")
BUILDING = re.compile(rb"(?:^|[\r\n])\[(?:Constructing [0-9]|Starting|\d)")
ERROR = re.compile(rb"\berror\s*:", re.IGNORECASE)
STOP_SECONDS = 3


def snapshot(timeout=STOP_SECONDS):
    """PID -> (parent PID, creation time). A PID alone can be reused after taskkill."""
    if sys.platform != "win32": return {}
    script = ("Get-CimInstance Win32_Process -Property ProcessId,ParentProcessId,CreationDate -ErrorAction Stop | "
              "ForEach-Object { '{0} {1} {2}' -f $_.ProcessId,$_.ParentProcessId,([long]$_.CreationDate.Ticks) }")
    try:
        data = subprocess.check_output(["powershell.exe", "-NoProfile", "-NonInteractive", "-Command", script],
                                       timeout=timeout)
        return {pid: (parent, born) for pid, parent, born in
                (map(int, line.split()) for line in data.splitlines())}
    except (OSError, subprocess.SubprocessError, ValueError) as error:
        print(f"Could not inspect the Swift build tree: {error}", file=sys.stderr, flush=True)
        return None


def descendants(tree, processes):
    # Keep exited parents in the tree so an orphaned grandchild is still found.
    while True:
        added = {pid: born for pid, (parent, born) in processes.items()
                 if parent in tree and pid not in tree and born >= tree[parent]
                 and (parent not in processes or processes[parent][1] == tree[parent])}
        if not added: break
        tree.update(added)
    return sorted(pid for pid, (_, born) in processes.items() if tree.get(pid) == born)


def tree_stopped(pid, before, deadline):
    tree = {pid: (before or {}).get(pid, (0, 0))[1]}
    descendants(tree, before or {})
    after = snapshot()
    if after is None: return True  # The diagnostic failed. Rely on the process handle and pipes.
    while True:
        live = descendants(tree, after)
        if not live:
            print(f"Swift build {pid} stopped. No surviving build processes.", file=sys.stderr, flush=True)
            return True
        remaining = deadline - time.monotonic()
        if remaining <= 0.1: break
        time.sleep(0.1)
        after = snapshot(remaining - 0.1)
        if after is None: break
    print(f"Swift build {pid} still has live processes {live}. Refusing to restart.",
          file=sys.stderr, flush=True)
    return False


def run(command, seconds=180, restarts=3, stdout=None, stderr=None):
    stdout = stdout if stdout is not None else sys.stdout.buffer
    stderr = stderr if stderr is not None else sys.stderr.buffer
    for attempt in range(restarts + 1):
        process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, bufsize=0)
        events = queue.Queue()

        def read_pipe(pipe, channel, events):
            try:
                while data := pipe.read(4096): events.put((channel, data))
            finally:
                pipe.close()
                events.put((channel, None))

        for channel, pipe in enumerate((process.stdout, process.stderr)):
            threading.Thread(target=read_pipe, args=(pipe, channel, events), daemon=True).start()

        planning, building, failed, killed, disarmed, closed = False, False, False, False, False, 0
        tails = [b"", b""]
        streams = (stdout, stderr)
        last_output = time.monotonic()
        deadline = None
        while closed < 2:
            timeout = max(0, seconds - (time.monotonic() - last_output)) if planning and not building and not disarmed else None
            if deadline is not None:
                timeout = max(0, deadline - time.monotonic())
                if not timeout:
                    print("Swift build output pipes did not close in time.", file=sys.stderr, flush=True)
                    break
            try:
                channel, data = events.get(timeout=timeout)
            except queue.Empty:
                if deadline is not None: continue
                if not events.empty(): continue
                # Check again after the snapshot. The build may have progressed
                # or exited normally while Windows was enumerating the tree.
                before = snapshot() if process.poll() is None else None
                if process.poll() is not None:
                    deadline = time.monotonic() + STOP_SECONDS
                    continue
                if not events.empty(): continue
                print(f"Swift build was silent for {seconds} seconds while planning; stopping it.", file=sys.stderr, flush=True)
                try:
                    result = subprocess.run(["taskkill", "/T", "/F", "/PID", str(process.pid)],
                                            check=False, timeout=STOP_SECONDS)
                    print(f"taskkill returned {result.returncode} for Swift build {process.pid}.",
                          file=sys.stderr, flush=True)
                except (OSError, subprocess.TimeoutExpired) as error:
                    print(f"taskkill failed: {error}", file=sys.stderr, flush=True)
                # taskkill can report failure for a child that already exited.
                # Reader threads keep draining both pipes while we wait.
                try:
                    process.wait(timeout=STOP_SECONDS)
                except subprocess.TimeoutExpired:
                    print(f"Stalled Swift build {process.pid} is still alive. Refusing to restart.",
                          file=sys.stderr, flush=True)
                    return 1
                deadline = time.monotonic() + STOP_SECONDS
                killed = True
                continue
            if data is None:
                closed += 1
                continue
            last_output = time.monotonic()
            streams[channel].write(data)
            streams[channel].flush()
            scan = tails[channel] + data
            if not planning and (start := PLANNING.search(scan)):
                # Before it, downloads show progress that looks like a build's: "[1/2189] Fetching swift-asn1".
                planning, tails, scan = True, [b"", b""], scan[start.start():]
            if planning and BUILDING.search(scan): building = True
            if ERROR.search(scan): failed = disarmed = True
            tails[channel] = scan[-128:]
        status = process.wait()
        if killed and not tree_stopped(process.pid, before, deadline): return 1
        if not killed or building or failed: return status
        if attempt == restarts:
            print(f"Swift build still stalled after {restarts} restarts.", file=sys.stderr, flush=True)
            return 124
        print(f"Restarting Swift build ({attempt + 1}/{restarts}).", file=sys.stderr, flush=True)
    return 124


if __name__ == "__main__":
    sys.exit(run(["swift", "build", *sys.argv[1:]]))
