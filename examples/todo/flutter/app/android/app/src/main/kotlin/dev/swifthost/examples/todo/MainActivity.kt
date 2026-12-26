package dev.swifthost.examples.todo

import android.os.Bundle
import android.system.Os
import io.flutter.embedding.android.FlutterActivity

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        // Give Swift the application's private directory before starting Dart.
        Os.setenv("TODO_FILES_DIR", filesDir.absolutePath, true)
        super.onCreate(savedInstanceState)
    }
}
