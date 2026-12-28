"""Summarize compiler and linker task timings from Swift Build databases."""

import argparse
from collections import defaultdict
from contextlib import closing
import json
import math
from pathlib import Path
import re
import sqlite3


NOTE = ("Wall seconds are the union of recorded task intervals. Work seconds sum those intervals, "
        "including overlapping tasks. Neither measures CPU time or the build's critical path. "
        "Swift driver jobs can cover multiple files without recording their names. Cargo runs outside this database.")
TARGET = re.compile(rb"^C?P\d+:target-([A-Za-z0-9_.+-]+?)-PACKAGE-(?:TARGET|PRODUCT):")
COMMAND = re.compile(rb":(CompileC|SwiftCompile|SwiftEmitModule|SwiftDriver|Ld|Libtool|Link)(?: |$)")
C_SOURCE = re.compile(r'\.(?:o|obj)"?\s+(.+?)\s+normal(?:\s|$)', re.IGNORECASE)
SWIFT_SOURCE = re.compile(r'(?:[A-Za-z]:)?[/\\][^"\r\n]*?\.swift(?=\s|"|$)')
C_LANGUAGES = {".c": "C", ".cc": "C++", ".cpp": "C++", ".cxx": "C++", ".c++": "C++", ".C": "C++",
               ".m": "Objective-C", ".mm": "Objective-C++", ".s": "Assembly", ".S": "Assembly", ".asm": "Assembly"}


def source_name(path):
    parts = path.strip('"').replace("\\", "/").split("/")
    for index in range(len(parts) - 2, -1, -1):
        if parts[index] in {"Sources", "Tests"}:
            return "/".join(parts[index:])
    return parts[-1]


def task_details(key):
    if key.startswith(b"X"):
        # Dynamic commands store the task key first, prefixed by its little-endian size.
        end = 5 + int.from_bytes(key[1:5], "little")
        target = TARGET.match(key[5:end])
        payload = key[end:]
        if target and b"swift-driver-job-execution" in payload:
            return target[1].decode(), "Swift", "SwiftDriverJob", []
        if target and b"swift-driver-invocation" in payload:
            return target[1].decode(), "Swift", "SwiftDriverInvocation", []
        return None

    target = TARGET.match(key)
    command = COMMAND.search(key, target.end()) if target else None
    if not command:
        return None
    module, kind = target[1].decode(), command[1].decode()
    details = key[command.end():].decode(errors="replace")
    if kind == "CompileC":
        source = C_SOURCE.search(details)
        files = [source_name(source[1])] if source else []
        language = C_LANGUAGES.get(Path(files[0]).suffix, "C/C++") if files else "C/C++"
    elif kind.startswith("Swift"):
        files = sorted({source_name(path) for path in SWIFT_SOURCE.findall(details)})
        language = "Swift"
    else:
        files = []
        language = "Link"
    return module, language, kind, files


def totals(tasks):
    wall = work = covered_until = 0.0
    for task in sorted(tasks, key=lambda task: task["start_seconds"]):
        start, end = task["start_seconds"], task["end_seconds"]
        wall += max(0.0, end - max(start, covered_until))
        work += end - start
        covered_until = max(covered_until, end)
    return {"task_count": len(tasks), "wall_seconds": round(wall, 6), "work_seconds": round(work, 6)}


def read_timings(path):
    # The caller reads completed builds. Immutable mode also prevents SQLite from creating sidecar files.
    uri = path.resolve().as_uri() + "?mode=ro&immutable=1"
    with closing(sqlite3.connect(uri, uri=True)) as connection:
        row = connection.execute("SELECT iteration FROM info WHERE id = 0").fetchone()
        if row is None:
            raise ValueError("no Swift Build iteration in info")
        iteration = row[0]
        # Keys can contain binary data even when SQLite stores them as text. Old rows survive incremental builds.
        rows = connection.execute("""
            SELECT r.key_id, CAST(k.key AS BLOB), r.start, r.end, r.computed_at
            FROM rule_results AS r JOIN key_names AS k ON k.id = r.key_id
            WHERE r.built_at = ? AND r.start >= 0 AND r.end > r.start
            ORDER BY r.start, r.key_id
        """, (iteration,))
        tasks = []
        for key_id, key, start, end, computed_at in rows:
            details = task_details(key)
            if details is None or not (math.isfinite(start) and math.isfinite(end)):
                continue
            module, language, kind, files = details
            tasks.append({"key_id": key_id, "module": module, "language": language, "task": kind, "files": files,
                          "start_seconds": start, "end_seconds": end, "duration_seconds": round(end - start, 6),
                          "computed_iteration": computed_at})

    groups = defaultdict(list)
    for task in tasks:
        groups[task["module"], task["language"]].append(task)
    summary = [{"module": module, "language": language, **totals(entries)}
               for (module, language), entries in groups.items()]
    summary.sort(key=lambda entry: (-entry["wall_seconds"], entry["module"], entry["language"]))
    return {"iteration": iteration, **totals(tasks), "summary": summary, "tasks": tasks}


def collect(directory):
    databases = []
    for path in sorted(directory.rglob("XCBuildData/build.db")):
        database = {"path": path.relative_to(directory).as_posix()}
        try:
            database.update(read_timings(path))
        except (OSError, ValueError, sqlite3.Error) as error:
            database["error"] = str(error)
        databases.append(database)
    return {"note": NOTE, "databases": databases}


def print_summary(report):
    if not report["databases"]:
        print("No Swift Build database found. No task timings are available.")
        return
    print(NOTE)
    for database in report["databases"]:
        print(f'\n{database["path"]}')
        if "error" in database:
            print(f'Unable to read task timings: {database["error"]}')
            continue
        if not database["tasks"]:
            print(f'No timed compiler or linker tasks in iteration {database["iteration"]}.')
            continue
        print(f'Iteration {database["iteration"]}: {database["wall_seconds"]:.2f} s wall, '
              f'{database["work_seconds"]:.2f} s work across {database["task_count"]} tasks.\n')
        print("| Module | Language | Tasks | Wall seconds | Work seconds |")
        print("| --- | --- | ---: | ---: | ---: |")
        for entry in database["summary"]:
            print(f'| {entry["module"]} | {entry["language"]} | {entry["task_count"]} | '
                  f'{entry["wall_seconds"]:.2f} | {entry["work_seconds"]:.2f} |')


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("directory", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    report = collect(args.directory)
    args.output.write_text(json.dumps(report, indent=2, allow_nan=False) + "\n", encoding="utf-8")
    print_summary(report)


if __name__ == "__main__":
    main()
