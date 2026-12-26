#!/usr/bin/env python3
"""Run swift build, restarting a Windows build that stops producing output while planning."""
import queue, re, subprocess, sys, threading, time

PLANNING = re.compile(rb"(?:^|[\r\n])\[(?:Computing dependencies|Provisioning|Pre-planning|Planning)")
BUILDING = re.compile(rb"(?:^|[\r\n])\[(?:Constructing [0-9]|Starting|\d)")
ERROR = re.compile(rb"\berror\s*:", re.IGNORECASE)


def run(command, seconds=180, restarts=3, stdout=None, stderr=None):
    stdout = stdout if stdout is not None else sys.stdout.buffer
    stderr = stderr if stderr is not None else sys.stderr.buffer
    for attempt in range(restarts + 1):
        process = subprocess.Popen(command, stdout=subprocess.PIPE, stderr=subprocess.PIPE, bufsize=0)
        events = queue.Queue()

        def read_pipe(pipe, channel):
            try:
                while data := pipe.read(4096): events.put((channel, data))
            finally:
                pipe.close()
                events.put((channel, None))

        for channel, pipe in enumerate((process.stdout, process.stderr)):
            threading.Thread(target=read_pipe, args=(pipe, channel), daemon=True).start()

        planning, building, failed, killed, disarmed, closed = False, False, False, False, False, 0
        tails = [b"", b""]
        streams = (stdout, stderr)
        last_output = time.monotonic()
        while closed < 2:
            timeout = max(0, seconds - (time.monotonic() - last_output)) if planning and not building and not disarmed else None
            try:
                channel, data = events.get(timeout=timeout)
            except queue.Empty:
                # A process that has already ended must keep its real exit status.
                if process.poll() is not None:
                    disarmed = True
                    continue
                if not events.empty(): continue
                print(f"Swift build was silent for {seconds} seconds while planning; stopping it.", file=sys.stderr, flush=True)
                result = subprocess.run(["taskkill", "/T", "/F", "/PID", str(process.pid)], check=False)
                killed = result.returncode == 0
                if not killed and process.poll() is None:
                    print("Could not stop the stalled Swift build.", file=sys.stderr, flush=True)
                    return 1
                disarmed = True  # Drain the pipes without another timeout.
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
        if not killed or building or failed: return status
        if attempt == restarts:
            print(f"Swift build still stalled after {restarts} restarts.", file=sys.stderr, flush=True)
            return 124
        print(f"Restarting Swift build ({attempt + 1}/{restarts}).", file=sys.stderr, flush=True)
    return 124


if __name__ == "__main__":
    sys.exit(run(["swift", "build", *sys.argv[1:]]))
