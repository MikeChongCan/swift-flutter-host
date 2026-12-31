"""Check the launcher launch mode used by the Android host apps and template."""

from pathlib import Path
import re
import unittest
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[2]
ANDROID = "{http://schemas.android.com/apk/res/android}"


class LauncherTest(unittest.TestCase):
    def test_cold_worker_selects_the_registered_gate_scene(self):
        gate = ROOT / "tests/gate0"
        manifest = ET.parse(gate / "app/android/app/src/main/AndroidManifest.xml")
        scene = next(node.get(ANDROID + "value") for node in manifest.findall("./application/meta-data")
                     if node.get(ANDROID + "name") == "dev.swift_host.backgroundScene")
        dart = (gate / "app/lib/gate.dart").read_text()
        swift = (gate / "swift/Sources/Gate0/Scenes.swift").read_text()
        dart_names = re.search(r"enum TestScene\s*\{([^}]+)\}", dart).group(1)
        swift_names = re.search(r"enum SceneNumber: Int32\s*\{\s*case ([^}]+)\}", swift).group(1)
        cases = [name.strip() for name in dart_names.split(",")]
        self.assertEqual(cases, [name.strip() for name in swift_names.replace(" = 0", "").split(",")])
        self.assertEqual(int(scene), cases.index("backgroundTask"))

    def test_launcher_reuses_the_activity_at_the_top_of_its_task(self):
        for app in (
            "tests/gate0/app",
            "cli/Templates/Project/flutter/app",
            "examples/todo/flutter/app",
        ):
            with self.subTest(app=app):
                manifest = ET.parse(ROOT / app / "android/app/src/main/AndroidManifest.xml")
                launchers = []
                for activity in manifest.findall("./application/activity"):
                    for intent in activity.findall("intent-filter"):
                        actions = {node.get(ANDROID + "name") for node in intent.findall("action")}
                        categories = {node.get(ANDROID + "name") for node in intent.findall("category")}
                        if "android.intent.action.MAIN" in actions and "android.intent.category.LAUNCHER" in categories:
                            launchers.append(activity)
                self.assertEqual(len(launchers), 1)
                self.assertEqual(launchers[0].get(ANDROID + "launchMode"), "singleTop")

    def test_gate_cover_is_private(self):
        manifest = ET.parse(ROOT / "tests/gate0/app/android/app/src/main/AndroidManifest.xml")
        cover = next(
            activity for activity in manifest.findall("./application/activity")
            if activity.get(ANDROID + "name") == ".CoverActivity"
        )
        self.assertEqual(cover.get(ANDROID + "exported"), "false")
        self.assertIsNone(cover.find("intent-filter"))


if __name__ == "__main__":
    unittest.main()
