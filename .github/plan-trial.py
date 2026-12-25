"""Temporary: how long does SwiftPM plan the build of tools/prebuilt-modules on Windows? Many tries of one variant, each stopped after the plan."""
import os, shutil, subprocess, sys, threading, time

TRIES, LIMIT = 12, 45
sys.stdout.reconfigure(encoding="utf-8")
variant = sys.argv[1]
package = "tools/prebuilt-modules"
arguments, env = [], dict(os.environ)
if "same-hashes" in variant: env["SWIFT_DETERMINISTIC_HASHING"] = "1"
if "one-thread" in variant: env["LIBDISPATCH_COOPERATIVE_POOL_STRICT"] = "1"
if "target" in variant: arguments = ["--target", "Modules"]
if "no-products" in variant:
    file = package + "/Package.swift"
    with open(file, encoding="utf-8") as f: lines = f.readlines()
    kept = [l for l in lines if ".library(name:" not in l]
    assert len(kept) == len(lines) - 2
    with open(file, "w", encoding="utf-8", newline="\n") as f: f.writelines(kept)

subprocess.run(["swift", "package", "--package-path", package, "resolve"], check=True, env=env)

def attempt():
    shutil.rmtree(package + "/.build/out", ignore_errors=True)
    build = subprocess.Popen(["swift", "build", "--package-path", package, "-c", "release", *arguments],
                             stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env, encoding="utf-8", errors="replace")
    def stop(): subprocess.run(["taskkill", "/f", "/t", "/pid", str(build.pid)], capture_output=True)
    start, result = None, None
    timer = threading.Timer(LIMIT, stop)
    timer.start()
    for line in build.stdout:
        if "Building for production" in line: start = time.time()
        if start and result is None and ("[Constructing 1 /" in line or "Planning deferred" in line):
            result = time.time() - start
            stop()
    timer.cancel()
    build.wait()
    if start is None: return "never began"
    return f"{result:.0f}" if result is not None else "SLOW"

results = []
for _ in range(TRIES):
    results.append(attempt())
    print(results[-1], flush=True)
print(f"RESULT {variant}: {' '.join(results)}")
