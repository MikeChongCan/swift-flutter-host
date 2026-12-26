package dev.swift_host

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.Build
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
import java.util.TimeZone

/**
 * Gives Foundation the phone's time zone and its rules. Main thread only.
 * TZFILE leaves C and Dart free to follow the phone. TZ would override their zone.
 * We can drop the TZFILE part once Swift includes swift-foundation PR 2354.
 */
@Keep
internal object SystemTimeZone {
    private var current: String? = null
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
                // Java's default may still be the old zone when the broadcast arrives.
                follow(intent.getStringExtra("time-zone") ?: TimeZone.getDefault().id)
            }
        }
        context.applicationContext.registerReceiver(receiver, IntentFilter(Intent.ACTION_TIMEZONE_CHANGED))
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
        if (zone == current) return
        setenv("TZFILE", zone)
        current = zone
        if (watching) changed()
    }

    @JvmStatic
    external fun changed()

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
