package dev.gate.threads

import android.os.Build
import android.os.Looper
import android.os.Process
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "threads").setMethodCallHandler { _, result ->
            // -1: this handler does not run on Android's main looper.
            val main = if (Looper.myLooper() == Looper.getMainLooper()) Process.myTid() else -1
            result.success(mapOf("mainLooper" to main, "model" to Build.MODEL.replace(' ', '_'), "sdk" to Build.VERSION.SDK_INT))
        }
    }
}
