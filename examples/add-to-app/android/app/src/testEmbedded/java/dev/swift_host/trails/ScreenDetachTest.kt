package dev.swift_host.trails

import android.os.Looper
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterJNI
import io.flutter.embedding.engine.systemchannels.ScribeChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import io.flutter.plugin.platform.PlatformViewsController
import java.nio.ByteBuffer
import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.Robolectric
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [31])
class ScreenDetachTest {
    // Run Flutter's real embedding, view and channels. Only the native shell is
    // absent on the JVM. Record whether a keyboard query found a handler.
    private class Shell : FlutterJNI() {
        var handled: Boolean? = null
        override fun isAttached() = true
        override fun getIsSoftwareRenderingEnabled() = false
        override fun setSemanticsEnabled(enabled: Boolean) {}
        override fun setAccessibilityFeatures(flags: Int) {}
        override fun updateDisplayMetrics(id: Int, width: Float, height: Float, density: Float) {}
        override fun dispatchPlatformMessage(channel: String, data: ByteBuffer?, position: Int, responseId: Int) {}
        override fun cleanupMessageData(data: Long) {}
        override fun detachFromNativeAndReleaseResources() {}
        override fun invokePlatformMessageResponseCallback(id: Int, message: ByteBuffer, position: Int) {
            handled = true
        }
        override fun invokePlatformMessageEmptyResponseCallback(id: Int) {
            handled = false
        }

        fun keyboard(): Boolean {
            handled = null
            val request = StandardMethodCodec.INSTANCE.encodeMethodCall(MethodCall("getKeyboardState", null))
            request.flip()
            handlePlatformMessage("flutter/keyboard", request, 42, 0)
            shadowOf(Looper.getMainLooper()).idle()
            return checkNotNull(handled)
        }
    }

    private fun scribe(engine: FlutterEngine): Boolean {
        var handled = false
        val query = MethodCall(ScribeChannel.METHOD_IS_FEATURE_AVAILABLE, null)
        engine.scribeChannel.parsingMethodHandler.onMethodCall(query, object : MethodChannel.Result {
            override fun success(result: Any?) { handled = true }
            override fun error(code: String, message: String?, details: Any?) = error(code)
            override fun notImplemented() = error("Scribe query unavailable")
        })
        return handled
    }

    @Test fun detachedViewsStopAnsweringAndTheNextViewTakesOver() {
        val shell = Shell()
        val context = org.robolectric.RuntimeEnvironment.getApplication()
        val engine = FlutterEngine(context, null, shell, PlatformViewsController(), null, false)
        try {
            repeat(2) {
                val activity = Robolectric.buildActivity(EditorActivity::class.java).get()
                val view = FlutterView(activity)
                view.attachToFlutterEngine(engine)
                assertEquals(true to true, scribe(engine) to shell.keyboard())
                // FlutterActivity's delegate destroys the view before cleaning up the engine.
                view.detachFromFlutterEngine()
                activity.cleanUpFlutterEngine(engine)
                assertEquals(false to false, scribe(engine) to shell.keyboard())
            }
        } finally {
            engine.destroy()
        }
    }
}
