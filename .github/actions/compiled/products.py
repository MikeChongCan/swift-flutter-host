"""The source and archive products share one sealed entry per platform. All are empty after checkout."""
import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import sys

env = os.environ


def append(name, line):
    with open(env[name], "a", encoding="utf-8") as stream:
        print(line, file=stream)


def fast_check(job):
    return job == "prebuilt-windows" and env.get("GITHUB_EVENT_NAME") in ("pull_request", "workflow_dispatch")


def keys(job, revision="HEAD"):
    if job not in ("prebuilt-android", "prebuilt-windows"):
        raise ValueError("not a framework producer")
    # Reusing the macro is safe only for the matching SwiftSyntax resolution.
    # The upper key contains the lower one even if the upper sources did not change.
    base = ["tools/prebuilt", "tools/prebuilt-modules", ".github/actions/compiled",
            "cli/versions.env", ".github/actions/versions", "licenses", "engine/LICENSE"]
    upper = []
    for package in ("", "engine/", "hostnet/", "data/", "tests/gate0/swift/"):
        base.extend(package + name for name in ("Package.swift", "Package.resolved"))
        upper.append(package + "Sources")
    for target in ("SwiftUIMacros", "SwiftUIGraph", "Combine", "COpenCombineHelpers"):
        base.append("engine/Sources/" + target)
    if job == "prebuilt-windows":
        base.extend(["hostnet/rust", ".github/actions/setup-windows", ".github/windows-run.cmd", "tools/windows_plan.py"])
    else:
        base.extend([".github/actions/setup-android", ".github/actions/setup-swift", "tools/android-build.sh", "tools/android-abi.sh"])
        # The cached source app is already linked, including the Foundation guard.
        upper.extend(["tools/android-foundation-links.json", "tools/android-link.py"])

    def tree(inputs):
        return subprocess.check_output(["git", "ls-tree", "-r", revision, "--", *inputs])

    # The runner image also fixes the native SDK, linker and system libraries.
    image = "-".join(env[k] for k in ("ImageOS", "ImageVersion", "RUNNER_ARCH"))
    if not all(env[k] for k in ("ImageOS", "ImageVersion", "RUNNER_ARCH")):
        raise ValueError("unknown runner image")
    if fast_check(job):
        image += "-Onone"
    lower = f"base-{job}-{image}-" + hashlib.sha256(tree(base)).hexdigest()
    product = f"products-{job}-{image}-" + hashlib.sha256(lower.encode() + tree(upper)).hexdigest()
    return lower, product


def plan():
    lower, product = keys(env["GITHUB_JOB"])
    if fast_check(env["GITHUB_JOB"]):
        append("GITHUB_ENV", "SF_WINDOWS_CHECK=1")
    append("GITHUB_ENV", f"SF_COMPILED={Path('.build/components').resolve()}")
    append("GITHUB_ENV", f"PRODUCT_KEY={product}")
    append("GITHUB_ENV", "PRODUCT_PATH=.build/components")
    append("GITHUB_ENV", f"BASE_KEY={lower}")
    append("GITHUB_ENV", f"SF_BASE={Path('.build/base').resolve()}")


def digest(folder, key):
    result = hashlib.sha256(key.encode())
    files = sorted(p for p in folder.rglob("*") if p.is_file())
    if not files:
        raise ValueError("no compiled files")
    for path in files:
        result.update(path.relative_to(folder).as_posix().encode() + b"\0")
        with path.open("rb") as stream:
            result.update(hashlib.file_digest(stream, "sha256").digest())
    return result.hexdigest()


def verify(folder, key, seal, exact, layer):
    try:
        if exact and digest(folder, key) == seal.read_text():
            if layer == "PRODUCT":
                append("GITHUB_OUTPUT", "hit=true")
            append("GITHUB_ENV", f"{layer}_HIT=true")
            return
    except (OSError, ValueError) as error:
        print("Cache unreadable:", error)
    if folder.exists():
        if folder.is_dir() and not folder.is_symlink():
            shutil.rmtree(folder)
        else:
            folder.unlink()
    print(f"{layer} cache miss")


if __name__ == "__main__":
    if sys.argv[1] == "plan":
        plan()
    else:
        layer = sys.argv[2]
        key = env[layer + "_KEY"]
        folder = Path(env["PRODUCT_PATH" if layer == "PRODUCT" else "SF_BASE"])
        seal = Path(".build") / ("products.sha256" if layer == "PRODUCT" else "base.sha256")
        if sys.argv[1] == "verify":
            verify(folder, key, seal, sys.argv[3] == "true", layer)
        elif sys.argv[1] == "seal":
            if not (Path(env["SF_COMPILED"]) / "components.json").is_file():
                sys.exit("Incomplete components, skipping cache save")
            seal.write_text(digest(folder, key))
