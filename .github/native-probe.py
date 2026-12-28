"""Compare cold and warm compilations of the actual native targets."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import time

win = os.name == "nt"
ccache = next(Path("ccache").rglob("ccache.exe")).resolve() if win else Path(shutil.which("ccache"))
wrapper = Path(".build/shim").resolve()
wrapper.mkdir(parents=True)
os.environ["CCACHE_DIR"] = str(Path(".build/ccache").resolve())
swift = Path(shutil.which("swift")).parent
toolset = {"schemaVersion": "1.0"}
for key, name, variable in [("cCompiler", "clang", "CC"), ("cxxCompiler", "clang++", "CXX")]:
    compiler = wrapper / (name + (".exe" if win else ""))
    shutil.copy(ccache, compiler)
    os.environ[variable] = str(compiler)
    toolset[key] = {"path": compiler.as_posix()}
os.environ["CCACHE_LOGFILE"] = str(wrapper / "compiler.log")
os.environ["CCACHE_COMPILER"] = str(swift / ("clang.exe" if win else "clang"))
os.environ["PATH"] = str(swift) + os.pathsep + os.environ["PATH"]
config = wrapper / "toolset.json"
config.write_text(json.dumps(toolset))
for stage in ["cold", "warm"]:
    subprocess.run([ccache, "-z"], check=True)
    args = ["--target", "CryptoKit", "-v"]
    if win:
        cmd = [sys.executable, "tools/windows_plan.py", "--package-path", "engine", "-c", "release", *args]
    else:
        cmd = ["bash", "-c", 'source tools/android-build.sh && android_build engine -Xcc -DSWIFTUI_STATIC_RUNTIME "$@"', "bash", *args]
    start = time.monotonic()
    p = subprocess.run(cmd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
    print(stage, time.monotonic()-start, p.returncode, flush=True)
    print(next((s[:350] for s in p.stdout.splitlines() if "clang" in s and " -c " in s and "BoringSSL" in s), "no BoringSSL command"))
    subprocess.run([ccache, "-s"], check=True)
    log = wrapper / "compiler.log"
    if log.exists():
        print("ccache reasons", sorted({s.split("Result: ")[-1] for s in log.read_text(errors="replace").splitlines() if "Result: " in s})[:30])
    else:
        print("No ccache calls")
    if p.returncode:
        print("\n".join(s[:700] for s in p.stdout.splitlines() if "error: CompileC" not in s and any(t in s.lower() for t in ["error", "warning", "failed", "ccache:", "no such", "not found", "unable", "denied"]))[:3500])
        print(next((s[:2500] for s in p.stdout.splitlines() if " -c " in s and "Keccak" in s and "clang" in s), "No clang command"))
        print("\n".join(s[:300] for s in p.stdout.splitlines() if "error:" in s)[:1500])
        print(p.stdout[-700:])
        sys.exit(p.returncode)
    if stage == "cold":
        for directory in Path("engine").glob(".build*/**/out/Products"):
            scratch = directory.parents[1]
            if (scratch / "checkouts").exists():
                subprocess.run(["swift", "package", "--package-path", "engine", "--scratch-path", scratch, "reset"], check=True)
                break
        else:
            sys.exit("no disposable scratch")
