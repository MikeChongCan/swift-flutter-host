"""Add the Mac plug-in without changing the files already tested on Linux."""
import io
import json
from pathlib import Path
import sys
import tarfile


def finish(source, plugin, destination, commit):
    root = source.name.removesuffix(".tar.gz")
    manifest = root + "/manifest.json"
    mac = root + "/macros/macos-arm64/SwiftUIMacros"
    linux = root + "/macros/linux-x64/SwiftUIMacros"
    with tarfile.open(source, "r:gz") as src, tarfile.open(destination, "w:gz") as out:
        info = json.load(src.extractfile(manifest))
        if info["commit"] != commit:
            raise ValueError(f"{source.name}: commit {info['commit']}, expected {commit}")
        if info["target"] not in {"android-arm64", "android-x86_64", "android-armv7"}:
            raise ValueError(f"{source.name}: unexpected Android target {info['target']}")
        if info["hosts"] != ["linux-x64"]:
            raise ValueError(f"{source.name}: hosts {info['hosts']}, expected ['linux-x64']")
        names = src.getnames()
        if linux not in names or not src.getmember(linux).size:
            raise ValueError(f"{source.name}: missing or empty Linux plug-in")
        if mac in names:
            raise ValueError(f"{source.name}: already contains a Mac plug-in")
        if not plugin.is_file() or not plugin.stat().st_size:
            raise ValueError(f"{source.name}: missing or empty Mac plug-in at {plugin}")
        info["hosts"].append("macos-arm64")
        for entry in src:
            if entry.name == manifest:
                data = (json.dumps(info, indent=2) + "\n").encode()
                entry.size = len(data)
                out.addfile(entry, io.BytesIO(data))
            else:
                out.addfile(entry, src.extractfile(entry) if entry.isfile() else None)
        # As in tools/prebuilt, omit local ownership and make the plug-in executable.
        entry = tarfile.TarInfo(mac)
        entry.mode = 0o755
        entry.size = plugin.stat().st_size
        with plugin.open("rb") as data:
            out.addfile(entry, data)


if __name__ == "__main__":
    source, plugin, folder, commit = sys.argv[1:]
    finish(Path(source), Path(plugin), Path(folder) / Path(source).name, commit)
