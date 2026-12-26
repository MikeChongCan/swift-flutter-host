import importlib.machinery
import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[2]
EXAMPLE = ROOT / "examples/todo"
LOADER = importlib.machinery.SourceFileLoader("share_tool", str(ROOT / "tools/share"))
SPEC = importlib.util.spec_from_loader(LOADER.name, LOADER)
share = importlib.util.module_from_spec(SPEC)
sys.modules[LOADER.name] = share
LOADER.exec_module(share)


class ShareTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.folder = Path(self.temp.name) / "todo"
        self.folder.mkdir()

    def write(self, relative, contents):
        path = self.folder / relative
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(contents, encoding="utf-8")
        return path

    def test_counts_code_lines_and_separates_packages_platforms_tests_and_generated(self):
        self.write("Packages/Alpha/Package.swift", "import PackageDescription\n// comment\nlet package = Package()\n")
        self.write("Packages/Alpha/Sources/Alpha.swift", "/* comment\nstill comment\n*/\nstruct Alpha {}\n")
        self.write("Packages/Alpha/Tests/AlphaTests.swift", "import Testing\n")
        self.write("Packages/Beta/Sources/Beta.swift", "struct Beta {}\n")
        self.write("apple/Sources/TodoApp.swift", "@main struct TodoApp {}\n")
        self.write("flutter/app/lib/main.dart", "void main() {}\n")
        self.write("flutter/app/windows/CMakeLists.txt", "# template comment\ncmake_minimum_required(VERSION 3.14)\nset(APP todo) # inline\n")
        self.write("flutter/app/windows/runner/icon.png", "not source text")
        self.write("flutter/framework/flutter/lib/Engine.dart", "class Engine {}\n")
        self.write("flutter/app/android/local.properties", "sdk.dir=ignored\n")
        self.write("flutter/app/android/app/src/main/java/GeneratedPluginRegistrant.java", "class Generated {}\n")
        self.write("generated.txt", "flutter/app/windows/CMakeLists.txt\nflutter/app/windows/runner/icon.png\n")

        report = share.measure(self.folder)

        self.assertEqual(report.totals, {
            "Shared": 4,
            "Apple only": 1,
            "Flutter only": 1,
            "Generated": 2,
            "Tests": 1,
        })
        self.assertIn(("Packages/Alpha", "Shared"), {(row.folder, row.category) for row in report.rows})
        self.assertIn(("Packages/Beta", "Shared"), {(row.folder, row.category) for row in report.rows})
        self.assertIn(("Packages/Alpha/Tests", "Tests"), {(row.folder, row.category) for row in report.rows})
        self.assertEqual(report.shared_percent, 100 * 4 / 6)
        markdown = share.render(report, markdown=True)
        self.assertIn("| Folder | Shared | Apple only | Flutter only | Generated | Tests |", markdown)
        self.assertIn("Shared code: 66.7%", markdown)

    def test_missing_generated_path_is_an_error(self):
        self.write("generated.txt", "flutter/windows/missing.cpp\n")
        with self.assertRaisesRegex(share.ShareError, "listed path does not exist"):
            share.measure(self.folder)

    def test_generated_path_cannot_escape_example(self):
        outside = Path(self.temp.name) / "outside.cpp"
        outside.write_text("int outside;\n", encoding="utf-8")
        self.write("generated.txt", "../outside.cpp\n")
        with self.assertRaisesRegex(share.ShareError, "path escapes"):
            share.measure(self.folder)

    def test_every_real_generated_path_exists(self):
        manifest = EXAMPLE / "generated.txt"
        self.assertTrue(manifest.is_file(), f"missing generated-file list: {manifest}")
        listed = [line.strip() for line in manifest.read_text(encoding="utf-8").splitlines() if line.strip()]
        self.assertTrue(listed, "generated.txt must list the unchanged template files")
        for relative in listed:
            with self.subTest(path=relative):
                path = EXAMPLE / relative
                self.assertTrue(path.is_file(), f"generated.txt lists a missing file: {relative}")
        self.assertEqual(len(listed), len(set(listed)), "generated.txt contains duplicate paths")
        self.assertEqual(len(share.generated_files(EXAMPLE)), len(listed))


if __name__ == "__main__":
    unittest.main()
