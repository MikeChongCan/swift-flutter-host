package dev.gate.gate0

import android.app.Activity
import android.content.Intent
import android.graphics.Rect
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.util.Log
import android.view.MotionEvent
import android.view.WindowManager
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import dev.swift_host.PickerProbe
import dev.swift_host.StartupTrace
import dev.swift_host.ZoneProbe
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.android.FlutterView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

private const val REPLACE = "dev.gate.gate0.REPLACE"

class MainActivity : FlutterActivity() {
    private var connection: InputConnection? = null
    private var engine = 0
    private var selection = 0
    private var keyboard: KeyboardProbe? = null

    override fun startActivityForResult(intent: Intent, requestCode: Int) {
        val probe = this.intent.getStringExtra("cold") == "picker"
        if (probe && intent.type == "image/*") {
            // Both the photo picker and its document fallback use this type.
            Handler(Looper.getMainLooper()).post {
                onActivityResult(requestCode, Activity.RESULT_OK, PickerProbe.photos(this))
            }
        } else if (probe && intent.action == Intent.ACTION_OPEN_DOCUMENT) {
            PickerProbe.choose(this, requestCode, selection++)
        } else {
            super.startActivityForResult(intent, requestCode)
        }
    }

    /** Its engine goes on until the next one has attached. */
    private var previous: MainActivity? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        StartupTrace.activityCreated()
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        // The phone's keyboard stays away: the test types through Flutter's own InputConnection and must be the only one.
        when (intent.getStringExtra("cold")) {
            "late-keyboard" -> {
                keyboard = KeyboardProbe(findViewById(android.R.id.content), engine)
                keyboard?.start()
            }
            "session2" -> Unit
            else -> window.addFlags(WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM)
        }
    }

    override fun onNewIntent(intent: Intent) {
        if (intent.dataString == "gate-view://late-keyboard") keyboard?.start()
        super.onNewIntent(intent)
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) keyboard?.check()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        engine = ++started
        previous = replaced
        replaced = null
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "gate0").setMethodCallHandler { call, result ->
            when (call.method) {
                "info" -> result.success("device=${Build.MODEL.replace(' ', '_')} sdk=${Build.VERSION.SDK_INT}")
                // This activity stops, as when the user goes to another app.
                "cover" -> {
                    startActivity(Intent(this, CoverActivity::class.java).putExtra("milliseconds", call.arguments as Int))
                    result.success(null)
                }
                // The engine goes away with its activity and a new one starts: first the old one ends, or first the new one starts.
                "recreate" -> {
                    result.success(null)
                    Handler(Looper.getMainLooper()).post { recreate() }
                }
                "replace" -> {
                    result.success(null)
                    replaced = this
                    // Put a private activity on top so singleTop starts a new MainActivity.
                    startActivity(Intent(this, CoverActivity::class.java).apply {
                        action = REPLACE
                        if (intent.getStringExtra("cold") == "session2") putExtra("cold", "session2")
                    })
                }
                // The new session is there. Only now the old engine ends, with all that its plugins do then.
                "attached" -> {
                    events += "attach $engine"
                    previous?.finish()
                    previous = null
                    result.success(null)
                }
                // The last two: did the old engine end before the new one's session was there?
                "engines" -> result.success(events.takeLast(2).joinToString())
                "script" -> run(call.arguments as List<Map<String, Any>>, result)
                "accessibilityNodes" -> result.success(accessibilityNodes(call.arguments<List<Int>>().orEmpty()))
                "keyboardFocus" -> {
                    keyboard?.focused(call.arguments as Int)
                    result.success(null)
                }
                "fieldKeyboard" -> {
                    window.clearFlags(WindowManager.LayoutParams.FLAG_ALT_FOCUSABLE_IM)
                    result.success(null)
                }
                "zone" -> {
                    ZoneProbe.select(applicationContext, call.arguments as String?)
                    result.success(null)
                }
                "cold" -> result.success(page())
                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun accessibilityNodes(ids: List<Int>): Map<String, Any>? {
        val view = findViewById<FlutterView>(FLUTTER_VIEW_ID)
        val provider = view?.accessibilityNodeProvider ?: return null
        val origin = IntArray(2)
        view.getLocationOnScreen(origin)
        val nodes = ids.mapNotNull { id ->
            val node = provider.createAccessibilityNodeInfo(id) ?: return@mapNotNull null
            try {
                val screen = Rect()
                val parent = Rect()
                node.getBoundsInScreen(screen)
                node.getBoundsInParent(parent)
                mapOf(
                    "id" to id,
                    "identifier" to node.viewIdResourceName,
                    "screen" to listOf(screen.left, screen.top, screen.right, screen.bottom),
                    "parent" to listOf(parent.left, parent.top, parent.right, parent.bottom),
                    "visible" to node.isVisibleToUser,
                    "focused" to node.isFocused,
                    "secure" to node.isPassword,
                    "label" to if (node.isPassword) null else node.contentDescription?.toString(),
                    "click" to node.isClickable,
                    "longClick" to node.isLongClickable,
                )
            } finally {
                node.recycle()
            }
        }
        return mapOf("origin" to origin.toList(), "nodes" to nodes)
    }

    /** The page that the start asks for. A tap on a notification starts the app as its icon does, so after the page `notify` the icon opens that page again. */
    private fun page(): String? {
        val pages = getSharedPreferences("pages", MODE_PRIVATE)
        if (intent.action == Intent.ACTION_SEND || intent.action == Intent.ACTION_SEND_MULTIPLE) return "transfers"
        val page = intent.getStringExtra("cold")
        if (page == null && intent.hasCategory(Intent.CATEGORY_LAUNCHER)) {
            val last = pages.getString("last", null)
            if (last == "notify" || last == "activities") return last
        }
        pages.edit().putString("last", page).apply()
        return page
    }

    override fun onDestroy() {
        keyboard?.dispose()
        // In here the engine ends and tells its plugins.
        super.onDestroy()
        events += "end $engine"
    }

    /**
     * Runs the steps as a keyboard app's calls arrive: each is its own message, and all are in the looper's queue before the first one runs.
     * What the app posts in the usual way comes after all of them, so a key that was made on an old text shows.
     */
    private fun run(steps: List<Map<String, Any>>, result: MethodChannel.Result) {
        val handler = Handler(Looper.getMainLooper())
        var failure: RuntimeException? = null
        for (step in steps) handler.post {
            if (failure == null) try { perform(step) } catch (error: RuntimeException) {
                Log.e("GATE", "step $step", error)
                failure = error
            }
        }
        handler.post {
            val error = failure
            if (error == null) result.success(state()) else result.error("script", error.toString(), null)
        }
    }

    private fun perform(step: Map<String, Any>) {
        val view = findViewById<FlutterView>(FLUTTER_VIEW_ID)
        val text = step["text"] as? String ?: ""
        when (val name = step["do"]) {
            "connect" -> connection = view.onCreateInputConnection(EditorInfo())
            "touch" -> {
                val now = SystemClock.uptimeMillis()
                val x = (step["x"] as Double).toFloat()
                val y = (step["y"] as Double).toFloat()
                for (action in listOf(MotionEvent.ACTION_DOWN, MotionEvent.ACTION_UP)) {
                    val event = MotionEvent.obtain(now, now, action, x, y, 0)
                    event.source = android.view.InputDevice.SOURCE_TOUCHSCREEN
                    view.dispatchTouchEvent(event)
                    event.recycle()
                }
            }
            "compose" -> input().batch { setComposingText(text, 1) }
            "commit" -> input().batch { commitText(text, 1) }
            "finish" -> input().finishComposingText()
            "delete" -> input().batch { deleteSurroundingText(step["count"] as Int, 0) }
            "select" -> input().batch { setSelection(step["start"] as Int, step["end"] as Int) }
            else -> throw IllegalArgumentException("unknown step $name")
        }
    }

    private fun state(): Map<String, Any> {
        val editable = (connection as? BaseInputConnection)?.editable ?: return mapOf("text" to "no connection", "start" to -1, "end" to -1)
        return mapOf(
            "text" to editable.toString(),
            "start" to android.text.Selection.getSelectionStart(editable),
            "end" to android.text.Selection.getSelectionEnd(editable),
            "composing" to (BaseInputConnection.getComposingSpanStart(editable) >= 0),
        )
    }

    private fun input() = checkNotNull(connection) { "no input connection: the field has no focus" }

    /** Keyboards group their calls like this. */
    private fun InputConnection.batch(body: InputConnection.() -> Unit) {
        beginBatchEdit()
        body()
        endBatchEdit()
    }

    private companion object {
        /** Outlives engines and activities. */
        var started = 0
        var replaced: MainActivity? = null
        val events = mutableListOf<String>()
    }
}

/** Covers the app for a time or starts the next activity in an engine replacement check. */
class CoverActivity : Activity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (intent.action == REPLACE) {
            val next = Intent(this, MainActivity::class.java)
            intent.getStringExtra("cold")?.let { next.putExtra("cold", it) }
            startActivity(next)
            finish()
            return
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        Handler(Looper.getMainLooper()).postDelayed({ finish() }, intent.getIntExtra("milliseconds", 1000).toLong())
    }
}
