package dev.swift_host

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
import android.os.SystemClock
import android.system.ErrnoException
import android.system.Os
import android.util.Log
import androidx.annotation.Keep
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.LifecycleOwner
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import java.io.File
import java.time.Instant
import java.time.LocalDate
import java.util.TimeZone
import kotlin.math.abs

/**
 * Gives Foundation the phone's time zone and its rules. Main thread only.
 * TZFILE leaves C and Dart free to follow the phone. TZ would override their zone.
 * We can drop the TZFILE part once Swift includes swift-foundation PR 2354.
 */
@Keep
internal object SystemTimeZone {
    // The same bit values as host.h.
    private const val ZONE_CHANGED = 1
    private const val CLOCK_CHANGED = 2
    private const val DAY_CHANGED = 4

    private var current: String? = null
    private var day: LocalDate? = null
    private var offset: Int? = null
    private var clockDifference: Long? = null
    private var watching = false
    private val observer = LifecycleEventObserver { _, event ->
        // A change in the background may arrive late or miss us altogether.
        if (event == Lifecycle.Event.ON_START) follow(TimeZone.getDefault().id)
    }

    @JvmStatic
    fun prepare(context: Context) {
        if (current == null) {
            prepareRules(context)
        }
        follow(TimeZone.getDefault().id)
    }

    @JvmStatic
    fun watch(context: Context) {
        if (watching) return
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                when (intent.action) {
                    // Java's default may still be the old zone when the broadcast arrives.
                    Intent.ACTION_TIMEZONE_CHANGED -> follow(intent.getStringExtra("time-zone") ?: TimeZone.getDefault().id)
                    Intent.ACTION_TIME_CHANGED -> checkClock(timeSet = true)
                    Intent.ACTION_DATE_CHANGED, Intent.ACTION_TIME_TICK -> checkClock()
                }
            }
        }
        val filter = IntentFilter().apply {
            addAction(Intent.ACTION_TIMEZONE_CHANGED)
            addAction(Intent.ACTION_TIME_CHANGED)
            addAction(Intent.ACTION_DATE_CHANGED)
            addAction(Intent.ACTION_TIME_TICK)
        }
        context.applicationContext.registerReceiver(receiver, filter)
        watching = true
    }

    @JvmStatic
    fun attach(binding: ActivityPluginBinding) {
        (binding.activity as? LifecycleOwner)?.lifecycle?.addObserver(observer)
    }

    @JvmStatic
    fun detach(binding: ActivityPluginBinding) {
        (binding.activity as? LifecycleOwner)?.lifecycle?.removeObserver(observer)
    }

    private fun follow(id: String) {
        // CoreFoundation takes GMT+0200, Java gives GMT+02:00.
        val zone = if (id.startsWith("GMT")) id.replace(":", "") else id
        val zoneChanged = current != null && zone != current
        if (zone != current) {
            setenv("TZFILE", zone)
            current = zone
        }
        checkClock(zoneChanged = zoneChanged)
    }

    private fun checkClock(zoneChanged: Boolean = false, timeSet: Boolean = false) {
        val now = System.currentTimeMillis()
        val steadyTime = SystemClock.elapsedRealtime()
        val time = Instant.ofEpochMilli(now).atZone(TimeZone.getTimeZone(current ?: TimeZone.getDefault().id).toZoneId())
        val nextDay = time.toLocalDate()
        val nextOffset = time.offset.totalSeconds
        val nextDifference = now - steadyTime

        var changes = if (zoneChanged) ZONE_CHANGED else 0
        if (day?.let { it != nextDay } == true) changes = changes or DAY_CHANGED
        if (timeSet || offset?.let { it != nextOffset } == true ||
            clockDifference?.let { abs(nextDifference - it) > 2_000 } == true
        ) changes = changes or CLOCK_CHANGED
        day = nextDay
        offset = nextOffset
        clockDifference = nextDifference
        if (watching && changes != 0) changed(changes)
    }

    @JvmStatic
    external fun changed(changes: Int)

    private fun setenv(name: String, value: String) {
        try {
            Os.setenv(name, value, true)
        } catch (error: ErrnoException) {
            throw IllegalStateException(error)
        }
    }

    private fun prepareRules(context: Context) {
        try {
            val rules = TimeZoneData.select(
                File(System.getenv("ANDROID_TZDATA_ROOT") ?: "/apex/com.android.tzdata"),
                if (Build.VERSION.SDK_INT < 34) File("/data/misc/zoneinfo/current/icu/icu_tzdata.dat") else null,
                File(context.noBackupFilesDir, "swift_host_zones"),
                { name -> context.assets.open("swift-host-tz/$name") },
                { message -> Log.w("swift_host", message) }
            )
            setenv("ICU_TIMEZONE_FILES_DIR", rules.directory.absolutePath)
            setenv("SWIFT_HOST_ZONE_RULES", rules.version)
            setenv("SWIFT_HOST_PHONE_RULES", rules.systemVersion ?: "unavailable")
        } catch (error: Exception) {
            Log.e("swift_host", "Cannot load time zone files. Dates use the rules embedded in Swift", error)
        }
    }
}
