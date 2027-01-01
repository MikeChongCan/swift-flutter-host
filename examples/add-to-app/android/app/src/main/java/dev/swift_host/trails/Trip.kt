package dev.swift_host.trails

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.SystemClock
import androidx.activity.result.contract.ActivityResultContract
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

@Serializable
internal data class GroupDraft(val name: String, val guests: Int) {
    init {
        require(guests in 1..8 && name.encodeToByteArray().size <= 256)
    }

    fun quote() = Quote(guests, guests * 8)
}

@Serializable internal data class Quote(val guests: Int, val dollars: Int)
@Serializable internal data class Decision(val saved: GroupDraft? = null)

internal class EditGroup : ActivityResultContract<GroupDraft, GroupDraft?>() {
    override fun createIntent(context: Context, input: GroupDraft): Intent = Intent()
        .setClassName(context, "dev.swift_host.trails.EditorActivity")
        .putExtra("start", SystemClock.uptimeMillis())
        .putExtra("group", Json.encodeToString(input))

    override fun parseResult(resultCode: Int, intent: Intent?): GroupDraft? {
        if (resultCode != Activity.RESULT_OK) return null
        return intent?.getStringExtra("group")?.let { Json.decodeFromString<GroupDraft>(it) }
    }
}
