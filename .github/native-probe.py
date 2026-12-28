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
    real = swift / compiler.name
    if not real.exists():
        real = swift / ("clang.exe" if win else "clang")
    print("using", real, real.exists())
    if win:
        source = wrapper / "launcher.c"
        source.write_text(r'''
#include <windows.h>
#include <stdio.h>
int main(void) {
    wchar_t *cmd = GetCommandLineW();
    if (*cmd == L'"') cmd = wcschr(cmd + 1, L'"') + 1;
    else cmd = wcschr(cmd, L' ');
    wchar_t line[32768];
    if (swprintf(line, 32768, L"\"%ls\" \"%ls\" %ls", L@cache@, L@real@, cmd ? cmd : L"") < 0) return 3;
    SetEnvironmentVariableW(L"CCACHE_DIR", L@folder@);
    SetEnvironmentVariableW(L"CCACHE_LOGFILE", L@log@);
    SetEnvironmentVariableW(L"LOCALAPPDATA", L@local@);
    @environment@
    PROCESS_INFORMATION p = {0};
    STARTUPINFOW s = {0};
    s.cb = sizeof(s);
    if (!CreateProcessW(NULL,line,NULL,NULL,TRUE,0,NULL,NULL,&s,&p)) return 4;
    WaitForSingleObject(p.hProcess, INFINITE);
    DWORD code;
    GetExitCodeProcess(p.hProcess,&code);
    if (code) {
        FILE *out = _wfopen(L@diag@, L"a");
        if (out) { fprintf(out, "compiler failed with %lu\n", code); fclose(out); }
    }
    return (int)code;
}
'''.replace("@cache@",json.dumps(str(ccache))).replace("@real@",json.dumps(str(real)))
            .replace("@folder@",json.dumps(os.environ["CCACHE_DIR"])).replace("@local@",json.dumps(os.environ["LOCALAPPDATA"]))
            .replace("@environment@", "\n".join(f'SetEnvironmentVariableW(L"{k}", L{json.dumps(os.environ[k])});'
                     for k in ("USERPROFILE", "APPDATA", "TEMP", "TMP", "SYSTEMROOT", "PATH", "INCLUDE", "LIB") if k in os.environ))
            .replace("@diag@", json.dumps(str(wrapper / "diagnostics.txt")))
            .replace("@log@",json.dumps(str(wrapper / "compiler.log"))))
        subprocess.run(["cl", "/nologo", str(source), "/Fe:" + str(compiler)], check=True)
    else:
        compiler.write_text(f'#!/bin/sh\nexport CCACHE_DIR="{os.environ["CCACHE_DIR"]}" CCACHE_LOGFILE="{wrapper}/compiler.log"\nexec "{ccache}" "{real}" "$@"\n')
        compiler.chmod(0o755)
    os.environ[variable] = str(compiler)
    toolset[key] = {"path": compiler.as_posix()}
os.environ["CCACHE_LOGFILE"] = str(wrapper / "compiler.log")
os.environ["CCACHE_COMPILER"] = str(swift / ("clang.exe" if win else "clang"))
os.environ["PATH"] = str(swift) + os.pathsep + os.environ["PATH"]
config = wrapper / "toolset.json"
config.write_text(json.dumps(toolset))
os.environ.update(SF_GATE0="1", SF_BASE=str(Path(".build/cas").resolve()), SF_WINDOWS_CHECK="1")
package = "tools/prebuilt-modules"
exports = None
for stage in ["cold", "compiler", "both"]:
    env = os.environ.copy()
    if stage != "cold":
        subprocess.run(["swift","package","--package-path",package,"reset"], check=True)
    if stage == "compiler":
        shutil.copytree(".build/cas", ".build/original")
        for name in ["CC", "CXX"]:
            del env[name]
        with open("Sources/FlutterBackend/Backend.swift", "a") as source:
            source.write("\nprivate func ciProbeValue() -> Int { 7 }\n")
    if stage == "both":
        shutil.rmtree(".build/cas")
        shutil.move(".build/original", ".build/cas")
    subprocess.run([ccache, "-z"], check=True)
    start = time.monotonic()
    p = subprocess.run([sys.executable, "tools/prebuilt", "archive", "windows-x64", "canary", ".build/result"],
                       env=env, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, errors="replace")
    print(stage, time.monotonic()-start, p.returncode, p.stdout.count("cache hit for input file"),
          p.stdout.count("cache miss for input file"), flush=True)
    subprocess.run([ccache, "-s"], check=True)
    if p.returncode:
        print("\n".join(s[:400] for s in p.stdout.splitlines() if "error:" in s)[:1800])
        print(p.stdout[-900:])
        sys.exit(p.returncode)
    import re
    out = subprocess.check_output(["dumpbin", "/exports", ".build/gate0.dll"], text=True)
    names = sorted(re.findall(r"^\s*\d+\s+[0-9A-F]+\s+[0-9A-F]+\s+(\S+)", out, re.M))
    print(len(names), "exports")
    assert "gate0_setup" in names and (exports is None or exports == names)
    exports = names
