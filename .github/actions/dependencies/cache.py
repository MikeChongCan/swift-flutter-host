#!/usr/bin/env python3
"""Stage dependency caches separately so a damaged restore cannot affect a build."""
import hashlib
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import sys
import tarfile
import tempfile


workspace = Path(os.environ["GITHUB_WORKSPACE"])
temp = Path(os.environ["RUNNER_TEMP"])
kind = os.environ["CACHE_KIND"]


def output(name, value):
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as f:
        f.write(f"{name}={value}\n")


def stage(group):
    return temp / "sf-dependencies" / kind / group


def marker(group):
    return temp / "sf-dependencies-used" / f"{kind}-{group}"


def digest_file(path):
    digest = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def paths(group):
    home = Path.home()
    if group == "target":
        if kind != "cargo":
            raise ValueError("target is only for Cargo")
        return [workspace / "hostnet/rust/target"]
    if kind == "cargo":
        cargo = Path(os.environ.get("CARGO_HOME") or home / ".cargo")
        return [cargo / "registry/index", cargo / "registry/cache", cargo / "registry/src", cargo / "git/db"]
    if kind == "gradle":
        gradle = Path(os.environ.get("GRADLE_USER_HOME") or home / ".gradle")
        # The wrapper fetches one versioned zip. Caching every extracted
        # distribution duplicates hundreds of MB for each dependency key.
        return [gradle / "caches/modules-2"]
    raise ValueError("unknown dependency cache")


def normalized(name, path):
    data = path.read_bytes()
    # make-consumer rewrites these paths; they name the same files in each layout.
    if name in ("app/pubspec.yaml", "app/pubspec.lock"):
        return data.replace(b"../../framework/flutter", b"<flutter>").replace(b"../../../flutter", b"<flutter>")
    if name == "app/android/app/build.gradle.kts":
        return data.replace(b"../../../framework/tools/", b"<tools>/").replace(b"../../../../cli/", b"<tools>/")
    return data


def hash_inputs(files):
    digest = hashlib.sha256()
    for name, path in sorted(files):
        if not path.is_file():
            raise ValueError(f"missing cache input: {name}")
        data = normalized(name, path)
        digest.update(name.encode() + b"\0" + len(data).to_bytes(8, "big") + data)
    return digest.hexdigest()


def config():
    phase = os.environ["CACHE_PHASE"]
    if phase not in ("restore", "save"):
        raise ValueError("unknown cache phase")
    image = [os.environ.get(name, "") for name in ("RUNNER_OS", "RUNNER_ARCH", "ImageOS", "ImageVersion")]
    if not all(image):
        raise ValueError("runner image is not identified")
    version_name = "RUST_VERSION" if kind == "cargo" else "FLUTTER_VERSION"
    version = os.environ.get(version_name, "")
    if not re.fullmatch(r"\d+(?:\.\d+){1,3}", version):
        raise ValueError(f"{version_name} is not an exact version")
    layout = "v2" if kind == "gradle" else "v1"
    prefix = f"deps-{layout}-" + "-".join(image) + f"-{kind}-{version}-"
    if kind == "cargo":
        root = workspace / "hostnet/rust"
        files = [("Cargo.lock", root / "Cargo.lock"), ("Cargo.toml", root / "Cargo.toml")]
    else:
        app = workspace / "tests/gate0/app"
        flutter = workspace / "flutter"
        if not app.is_dir():
            # The sparse Android archive job runs check-android outside
            # GITHUB_WORKSPACE, in RUNNER_TEMP/check.
            root = workspace if (workspace / "consumer/app").is_dir() else temp / "check"
            app, flutter = root / "consumer/app", root / "framework/flutter"
        files = [("app/pubspec.yaml", app / "pubspec.yaml"),
                 ("app/pubspec.lock", app / "pubspec.lock"),
                 ("flutter/pubspec.yaml", flutter / "pubspec.yaml")]
        for label, root in (("app/android", app / "android"), ("flutter/android", flutter / "android")):
            for path in root.rglob("*"):
                if path.is_file() and not any(p in ("build", ".gradle", ".kotlin") for p in path.relative_to(root).parts):
                    if path.name.endswith((".gradle", ".gradle.kts", ".properties", ".versions.toml", ".lockfile")) and path.name != "local.properties":
                        files.append((f"{label}/{path.relative_to(root).as_posix()}", path))
        if not (app / "android/gradle/wrapper/gradle-wrapper.properties").is_file():
            raise ValueError("missing Gradle wrapper version")
    key = prefix + hash_inputs(files)
    output("key", key)
    output("path", stage("main"))
    output("used", str(marker("main").is_file() and marker("main").read_text() == key).lower())
    if kind == "cargo" and os.environ.get("GITHUB_REF_TYPE") != "tag":
        source = [("rust/" + path.relative_to(root).as_posix(), path)
                  for path in root.rglob("*") if path.is_file() and "target" not in path.relative_to(root).parts]
        target_key = prefix + "target-" + hash_inputs(source)
        output("target-key", target_key)
        output("target-path", stage("target"))
        output("target-used", str(marker("target").is_file() and marker("target").read_text() == target_key).lower())


def ignored(path):
    return kind == "gradle" and (path.name.endswith((".lock", ".lck", ".part")) or path.name == "gc.properties")


def pack(group):
    folder = stage(group)
    shutil.rmtree(folder, ignore_errors=True)
    folder.mkdir(parents=True)
    count = 0
    archive = folder / "cache.tar"
    with tarfile.open(archive, "w", dereference=True) as tar:
        for index, root in enumerate(paths(group)):
            if not root.is_dir() or root.is_symlink():
                continue
            for item in sorted(root.rglob("*")):
                if item.is_symlink() or ignored(item) or not (item.is_file() or item.is_dir()):
                    continue
                tar.add(item, arcname=f"{index}/{item.relative_to(root).as_posix()}", recursive=False)
                count += item.is_file()
    if not count:
        shutil.rmtree(folder)
        return
    (folder / "sha256").write_text(digest_file(archive), encoding="ascii")
    output("ready", "true")


def unpack(group):
    folder = stage(group)
    archive = folder / "cache.tar"
    checksum = (folder / "sha256").read_text(encoding="ascii")
    if not re.fullmatch(r"[0-9a-f]{64}", checksum) or digest_file(archive) != checksum:
        raise ValueError("cache checksum does not match")
    destinations = paths(group)
    with tempfile.TemporaryDirectory(dir=temp) as scratch, tarfile.open(archive, "r:") as tar:
        scratch = Path(scratch)
        seen = set()
        for member in tar:
            parts = PurePosixPath(member.name).parts
            if (len(parts) < 2 or not parts[0].isdigit() or int(parts[0]) >= len(destinations)
                    or any(p in (".", "..") or "\\" in p or ":" in p for p in parts)
                    or member.name.startswith("/") or member.name in seen
                    or not (member.isfile() or member.isdir())):
                raise ValueError("unsafe cache entry")
            seen.add(member.name)
            dest = scratch.joinpath(*parts)
            if member.isdir():
                dest.mkdir(parents=True, exist_ok=True)
            else:
                dest.parent.mkdir(parents=True, exist_ok=True)
                with tar.extractfile(member) as source, dest.open("wb") as out:
                    shutil.copyfileobj(source, out)
                dest.chmod(member.mode & 0o777)
                os.utime(dest, (member.mtime, member.mtime))
        try:
            for index, dest in enumerate(destinations):
                source = scratch / str(index)
                if source.is_dir():
                    shutil.rmtree(dest, ignore_errors=True)
                    dest.parent.mkdir(parents=True, exist_ok=True)
                    shutil.move(source, dest)
        except Exception:
            for dest in destinations:
                shutil.rmtree(dest, ignore_errors=True)
            raise
    marker(group).parent.mkdir(parents=True, exist_ok=True)
    marker(group).write_text(os.environ["CACHE_KEY"], encoding="utf-8")


if __name__ == "__main__":
    try:
        if sys.argv[1] == "config":
            config()
        elif sys.argv[1] == "pack":
            pack(sys.argv[2])
        elif sys.argv[1] == "unpack":
            unpack(sys.argv[2])
        else:
            raise ValueError("unknown operation")
    except Exception as e:
        print(f"Dependency cache skipped: {e}", file=sys.stderr)
        sys.exit(1)
