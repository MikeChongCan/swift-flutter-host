"""Cases that class-name searches in a shrunk APK miss."""
from io import BytesIO
from pathlib import Path
import runpy
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET
import zipfile


tool = runpy.run_path(str(Path(__file__).resolve().parents[2] / "tools/android-dex"))
check = tool["check"]
manifest = ET.fromstring("""
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="test.app">
  <application android:name="android.app.Application" android:backupAgent=".Backup" android:appComponentFactory="Factory">
    <activity android:name="test.app.Home">
      <intent-filter><action android:name="android.intent.action.VIEW" /></intent-filter>
    </activity>
    <activity-alias android:name=".Alias" android:targetActivity=".Home" />
    <service android:name=".Sync" />
    <receiver android:name=".Receiver" />
    <provider android:name="androidx.startup.InitializationProvider">
      <meta-data android:name="test.app.Init" android:value="androidx.startup"/>
      <meta-data android:name="test.app.Label" android:value="label"/>
    </provider>
  </application>
</manifest>
""")
components = {"test.app." + name for name in ("Backup", "Factory", "Home", "Sync", "Receiver", "Init")} | {tool["STARTUP"]}
database = "androidx.work.impl.WorkDatabase_Impl"
merger = "androidx.work.OverwritingInputMerger"
diagnostics = "androidx.work.impl.workers.DiagnosticsWorker"


def concrete(*params):
    cls = ET.Element("class", visibility="public", abstract="false")
    init = ET.SubElement(cls, "constructor", static="false", visibility="public")
    for param in params:
        ET.SubElement(init, "parameter", type=param)
    return cls


def bridge():
    cls = ET.Element("class", visibility="package")
    method = ET.SubElement(cls, "method", name="attach", static="true", visibility="package")
    method.set("return", "void")
    ET.SubElement(method, "parameter", type="android.content.Context")
    return cls


class DexTest(unittest.TestCase):
    def setUp(self):
        self.classes = {name: concrete() for name in components}
        self.app = ET.fromstring(ET.tostring(manifest))
        self.components = self.app.find("application")
        self.provider = self.components.find("provider")

    def enable_work(self):
        android = tool["ANDROID"]
        ET.SubElement(self.provider, "meta-data", {android + "name": tool["WORK"], android + "value": "androidx.startup"})
        receiver = "androidx.work.impl.diagnostics.DiagnosticsReceiver"
        ET.SubElement(self.components, "receiver", {android + "name": receiver})
        self.classes.update({name: concrete() for name in (tool["WORK"], database, merger, receiver)})
        self.classes[tool["BRIDGE"]] = bridge()
        for worker in (tool["TRANSFER"], diagnostics):
            self.classes[worker] = concrete(*tool["WORKER"])

    def test_manifest_components_and_startup_when_transfers_are_omitted(self):
        self.assertEqual(tool["manifest_classes"](self.app), components)
        check(self.app, self.classes)
        for name in components:
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, name):
                check(self.app, {k: v for k, v in self.classes.items() if k != name})
        with self.assertRaisesRegex(ValueError, "Startup metadata"):
            check(self.app, self.classes, transfers=True)

    def test_foreground_starter_excludes_the_bridge_and_work_database(self):
        check(self.app, self.classes, foreground_only=True)
        for name in (tool["TRANSFER"], tool["BRIDGE"], "dev.swift_host.BackgroundTasks",
                     "dev.swift_host.BackgroundTaskWorker", database, "androidx.room.RoomDatabase"):
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, "unexpected " + name):
                check(self.app, {**self.classes, name: concrete()}, foreground_only=True)
        self.enable_work()
        check(self.app, self.classes, transfers=True)
        with self.assertRaisesRegex(ValueError, "unexpected " + tool["WORK"]):
            check(self.app, self.classes, foreground_only=True)

    def test_module_needs_the_public_registration_method_after_shrinking(self):
        android, name = tool["ANDROID"], tool["REGISTRANT"]
        ET.SubElement(self.components, "meta-data", {android + "name": "flutterProjectType", android + "value": "module"})
        with self.assertRaisesRegex(ValueError, name):
            check(self.app, self.classes)
        cls = self.classes[name] = concrete()
        method = ET.SubElement(cls, "method", name="registerWith", static="true", visibility="public")
        method.set("return", "void")
        ET.SubElement(method, "parameter", type="io.flutter.embedding.engine.FlutterEngine")
        check(self.app, self.classes)
        for element in (method, cls):
            element.set("visibility", "package")
            with self.assertRaisesRegex(ValueError, name):
                check(self.app, self.classes)
            element.set("visibility", "public")

    def test_scheduler_without_transfers(self):
        with self.assertRaisesRegex(ValueError, "Startup metadata"):
            check(self.app, self.classes, tasks=True)
        self.enable_work()
        del self.classes[tool["BRIDGE"]], self.classes[tool["TRANSFER"]]
        with self.assertRaisesRegex(ValueError, "BackgroundTasks"):
            check(self.app, self.classes, tasks=True)
        self.classes["dev.swift_host.BackgroundTasks"] = bridge()
        with self.assertRaisesRegex(ValueError, "BackgroundTaskWorker"):
            check(self.app, self.classes)
        self.classes["dev.swift_host.BackgroundTaskWorker"] = concrete(*tool["WORKER"])
        check(self.app, self.classes, tasks=True)
        self.classes["dev.swift_host.BackgroundTaskWorker"] = concrete()
        with self.assertRaisesRegex(ValueError, "WorkerParameters"):
            check(self.app, self.classes)

    def test_database_present_but_constructor_removed(self):
        self.enable_work()
        check(self.app, self.classes, transfers=True)
        cls = self.classes[database]
        cls.remove(cls.find("constructor"))
        with self.assertRaisesRegex(ValueError, r"WorkDatabase_Impl\.<init>\(\)"):
            check(self.app, self.classes)

    def test_static_initializer_private_wrong_signature_and_abstract(self):
        self.enable_work()
        for name, attribute, value in [(database, "static", "true"), (merger, "visibility", "private"),
                                       ("test.app.Init", "visibility", "protected")]:
            with self.subTest(name=name), self.assertRaisesRegex(ValueError, name):
                bad = concrete()
                bad.find("constructor").set(attribute, value)
                check(self.app, {**self.classes, name: bad})
        for worker in (tool["TRANSFER"], diagnostics):
            with self.subTest(worker=worker), self.assertRaisesRegex(ValueError, "WorkerParameters"):
                check(self.app, {**self.classes, worker: concrete()})
        self.classes[database].set("abstract", "true")
        with self.assertRaisesRegex(ValueError, "concrete class"):
            check(self.app, self.classes)

    def test_missing_bridges_and_methods(self):
        self.enable_work()
        with self.assertRaisesRegex(ValueError, "OfflineText"):
            check(self.app, self.classes, ocr=True)
        self.classes[tool["BRIDGE"]].find("method").set("static", "false")
        with self.assertRaisesRegex(ValueError, "attach"):
            check(self.app, self.classes)
        del self.classes[tool["BRIDGE"]]
        with self.assertRaisesRegex(ValueError, "BackgroundTransfers"):
            check(self.app, self.classes)

    def test_every_dex_contributes_definitions(self):
        with zipfile.ZipFile(BytesIO(), "w") as apk:
            apk.writestr("classes.dex", b"One")
            apk.writestr("classes2.dex", b"Two")
            apk.writestr("assets/classes.dex", b"Asset")

            def dump(command):
                name = command[-1].read_bytes()
                return b'<api><package name="app"><class name="' + name + b'"/></package></api>'

            with patch("subprocess.check_output", side_effect=dump):
                self.assertEqual(set(tool["dex_classes"](apk, "dexdump")), {"app.One", "app.Two"})


if __name__ == "__main__":
    unittest.main()
