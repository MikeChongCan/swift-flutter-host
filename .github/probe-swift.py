"""Run only in a disposable checkout. Each measurement starts without build products."""
from collections import Counter
import hashlib
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import time

config, phase = sys.argv[1:]
windows = os.name == "nt"
root = Path.cwd()
cas = root / ".build/cas"
cas.mkdir(parents=True, exist_ok=True)
args = []
if windows:
    rust = root / "hostnet/rust"
    if phase == "seed":
        subprocess.run(["cargo", "build", "--release", "--lib", "--locked"], cwd=rust, check=True)
    args.extend(["-Xlinker", "/LIBPATH:" + str(rust / "target/release")])
for flag in ["-explicit-module-build", "-cache-compile-job", "-cas-path", str(cas), "-Rcache-compile-job"]:
    args.extend(["-Xswiftc", flag])
if config == "debug":
    args.extend(["-Xswiftc", "-O"])


def measure(tree, case):
    package = tree / "tests/gate0/swift"
    if not windows:
        source = package / "Sources/Gate0/Sources.swift"
        if not source.read_bytes().startswith(b"import FoundationNetworking"):
            source.write_bytes(b"import FoundationNetworking\n" + source.read_bytes())
    scratch = package / ".build"
    if scratch.exists():
        subprocess.run(["swift", "package", "--package-path", package, "reset"], check=True)
    build = ["--package-path", package, "-c", config]
    command = [sys.executable, "tools/windows_plan.py"] if windows else ["swift", "build"]
    start = time.monotonic()
    print("Starting", case, flush=True)
    p = subprocess.run([*command, *build, "--product", "gate0", *args], cwd=tree, stdout=subprocess.PIPE,
                       stderr=subprocess.STDOUT, encoding="utf8", errors="replace")
    if p.returncode:
        lines = p.stdout.splitlines()
        print("\n".join(line[:400] for line in [s for s in lines if "error:" in s][:12] + lines[-10:]))
        raise SystemExit(p.returncode)
    remarks = re.findall(r"cache (hit|miss) for input file '([^']+)'", p.stdout, re.I)
    counts = Counter((Path(name).parts[Path(name).parts.index("Sources")+1] if "Sources" in Path(name).parts else "other", result) for result, name in remarks)
    print(case, config, round(time.monotonic()-start, 2), "seconds", Counter(r for r, _ in remarks),
          "core/backend", {k:v for k,v in counts.items() if k[0] in ("FlutterBackend", "Core", "_SwiftUICore")}, flush=True)
    if not remarks:
        print([s[:250] for s in p.stdout.splitlines() if "cache" in s.lower()][-6:])
        raise SystemExit("no compiler cache remarks")
    binary = Path(subprocess.check_output(["swift", "build", *build, "--show-bin-path"], text=True).strip().splitlines()[-1])
    if windows:
        exports = subprocess.check_output(["dumpbin", "/nologo", "/exports", binary / "gate0.dll"], text=True)
        names = re.findall(r"^\s*\d+\s+[0-9A-F]+\s+[0-9A-F]+\s+(\S+)", exports, re.M)
    else:
        names = subprocess.check_output(["nm", "-D", "--defined-only", "--format=just-symbols", binary / "libgate0.so"], text=True).splitlines()
    assert "gate0_setup" in names
    symbols = hashlib.sha256("\n".join(sorted(names)).encode()).hexdigest()
    print(case, len(names), "exports", symbols, flush=True)
    reference = root / ".build/exports"
    if case == "cold":
        reference.write_text(symbols)
    elif reference.read_text() != symbols:
        print("Different export set", case, flush=True)
        return False
    return True


if phase == "seed":
    measure(root, "cold")
    print("CAS bytes", sum(f.stat().st_size for f in cas.rglob("*") if f.is_file()))
else:
    equal = measure(root, "restored")
    for name, file in [("backend", "Sources/FlutterBackend/Backend.swift"),
                       ("core", "engine/Sources/_SwiftUICore/Core/ViewGraph.swift")]:
        path = root / file
        original = path.read_bytes()
        try:
            path.write_bytes(original + b"\nprivate func ciProbeValue() -> Int { 7 }\n")
            equal &= measure(root, name)
        finally:
            path.write_bytes(original)
    moved = root / ".build/moved"
    subprocess.run(["git", "clone", "--quiet", "--local", ".", moved], check=True)
    equal &= measure(moved, "moved")
    if not equal:
        raise SystemExit("export mismatch")
