"""Measure explicit module compilation in disposable SwiftPM builds."""
from pathlib import Path
import subprocess
import re
import shutil
import time

root = Path(".build/probe").resolve()
cas = Path(".build/cas").resolve()
cas.mkdir(parents=True, exist_ok=True)
print(subprocess.check_output(["swift", "--version"], text=True))
for line in subprocess.check_output(["swiftc", "-help-hidden"], text=True).splitlines():
    if re.search("cache-compile|cas-path|explicit-module-build", line):
        print(line)


def measure(pkg, config, options, label):
    shutil.rmtree(pkg / ".build", ignore_errors=True)
    start = time.monotonic()
    p = subprocess.run(["swift", "build", "-v", "-c", config, *options], cwd=pkg,
                       stdout=subprocess.PIPE, stderr=subprocess.STDOUT, encoding="utf8", errors="replace", timeout=240)
    log = p.stdout
    hits = [s for s in log.splitlines() if re.search(r"remark:.*cache (hit|miss)", s, re.I)]
    print(label, config, p.returncode, round(time.monotonic() - start, 2),
          "CAS files", sum(f.is_file() for f in cas.rglob("*")),
          "hit/miss remarks", len(hits), "WMO", "-whole-module-optimization" in log, flush=True)
    for line in [s for s in log.splitlines() if "error:" in s or "warning:" in s][:4] + hits[-4:]:
        print(line[:350])
    print("frontend cache flags", sum("-frontend" in s and "-cache-compile-job" in s for s in log.splitlines()))
    return p.returncode == 0 and any(f.is_file() for f in cas.rglob("*"))


for mode in ["settings", "driver", "both"]:
    args = []
    if mode != "driver":
        for setting in ["SWIFT_ENABLE_EXPLICIT_MODULES=YES", "CLANG_ENABLE_EXPLICIT_MODULES=YES",
                        "COMPILATION_CACHE_ENABLE_CACHING=YES", f"COMPILATION_CACHE_CAS_PATH={cas}",
                        "COMPILATION_CACHE_ENABLE_DIAGNOSTIC_REMARKS=YES"]:
            args += ["-Xxcbuild", setting]
    if mode != "settings":
        for flag in ["-cache-compile-job", "-explicit-module-build", "-cas-path", str(cas), "-Rcache-compile-job"]:
            args += ["-Xswiftc", flag]
    for config in ["release", "debug"]:
        options = args if config == "release" else [*args, "-Xswiftc", "-O"]
        pkg = root / mode / config
        pkg.mkdir(parents=True, exist_ok=True)
        (pkg / "Package.swift").write_text('// swift-tools-version: 6.2\nimport PackageDescription\n'
            'let package = Package(name:"Probe", targets:[.target(name:"Core"),.target(name:"Backend",dependencies:["Core"])])\n')
        for name in ["Core", "Backend"]:
            src = pkg / "Sources" / name
            src.mkdir(parents=True, exist_ok=True)
            (src / "Other.swift").write_text("func other() -> Int { 7 }\n")
            (src / "Value.swift").write_text("public func value() -> Int { other() }\n" if name == "Core"
                                             else "import Core\npublic func result() -> Int { value() + other() }\n")
        if measure(pkg, config, options, mode):
            measure(pkg, config, options, "unchanged")
            for case in ["Core", "Backend", "moved"]:
                dest = pkg.parent / (config + case)
                shutil.copytree(pkg, dest, ignore=shutil.ignore_patterns(".build"))
                if case != "moved":
                    (dest / "Sources" / case / "Other.swift").write_text("func other() -> Int { 8 }\n")
                measure(dest, config, options, case)
