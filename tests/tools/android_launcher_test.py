"""Check the launcher launch mode used by the Android host apps and template."""

from pathlib import Path
import unittest
import xml.etree.ElementTree as ET


ROOT = Path(__file__).resolve().parents[2]
ANDROID = "{http://schemas.android.com/apk/res/android}"


class LauncherTest(unittest.TestCase):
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
