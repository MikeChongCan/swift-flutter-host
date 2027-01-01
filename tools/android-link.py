#!/usr/bin/env python3
"""Prepare Android app linker flags and optional data from the unmodified SDK."""
import argparse
import hashlib
import json
from pathlib import Path
import re
import struct
import subprocess
import sys


def check_curl_host(sdk, arch):
    # An archive consumer can select an Android SDK independently of the
    # host compiler. Check the library that defines the wrapped functions.
    checked = {
        "aarch64": "382a6b86c2a0040163444fc8355d6a4c88a1c223d179bc63010495c301f70919",
        "armv7": "83daa8d76a13343da3cd5c2619eb7cde29caa1bd4f8ac5e2cc2bbba23bfdb48b",
        "x86_64": "2c1375726caeab9075384326a475482d7cc68eedffa783042d17d8f6ec2cb556",
    }
    path = sdk / f"swift-resources/usr/lib/swift_static-{arch}/android/lib_CFURLSessionInterface.a"
    try:
        actual = hashlib.sha256(path.read_bytes()).hexdigest()
    except OSError as error:
        sys.exit(f"error: cannot check the FoundationNetworking hooks for {arch}: {error}")
    if actual != checked.get(arch):
        sys.exit(f"error: unexpected {path} (SHA-256 {actual}). Use the Swift 6.4.4 Android SDK. "
                 "Before upgrading, recheck CFURLSessionCurlHostIsEqual and the socket hooks with "
                 "tests/foundation/check-curl-host and tests/foundation/check-waiting-request.")


def foundation_toolset(folder):
    """Check the resolved symbols, including linker settings from app packages."""
    # With both --wrap and the old --defsym, LLD makes the wrapper call
    # itself. __real_ is a linker spelling, not a symbol in the stripped
    # library. Preserve the result of the comparison for android-check.
    name = "CFURLCreateWithFileSystemPathRelativeToBase"
    legacy = f"--defsym=__real_{name}={name}"
    script = f'''__swift_host_cfurl_distinct = DEFINED(__wrap_{name}) ? __real_{name} != __wrap_{name} : 0;
ASSERT(!DEFINED(__wrap_{name}) || __swift_host_cfurl_distinct,
       "Remove -Xlinker {legacy} from Package.swift. The framework already wraps this function.")
'''
    folder.mkdir(parents=True, exist_ok=True)
    # A different script must change the link command even in a warm build.
    guard = folder / ("cfurl-" + hashlib.sha256(script.encode()).hexdigest()[:16] + ".ld")
    guard.write_text(script)
    settings = json.loads(Path(__file__).with_name("android-foundation-links.json").read_text())
    settings["linker"]["extraCLIOptions"].append("--script=" + str(guard.resolve()))
    (folder / "links.json").write_text(json.dumps(settings))


# Resource bundles are slices of the original data. Keep shared pools, Unicode
# properties, time zone rules, converters, dictionaries and all other non-locale
# items. Preserve ICU's own ordering, header (including copyright) and alignment.
def subset(data, languages, required=()):
    header = int.from_bytes(data[:2], "little")
    if (data[2:4] != b"\xda\x27" or data[8:11] != b"\x00\x00\x02"
            or data[12:17] != b"CmnD\x01" or header % 16):
        raise ValueError("expected a little-endian ICU common-data archive")
    body = data[header:]
    count, = struct.unpack_from("<I", body)
    if not 0 < count < len(body) // 8:
        raise ValueError("invalid ICU item count")
    entries = list(struct.iter_unpack("<II", body[4:4 + 8 * count]))
    kept = []
    available = set()
    for (name, start), (_, end) in zip(entries, entries[1:] + [(0, len(body))]):
        if not 4 + 8 * count <= name < entries[0][1] or not start < end <= len(body) or start % 16:
            raise ValueError("invalid ICU package offsets")
        key = body[name:body.index(b"\0", name, entries[0][1])]
        path = key.decode("ascii").split("/", 1)[1]
        match = re.fullmatch(r"([a-z]{2,3})(?:_(?:[A-Z0-9][A-Za-z0-9_]*)?)?\.res", path.split("/")[-1])
        if match:
            language = match[1]
            if path == language + ".res":
                available.add(language)
            if language not in languages and path not in required:
                continue
        kept.append((key, start, end))
    missing = languages - available
    if missing:
        raise ValueError("no ICU locale data for " + ", ".join(sorted(missing)))
    result = bytearray(struct.pack("<I", len(kept)) + bytes(8 * len(kept)))
    offsets = []
    for key, _, _ in kept:
        offsets.append(len(result))
        result.extend(key + b"\0")
    result.extend(b"\xaa" * (-len(result) % 16))
    for i, (_, start, end) in enumerate(kept):
        struct.pack_into("<II", result, 4 + 8 * i, offsets[i], len(result))
        result.extend(body[start:end])
    return data[:header] + result


def checked_subset(data, languages, destination):
    # CLDR aliases can cross language families (e.g. zh_Hant_HK -> yue).
    # Ask ICU for dependencies rather than maintaining our own locale graph.
    required = set()
    while True:
        filtered = subset(data, languages, required)
        destination.write_bytes(filtered)
        result = subprocess.run(["icupkg", "--auto_toc_prefix", "-l", destination],
                                stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, text=True)
        if result.returncode == 0 and not result.stderr:
            return filtered
        missing = set(re.findall(r"depends on missing item (\S+)", result.stderr))
        if not missing - required:
            raise ValueError("icupkg could not verify the subset: " + result.stderr[:500])
        required.update(missing)


def build(args):
    folder = args.output.resolve()
    folder.mkdir(parents=True, exist_ok=True)
    script = folder / "swift.map"
    script.write_text("{ local: $s*; };\n")
    flags = ["--gc-sections", "--icf=safe", "--version-script=" + str(script)]
    if args.languages:
        flags.extend(icu_objects(args))
    (folder / "link.json").write_text(json.dumps({
        "schemaVersion": "1.0", "linker": {"extraCLIOptions": flags},
    }))


def icu_objects(args):
    languages = set(args.languages.split(","))
    if not all(re.fullmatch("[a-z]{2,3}", lang) for lang in languages):
        raise ValueError("use comma-separated lowercase language codes, for example en,fr,zh")
    # A new selection needs a new linker command even when the app is unchanged.
    policy = "," + ",".join(sorted(languages)) + ","
    source = Path(__file__).resolve().with_name("android-icu.c")
    key = hashlib.sha256(policy.encode() + args.arch.encode() + source.read_bytes() + Path(__file__).read_bytes())
    folder = args.output.resolve() / key.hexdigest()[:16]
    folder.mkdir(parents=True, exist_ok=True)
    tools = args.bin.resolve()
    archive = args.sdk / f"swift-resources/usr/lib/swift_static-{args.arch}/android/lib_FoundationICU.a"
    raw = subprocess.check_output([tools / "llvm-ar", "p", archive, "icu_packaged_data.cpp.o"])
    obj = folder / "original.o"
    obj.write_bytes(raw)
    symbols = subprocess.check_output([tools / "llvm-nm", obj], text=True)
    symbol, = re.findall(r" R (icudt[0-9]+_dat)$", symbols, re.M)
    subprocess.run([tools / "llvm-objcopy", "--dump-section", f".rodata.{symbol}=input.dat", obj],
                   cwd=folder, check=True)
    obj.unlink()
    data = (folder / "input.dat").read_bytes()
    filtered = checked_subset(data, languages, folder / "locales.dat")
    # The SDK archive can appear before our objects. Redirect references at
    # link time so its original member is never pulled in for this symbol.
    original = symbol
    symbol = "__wrap_" + original
    (folder / "data.S").write_text(f"""
.section .rodata.{symbol},"a",%progbits
.balign 16
.global {symbol}
.hidden {symbol}
.type {symbol}, %object
{symbol}:
.incbin "locales.dat"
.size {symbol}, .-{symbol}
""")
    flags = [tools / "clang", "--target=" + args.target, "-fPIC", "-Os", "-c"]
    subprocess.run([*flags, "data.S", "-o", "data.o"], cwd=folder, check=True)
    subprocess.run([*flags, "-fvisibility=hidden", source,
                    f'-DSF_LANGUAGES="{policy}"', "-o", "locales.o"], cwd=folder, check=True)
    print(f"ICU data {len(data)} -> {len(filtered)} bytes. Only {policy.strip(',')} supported. "
          "Requests for other languages will log a warning and may fall back.", file=sys.stderr)

    return ["--wrap=" + original, str(folder / "data.o"), str(folder / "locales.o"),
            "--wrap=swift_ures_open", "--wrap=swift_ures_openDirect", "--wrap=swift_ures_openNoDefault"]


if __name__ == "__main__":
    if len(sys.argv) == 5 and sys.argv[1] == "--foundation":
        check_curl_host(Path(sys.argv[3]), sys.argv[4])
        foundation_toolset(Path(sys.argv[2]))
        sys.exit(0)
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("languages")
    parser.add_argument("sdk", type=Path)
    parser.add_argument("bin", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--arch", default="aarch64", choices=("aarch64", "x86_64", "armv7"))
    parser.add_argument("--target", default="aarch64-linux-android28")
    try:
        build(parser.parse_args())
    except (ValueError, OSError, struct.error, subprocess.CalledProcessError) as error:
        sys.exit(f"ICU filtering failed: {error}")
