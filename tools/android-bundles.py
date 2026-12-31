#!/usr/bin/env python3
"""Ship SwiftPM resource bundles with the Android app that links them."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import shutil
import sys
import tempfile
import zipfile


ASSETS = Path("android/app/src/main/assets/swift-host-bundles")
ARCHIVE = re.compile(r"[0-9a-f]{64}\.zip")


def bundle_names(products):
    """Walk the pinned Swift Build plan. Old and test bundles can still be in Products."""
    plan = products.parents[2] / "manifest.pif"
    targets = {entry["contents"]["guid"]: entry["contents"] for entry in json.loads(plan.read_text())
               if entry["type"] == "target"}
    roots = []
    for guid, target in targets.items():
        if not guid.startswith("PACKAGE-PRODUCT:") or target.get("productTypeIdentifier") != "com.apple.product-type.library.dynamic":
            continue
        for config in target["buildConfigurations"]:
            name = config["buildSettings"].get("PRODUCT_NAME")
            if name and (products / f"lib{name}.so").is_file():
                roots.append(guid)
                break
    if not roots and any(products.glob("*.bundle")):
        raise ValueError(f"cannot identify the app's SwiftPM products in {plan}")

    seen, names = set(), set()
    while roots:
        guid = roots.pop()
        if guid in seen:
            continue
        seen.add(guid)
        target = targets[guid]
        if target.get("productTypeIdentifier") == "com.apple.product-type.bundle":
            name = target["name"]
            if not name or Path(name).name != name or "\\" in name:
                raise ValueError(f"invalid SwiftPM bundle name {name!r}")
            names.add(name + ".bundle")
        for edge in target["dependencies"]:
            filters = edge.get("platformFilters")
            if not filters or any(f["platform"] == "android" for f in filters):
                roots.append(edge["guid"])
    return sorted(names)


def digest(stream):
    sha = hashlib.sha256()
    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
        sha.update(chunk)
    return sha.hexdigest()


def archives(app):
    folder = app / ASSETS
    if folder.is_symlink():
        raise ValueError(f"unexpected symlink at {folder}")
    if not folder.exists():
        return []
    files = list(folder.iterdir())
    if any(f.is_symlink() or not f.is_file() or not ARCHIVE.fullmatch(f.name) for f in files):
        raise ValueError(f"{folder} is reserved for generated Swift package assets")
    return files


def pack(products, app):
    previous = archives(app)
    names = bundle_names(products)
    if names:
        folder = app / ASSETS
        folder.mkdir(parents=True, exist_ok=True)
        with tempfile.TemporaryDirectory(dir=folder) as work:
            output = Path(work) / "resources.zip"
            with zipfile.ZipFile(output, "w") as destination:
                for name in names:
                    bundle = products / name
                    if bundle.is_symlink() or not bundle.is_dir():
                        raise ValueError(f"missing SwiftPM resource bundle {bundle}")
                    files = 0
                    for item in sorted(bundle.rglob("*")):
                        if item.is_symlink() or "\\" in item.name:
                            raise ValueError(f"unsupported SwiftPM resource path {item}")
                        if item.is_dir():
                            continue
                        # Stable order, timestamps and modes give warm launches the same cache key.
                        info = zipfile.ZipInfo(item.relative_to(products).as_posix())
                        info.compress_type = zipfile.ZIP_DEFLATED
                        with item.open("rb") as src, destination.open(info, "w") as dst:
                            shutil.copyfileobj(src, dst)
                        files += 1
                    if not files:
                        raise ValueError(f"empty SwiftPM bundle {bundle}")
            with output.open("rb") as src:
                packaged = folder / (digest(src) + ".zip")
            if packaged in previous:
                previous.remove(packaged)
            output.replace(packaged)
        print("Swift package assets:", ", ".join(names))
    for old in previous:
        old.unlink()


def verify(app, apk):
    expected = archives(app)
    with zipfile.ZipFile(apk) as release:
        actual = [name for name in release.namelist() if name.startswith("assets/swift-host-bundles/")]
        if len(expected) > 1 or actual != ["assets/swift-host-bundles/" + f.name for f in expected]:
            raise ValueError("APK lacks the current Swift package assets. Run android-swift and rebuild the APK.")
        for name in actual:
            with release.open(name) as src:
                if digest(src) != expected[0].stem:
                    raise ValueError("packaged Swift resource archive does not match its content key")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="action", required=True)
    build = sub.add_parser("pack")
    build.add_argument("products", type=Path)
    build.add_argument("app", type=Path)
    check = sub.add_parser("verify")
    check.add_argument("app", type=Path)
    check.add_argument("apk", type=Path)
    args = parser.parse_args()
    try:
        if args.action == "pack":
            pack(args.products, args.app)
        else:
            verify(args.app, args.apk)
    except (OSError, ValueError, KeyError, zipfile.BadZipFile) as error:
        sys.exit(f"error: Android SwiftPM resources: {error}")
