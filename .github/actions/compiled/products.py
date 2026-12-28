"""The source and archive products share one sealed entry per platform. All are empty after checkout."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys

env = os.environ
seal = Path(".build/products.sha256")


def append(name, line):
    with open(env[name], "a", encoding="utf-8") as stream:
        print(line, file=stream)


def plan():
    job = env["GITHUB_JOB"]
    if job not in ("prebuilt-android", "prebuilt-windows"):
        raise ValueError("not a framework producer")
    folder = ".build/components"
    append("GITHUB_ENV", f"SF_COMPILED={Path(folder).resolve()}")
    # Archive-only files are added afresh. Include all compiler and packaging
    # inputs used before component sealing, including the independent Gate 0 link.
    inputs = ["Package.swift", "Package.resolved", "Sources", "tools/prebuilt", "tools/prebuilt-modules",
              "licenses", "engine/LICENSE", "tests/gate0/swift", "cli/versions.env", ".github/actions/compiled"]
    for package in ("engine", "hostnet", "data"):
        inputs.extend(f"{package}/{item}" for item in ("Package.swift", "Package.resolved", "Sources"))
    if job == "prebuilt-windows":
        inputs.extend(["hostnet/rust", ".github/actions/setup-windows", ".github/windows-run.cmd", "tools/windows_plan.py"])
    else:
        inputs.extend([".github/actions/setup-android", ".github/actions/setup-swift", "tools/android-build.sh"])
    tree = subprocess.check_output(["git", "ls-tree", "-r", "HEAD", "--", *inputs])
    versions = "-".join(env[k] for k in ("ImageOS", "ImageVersion", "RUNNER_ARCH", "SWIFT_VERSION",
                                          "RUST_VERSION", "FLUTTER_VERSION", "ANDROID_SDK_SHA256"))
    key = f"products-{job}-{versions}-{hashlib.sha256(tree).hexdigest()}"
    append("GITHUB_ENV", f"PRODUCT_KEY={key}")
    append("GITHUB_ENV", f"PRODUCT_PATH={folder}")


def digest(folder):
    result = hashlib.sha256(env["PRODUCT_KEY"].encode())
    files = sorted(p for p in folder.rglob("*") if p.is_file())
    if not files:
        raise ValueError("no compiled files")
    for path in files:
        result.update(path.relative_to(folder).as_posix().encode() + b"\0")
        with path.open("rb") as stream:
            result.update(hashlib.file_digest(stream, "sha256").digest())
    return result.hexdigest()


def verify(folder, exact):
    try:
        if exact and digest(folder) == seal.read_text():
            append("GITHUB_OUTPUT", "hit=true")
            append("GITHUB_ENV", "PRODUCT_HIT=true")
            return
    except (OSError, ValueError) as error:
        print("Cache unreadable:", error)
    if folder.exists():
        if folder.is_dir() and not folder.is_symlink():
            shutil.rmtree(folder)
        else:
            folder.unlink()
    print("Building from source")


if __name__ == "__main__":
    if sys.argv[1] == "plan":
        plan()
    elif sys.argv[1] == "verify":
        verify(Path(env["PRODUCT_PATH"]), sys.argv[2] == "true")
    elif sys.argv[1] == "seal":
        if "SF_COMPILED" in env and not (Path(env["SF_COMPILED"]) / "components.json").is_file():
            sys.exit("Incomplete components, skipping cache save")
        seal.parent.mkdir(exist_ok=True)
        seal.write_text(digest(Path(env["PRODUCT_PATH"])))
