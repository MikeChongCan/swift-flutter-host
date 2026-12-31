package dev.gate.gate0

import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.util.Log
import android.view.View
import android.view.WindowInsets

/** Scope the measurement to one VIEW intent and its own window. No keyboard requests here. */
internal class KeyboardProbe(private val content: View, private val engine: Int) {
    private var started = 0L
    private var link = 0
    private var focused = 0
    private var measuring = false
    private val main = Handler(Looper.getMainLooper())
    private val limit = Runnable { finish(visible()) }

    init {
        // Listen on the activity's content container, leaving Flutter's listener intact.
        content.setOnApplyWindowInsetsListener { view, insets ->
            val result = view.onApplyWindowInsets(insets)
            check()
            result
        }
    }

    fun start() {
        if (measuring) finish(false)
        link++
        started = SystemClock.uptimeMillis()
        measuring = true
        main.postAtTime(limit, started + 5000) // Deadline only. Completion is driven by focus and inset changes.
    }

    fun focused(number: Int) {
        focused = number
        check()
    }

    private fun visible() = Build.VERSION.SDK_INT >= 30 &&
        content.rootWindowInsets?.isVisible(WindowInsets.Type.ime()) == true

    fun check() {
        if (measuring && focused == link && content.hasWindowFocus() && visible()) finish(true)
    }

    private fun finish(visible: Boolean) {
        main.removeCallbacks(limit)
        measuring = false
        val elapsed = SystemClock.uptimeMillis() - started
        val field = focused == link && content.hasWindowFocus()
        val ime = visible && elapsed <= 5000
        val info = "pid=${Process.myPid()} engine=$engine link=$link ms=$elapsed"
        Log.i("GATE", "GATE late-keyboard focus ${if (field) "PASS" else "FAIL"} focused=$focused $info")
        Log.i("GATE", "GATE late-keyboard ime ${if (ime) "PASS" else "FAIL"} visible=$visible sdk=${Build.VERSION.SDK_INT} $info")
        Log.i("GATE", "GATE late-keyboard DONE ${listOf(field, ime).count { it }}/2")
    }

    fun dispose() {
        main.removeCallbacks(limit)
        content.setOnApplyWindowInsetsListener(null)
    }
}
