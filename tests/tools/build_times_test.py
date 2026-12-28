from contextlib import closing
import json
from pathlib import Path
import sqlite3
import subprocess
import sys
import tempfile
import unittest


SCRIPT = Path(__file__).resolve().parents[2] / ".github/build-times.py"


def clang_key(output, source):
    return (f"CP1:target-Native-PACKAGE-TARGET:Native-:Release:CompileC {output} {source} normal x86_64 clang").encode()


def swift_key(module):
    label = f"P2:target-{module}-PACKAGE-TARGET:{module}-:Release:task-hash".encode()
    return b"X" + len(label).to_bytes(4, "little") + label + b"\xff\x00swift-driver-job-execution"


class BuildTimesTests(unittest.TestCase):
    def setUp(self):
        directory = tempfile.TemporaryDirectory()
        self.addCleanup(directory.cleanup)
        self.root = Path(directory.name)
        self.output = self.root / "timings.json"

    def database(self, relative, rows):
        path = self.root / relative / "XCBuildData/build.db"
        path.parent.mkdir(parents=True)
        with closing(sqlite3.connect(path)) as connection:
            connection.executescript("""
                CREATE TABLE info (id INTEGER PRIMARY KEY, iteration INTEGER);
                INSERT INTO info VALUES (0, 2);
                CREATE TABLE key_names (id INTEGER PRIMARY KEY, key STRING);
                CREATE TABLE rule_results (key_id INTEGER PRIMARY KEY, start REAL, end REAL,
                                           built_at INTEGER, computed_at INTEGER);
            """)
            for key_id, (key, start, end, built_at, computed_at) in enumerate(rows, start=1):
                connection.execute("INSERT INTO key_names VALUES (?, CAST(? AS TEXT))", (key_id, key))
                connection.execute("INSERT INTO rule_results VALUES (?, ?, ?, ?, ?)",
                                   (key_id, start, end, built_at, computed_at))
            connection.commit()
        return path

    def run_tool(self):
        result = subprocess.run([sys.executable, str(SCRIPT), str(self.root), str(self.output)],
                                check=True, capture_output=True, text=True)
        return json.loads(self.output.read_text(encoding="utf-8")), result.stdout

    def test_latest_iteration_and_wall_union(self):
        link = b"CP2:target-UICore-PACKAGE-PRODUCT:App.UICore-:Release:Ld /build/libUI.so normal"
        gate = b"CP0:target-UICore-PACKAGE-TARGET:UICore-:Release:Gate UICore--immediate"
        database = self.database("nested/with # space", [
            (clang_key("/build/first.o", "/code/Sources/Native/first.c"), 10, 15, 2, 2),
            (clang_key("/build/second.o", "/code/Sources/Native/second.c"), 12, 17, 2, 1),
            (clang_key(r"C:\build dir\file.obj", r"C:\code dir\Sources\Native\some file.cpp"), 20, 22, 2, 2),
            (swift_key("UICore"), 18, 20, 2, 2),
            (link, 16, 18, 2, 2),
            (gate, 5, 100, 2, 2),
            (swift_key("FromAnEarlierRun"), 100, 200, 1, 1),
        ])
        original = database.read_bytes()
        report, summary = self.run_tool()
        self.assertEqual(database.read_bytes(), original)
        entry, = report["databases"]
        self.assertEqual(entry["path"], "nested/with # space/XCBuildData/build.db")
        self.assertEqual(entry["iteration"], 2)
        self.assertEqual((entry["task_count"], entry["wall_seconds"], entry["work_seconds"]), (5, 12, 16))
        self.assertIn("| Native | C | 2 | 7.00 | 10.00 |", summary)
        self.assertIn("| Native | C++ | 1 | 2.00 | 2.00 |", summary)
        self.assertIn("| UICore | Link | 1 | 2.00 | 2.00 |", summary)
        self.assertIn("| UICore | Swift | 1 | 2.00 | 2.00 |", summary)
        self.assertEqual(entry["tasks"][1]["computed_iteration"], 1)
        self.assertEqual(entry["tasks"][-1]["files"], ["Sources/Native/some file.cpp"])
        self.assertEqual(next(task for task in entry["tasks"] if task["language"] == "Swift")["files"], [])
        self.assertNotIn("task-hash", self.output.read_text(encoding="utf-8"))

    def test_text_swift_compile_and_independent_database_clocks(self):
        path = b'CP2:target-UICore-PACKAGE-TARGET:UICore-SDKROOT:windows:Release:SwiftCompile normal x86_64 '
        command = path + rb'"C:\code dir\Sources\UICore\first file.swift" "C:\code\Sources\UICore\other.swift"'
        self.database("one", [(command, 4, 5, 2, 2)])
        self.database("two", [(command, 4, 6, 2, 2)])
        report, _ = self.run_tool()
        one, two = report["databases"]
        self.assertEqual([one["wall_seconds"], two["wall_seconds"]], [1, 2])
        self.assertEqual(one["tasks"][0]["files"], ["Sources/UICore/first file.swift", "Sources/UICore/other.swift"])

    def test_missing_database_writes_empty_artifact(self):
        report, summary = self.run_tool()
        self.assertEqual(report["databases"], [])
        self.assertIn("No task timings are available", summary)

    def test_unreadable_database_reports_error(self):
        path = self.root / "XCBuildData/build.db"
        path.parent.mkdir()
        path.write_bytes(b"not a database")
        report, summary = self.run_tool()
        self.assertIn("error", report["databases"][0])
        self.assertIn("Unable to read task timings", summary)


if __name__ == "__main__":
    unittest.main()
