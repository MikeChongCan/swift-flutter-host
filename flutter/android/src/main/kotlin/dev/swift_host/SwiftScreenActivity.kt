package dev.swift_host

import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.util.Log
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.FlutterEngineCache
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import java.util.UUID

/**
 * One full-screen visit from a native app. A process can show one Swift screen
 * at a time. The engine cache owns no Activity or app model between visits.
 * Encode only at this boundary. Android Back returns RESULT_CANCELED.
 */
abstract class SwiftScreenActivity : FlutterActivity(), SwiftHostPlugin.ScreenHost {
    protected abstract fun screenArguments(savedState: Bundle?): String
    protected abstract fun onScreenChange(json: String)
    protected abstract fun screenResult(json: String): Intent?
    protected open fun onScreenReady() {}

    private val owner = UUID.randomUUID().toString()
    private var channel: MethodChannel? = null
    private var ready = false

    final override fun provideFlutterEngine(context: Context): FlutterEngine {
        val cache = FlutterEngineCache.getInstance()
        cache.get(CHANNEL)?.let {
            Log.d(TAG, "reuse engine=${it.engineId}")
            return it
        }
        // Constructing an engine also registers the module's plugins and loads
        // Swift. Only do that here, never in the native Application or launcher.
        val engine = FlutterEngine(context.applicationContext)
        check(engine.plugins.has(SwiftHostPlugin::class.java)) { "Missing swift_host in Flutter module" }
        engine.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault())
        cache.put(CHANNEL, engine)
        Log.d(TAG, "create engine=${engine.engineId}")
        return engine
    }

    final override fun shouldDestroyEngineWithHost() = false
    final override fun shouldHandleDeeplinking() = false
    final override fun shouldRestoreAndSaveState() = false // Plugin and Activity bundles still restore.

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        val messages = MethodChannel(requireNotNull(flutterEngine).dartExecutor.binaryMessenger, CHANNEL)
        channel = messages
        messages.setMethodCallHandler { call, result ->
            if (call.argument<String>("owner") != owner || isFinishing || isDestroyed) {
                result.success(null)
                return@setMethodCallHandler
            }
            try {
                val json = requireNotNull(call.argument<String>("json"))
                when (call.method) {
                    "change" -> onScreenChange(json)
                    "result" -> {
                        screenResult(json)?.let { setResult(RESULT_OK, it) }
                        finish()
                    }
                    else -> return@setMethodCallHandler result.notImplemented()
                }
                result.success(null)
            } catch (_: IllegalArgumentException) {
                result.error("invalid_message", "Invalid Swift screen message", null)
                fail()
            }
        }
        messages.invokeMethod("open", payload(screenArguments(savedInstanceState)), object : MethodChannel.Result {
            override fun success(result: Any?) {
                if (channel !== messages || isFinishing || isDestroyed) return
                ready = true
                Log.d(TAG, "open session=$result restored=${savedInstanceState != null}")
                onScreenReady()
            }
            override fun error(code: String, message: String?, details: Any?) = fail()
            override fun notImplemented() = fail()
        })
    }

    /** Send updates from the main thread after onScreenReady. Ignore late completions. */
    protected fun updateScreen(json: String) {
        if (ready && !isFinishing && !isDestroyed) channel?.invokeMethod("update", payload(json))
    }

    private fun payload(json: String) = mapOf("owner" to owner, "json" to json)

    private fun fail() {
        Log.e(TAG, "Swift screen could not handle the message")
        if (!isFinishing && !isDestroyed) finish()
    }

    final override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // Flutter 3.50 detaches the view before this callback but leaves both
        // handlers pointing to it. The next FlutterView installs its own pair.
        flutterEngine.scribeChannel.setScribeMethodHandler(null)
        flutterEngine.dartExecutor.binaryMessenger.setMessageHandler("flutter/keyboard", null)
        ready = false
        val messages = channel
        channel = null
        messages?.setMethodCallHandler(null)
        messages?.invokeMethod("close", mapOf("owner" to owner), CloseReply)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private object CloseReply : MethodChannel.Result {
        override fun success(result: Any?) { Log.d(TAG, "closed ffiBytes=$result") }
        override fun error(code: String, message: String?, details: Any?) { Log.e(TAG, "close failed") }
        override fun notImplemented() { Log.e(TAG, "close unavailable") }
    }

    private companion object {
        const val TAG = "SwiftScreen"
        const val CHANNEL = "dev.swift_host/screen"
    }
}
