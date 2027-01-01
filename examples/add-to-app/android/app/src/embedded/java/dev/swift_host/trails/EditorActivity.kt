package dev.swift_host.trails

import android.content.Intent
import android.os.Bundle
import android.os.SystemClock
import android.util.Log
import androidx.lifecycle.lifecycleScope
import dev.swift_host.SwiftScreenActivity
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.json.Json

class EditorActivity : SwiftScreenActivity() {
    private lateinit var draft: GroupDraft
    private var pendingQuote: Job? = null
    private var reportOpen = true

    override fun screenArguments(savedState: Bundle?): String {
        reportOpen = savedState == null
        val json = requireNotNull(savedState?.getString("draft") ?: intent.getStringExtra("group"))
        draft = Json.decodeFromString(json)
        return json
    }

    override fun onSaveInstanceState(outState: Bundle) {
        outState.putString("draft", Json.encodeToString(draft))
        super.onSaveInstanceState(outState)
    }

    override fun onScreenReady() = requestQuote()

    override fun onScreenChange(json: String) {
        val next = Json.decodeFromString<GroupDraft>(json)
        if (next.guests != draft.guests) requestQuote()
        draft = next
    }

    // Work belongs to this activity. Updates are also scoped to this presentation in Dart.
    private fun requestQuote() {
        pendingQuote?.cancel()
        pendingQuote = lifecycleScope.launch {
            delay(450)
            val quote = draft.quote()
            updateScreen(Json.encodeToString(quote))
            Log.i("Trails", "quote guests=${quote.guests} dollars=${quote.dollars}")
        }
    }

    override fun screenResult(json: String): Intent? =
        Json.decodeFromString<Decision>(json).saved?.let { Intent().putExtra("group", Json.encodeToString(it)) }

    override fun onFlutterUiDisplayed() {
        super.onFlutterUiDisplayed()
        if (!reportOpen) return
        reportOpen = false
        val elapsed = SystemClock.uptimeMillis() - intent.getLongExtra("start", 0)
        Log.i("Trails", "editor openMs=$elapsed")
        sampleMemory("editor")
    }

    override fun onDestroy() {
        pendingQuote?.cancel()
        super.onDestroy()
    }
}
