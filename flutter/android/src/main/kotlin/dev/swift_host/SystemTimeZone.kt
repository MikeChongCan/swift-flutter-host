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
import java.io.IOException
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.file.Files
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
            zoneFiles(context)?.let { setenv("ICU_TIMEZONE_FILES_DIR", it.absolutePath) }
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

    private fun zoneFiles(context: Context): File? {
        try {
            val root = File(System.getenv("ANDROID_TZDATA_ROOT") ?: "/apex/com.android.tzdata")
            val versioned = File(root, "etc/tz/versioned").listFiles().orEmpty()
            val latest = versioned
                .filter { it.name.toLongOrNull() != null && File(it, "icu/zoneinfo64.res").canRead() }
                .maxByOrNull { it.name.toLong() }
            if (latest != null) return File(latest, "icu")

            val icu = File(root, "etc/icu")
            if (File(icu, "zoneinfo64.res").canRead()) return icu
            // Android looked here first through 13 and ignores this copy from 14 on.
            val update = File("/data/misc/zoneinfo/current/icu/icu_tzdata.dat")
            val archive = if (Build.VERSION.SDK_INT < 34 && update.canRead()) update else File(icu, "icu_tzdata.dat")
            if (!archive.canRead()) throw IOException("No readable time zone files")
            return unpack(context, archive)
        } catch (error: Exception) {
            Log.w("swift_host", "Dates use the time zone rules that came with Swift", error)
            return null
        }
    }

    private fun unpack(context: Context, archive: File): File {
        // The dates of files in an APEX tell us nothing about the rules.
        val parent = File(context.noBackupFilesDir, "swift_host_zones")
        val version = android.icu.util.TimeZone.getTZDataVersion()
        val folder = File(parent, "$version-${archive.length()}")
        if (folder.isDirectory) return folder
        parent.mkdirs()
        val temporary = Files.createTempDirectory(parent.toPath(), ".unpacking-").toFile()
        try {
            extract(archive.readBytes(), temporary)
            if (!temporary.renameTo(folder) && !folder.isDirectory) throw IOException("Cannot save time zone files")
        } finally {
            temporary.deleteRecursively()
        }
        for (old in parent.listFiles().orEmpty()) {
            if (old != folder && !old.name.startsWith(".unpacking-")) old.deleteRecursively()
        }
        return folder
    }

    private fun extract(bytes: ByteArray, folder: File) {
        val data = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        require(bytes.size >= 16 && bytes[2] == 0xda.toByte() && bytes[3] == 0x27.toByte() && bytes[8] == 0.toByte())
        require(String(bytes, 12, 4, Charsets.US_ASCII) == "CmnD")
        val header = data.getShort(0).toInt() and 0xffff
        require(header in 16..bytes.size - 4)
        val count = data.getInt(header)
        require(count in 1..(bytes.size - header - 4) / 8)

        // Both offsets in each pair are relative to the end of the header.
        val tableEnd = 4 + count * 8
        fun offset(index: Int, field: Int): Int {
            val relative = data.getInt(header + 4 + index * 8 + field)
            require(relative in tableEnd until bytes.size - header)
            return header + relative
        }

        val firstData = offset(0, 4)
        val missing = mutableSetOf("zoneinfo64.res", "timezoneTypes.res", "metaZones.res", "windowsZones.res")
        for (index in 0 until count) {
            val name = offset(index, 0)
            var end = name
            while (end < firstData && bytes[end] != 0.toByte()) {
                require(bytes[end] > 0)
                end++
            }
            require(end in name + 1 until firstData)
            val file = String(bytes, name, end - name, Charsets.US_ASCII).substringAfterLast('/')
            val start = offset(index, 4)
            val next = if (index + 1 < count) offset(index + 1, 4) else bytes.size
            require(start < next)
            if (missing.remove(file)) {
                File(folder, file).outputStream().use { it.write(bytes, start, next - start) }
            }
        }
        require(missing.isEmpty()) { "Missing time zone files: $missing" }
    }
}
