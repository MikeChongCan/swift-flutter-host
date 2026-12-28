"""Use ccache only for native compiler jobs on the Windows framework runner."""
from pathlib import Path
import hashlib
import json
import os
import shutil
import subprocess
import zipfile


VERSION = "4.14.4"
SHA256 = "e3084bd3660319dd27d561edb95e33a926b11ca1617985ea50ed8a2ec24fe80e"


def prepare():
    # Only the content-addressed compiler data goes into the sealed base.
    directory = Path(os.environ["SF_BASE"]) / "native"
    tools = Path(".build/compilers").resolve()
    tools.mkdir(parents=True, exist_ok=True)
    archive = tools / "ccache.zip"
    url = f"https://github.com/ccache/ccache/releases/download/v{VERSION}/ccache-{VERSION}-windows-x86_64.zip"
    subprocess.run(["curl.exe", "--retry", "3", "-fsSL", "-o", archive, url], check=True)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != SHA256:
        raise ValueError("ccache checksum mismatch")
    with zipfile.ZipFile(archive) as package:
        package.extractall(tools)
    cache, = tools.rglob("ccache.exe")
    swift = Path(shutil.which("swift")).parent
    source = Path(__file__).resolve().with_name("compiler.c")
    paths = {name: os.environ[name] for name in (
        "LOCALAPPDATA", "USERPROFILE", "APPDATA", "TEMP", "TMP", "SYSTEMROOT", "PATH", "INCLUDE", "LIB"
    ) if name in os.environ}
    paths["CCACHE_DIR"] = str(directory)
    configure = "".join(f'SetEnvironmentVariableW(L"{name}", L{json.dumps(value)});\n' for name, value in paths.items())
    settings = []
    for compiler, name in (("clang.exe", "CC"), ("clang++.exe", "CXX")):
        real = swift / compiler
        if not real.is_file():
            raise FileNotFoundError(real)
        (tools / "paths.h").write_text(
            f"#define CACHE L{json.dumps(str(cache))}\n#define COMPILER L{json.dumps(str(real))}\n"
            f"static void configure(void) {{\n{configure}}}\n")
        subprocess.run(["cl", "/nologo", "/I.", source, "/Fe:" + compiler], cwd=tools, check=True)
        settings.append(f"{name}={tools / compiler}")
    with open(os.environ["GITHUB_ENV"], "a", encoding="utf8") as output:
        print(*settings, f"CCACHE_DIR={directory}", f"CCACHE_EXE={cache}", sep="\n", file=output)


if __name__ == "__main__":
    prepare()
