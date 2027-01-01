package dev.swift_host.trails

import android.app.Activity
import android.content.Intent
import androidx.compose.ui.test.junit4.v2.createAndroidComposeRule
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import kotlinx.serialization.json.Json
import org.junit.Assert.*
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.Shadows.shadowOf
import org.robolectric.annotation.Config

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35], qualifiers = "en-w390dp-h820dp")
class TrailActivityTest {
    @get:Rule val ui = createAndroidComposeRule<TrailActivity>()

    // Exercise the real caller on the JVM. Stop at the activity boundary:
    // the editor itself needs the native Flutter and Swift libraries.
    @Test fun aPendingEditReturnsToTheRestoredOuting() {
        ui.onNodeWithText("View outing").performClick()
        ui.onNodeWithText("Edit group").performClick()
        val first = ui.runOnIdle { shadowOf(ui.activity).nextStartedActivityForResult }
        assertEquals("dev.swift_host.trails.EditorActivity", first.intent.component?.className)
        assertEquals(GroupDraft("Early birds", 2), Json.decodeFromString<GroupDraft>(first.intent.getStringExtra("group")!!))

        val scenario = ui.activityRule.scenario
        scenario.recreate()
        ui.onNodeWithText("Early birds · 2 of 8 places").assertExists()
        val saved = GroupDraft("Lake walkers", 3)
        val reply = Intent().putExtra("group", Json.encodeToString(saved))
        ui.runOnIdle {
            assertTrue(ui.activity.activityResultRegistry.dispatchResult(first.requestCode, Activity.RESULT_OK, reply))
        }
        ui.onNodeWithText("Group saved").assertExists()
        ui.onNodeWithText("Lake walkers · 3 of 8 places").assertExists()
        scenario.recreate()
        ui.onNodeWithText("Lake walkers · 3 of 8 places").assertExists()
        ui.onNodeWithText("Edit group").performClick()
        val next = ui.runOnIdle { shadowOf(ui.activity).nextStartedActivityForResult }
        assertEquals(saved, Json.decodeFromString<GroupDraft>(next.intent.getStringExtra("group")!!))
        ui.runOnIdle {
            assertTrue(ui.activity.activityResultRegistry.dispatchResult(next.requestCode, Activity.RESULT_CANCELED, null))
        }
        ui.onNodeWithText("No changes saved").assertExists()
        ui.onNodeWithText("Lake walkers · 3 of 8 places").assertExists()
        ui.runOnIdle { ui.activity.onBackPressedDispatcher.onBackPressed() }
        ui.onNodeWithText("View outing").assertExists()
    }
}
