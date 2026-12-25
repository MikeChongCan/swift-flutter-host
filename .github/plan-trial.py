"""Temporary: measures how long SwiftPM plans the build of tools/prebuilt-modules on Windows, for some variants."""
import os, subprocess, sys, threading, time

sys.stdout.reconfigure(encoding="utf-8")
variant = sys.argv[1]
package = "tools/prebuilt-modules/Package.swift"
with open(package, encoding="utf-8") as file: text = file.read()
arguments, env = [], dict(os.environ)
host = '        .library(name: "Host", type: .static, targets: ["Host"]),\n'
modules = '        .library(name: "Modules", type: .static, targets: ["Modules"]),\n'
assert host in text and modules in text
match variant:
    case "as-it-is": pass
    case "same-hashes": env["SWIFT_DETERMINISTIC_HASHING"] = "1"
    case "target": arguments = ["--target", "Modules"]
    case "product-host": arguments = ["--product", "Host"]
    case "product-modules": arguments = ["--product", "Modules"]
    case "no-host-product": text = text.replace(host, "")
    case "dynamic": text = text.replace(host, "").replace(modules, modules.replace(".static", ".dynamic"))
    case _: sys.exit("unknown variant")
with open(package, "w", encoding="utf-8", newline="\n") as file: file.write(text)

def watch():
    while True:
        time.sleep(60)
        subprocess.run(["powershell", "-NoProfile", "-c", "Get-Process | Sort-Object CPU -Descending | Select-Object -First 4 Name,Id,CPU,WS,@{n='Threads';e={$_.Threads.Count}} | Format-Table | Out-String"])
threading.Thread(target=watch, daemon=True).start()

build = subprocess.Popen(["swift", "build", "--package-path", "tools/prebuilt-modules", "-c", "release", *arguments],
                         stdout=subprocess.PIPE, stderr=subprocess.STDOUT, env=env, encoding="utf-8", errors="replace")
start = None
for line in build.stdout:
    print(time.strftime("%H:%M:%S"), line.rstrip()[:200], flush=True)
    if "Building for production" in line: start = time.time()
    if "[Constructing 1 /" in line or "Planning deferred" in line:
        print(f"RESULT {variant}: planned in {time.time() - start:.0f} s", flush=True)
        subprocess.run(["taskkill", "/f", "/t", "/pid", str(build.pid)])
        os._exit(0)
sys.exit(f"RESULT {variant}: the build ended without a plan")
