package com.example.flutter_app

import android.Manifest
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import android.media.MediaScannerConnection
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import java.io.File
import java.io.IOException
import java.util.concurrent.Executors
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Platform glue for things the native audio core cannot do itself:
 * listing input devices (Java-only API), running the foreground service,
 * telling whether a call or another app has the microphone, and copying
 * takes into the shared Music folder.
 * Audio itself never goes through this channel - see native_audio/.
 */
class MainActivity : FlutterActivity() {
    private lateinit var channel: MethodChannel
    private lateinit var audioManager: AudioManager
    // Copies can take seconds for long takes: keep them off the UI thread.
    private val exportExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    private val deviceCallback = object : AudioDeviceCallback() {
        override fun onAudioDevicesAdded(addedDevices: Array<out AudioDeviceInfo>) = notifyDevicesChanged()
        override fun onAudioDevicesRemoved(removedDevices: Array<out AudioDeviceInfo>) = notifyDevicesChanged()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        audioManager = getSystemService(Context.AUDIO_SERVICE) as AudioManager
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "reco/platform")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "listInputDevices" -> result.success(listInputDevices())
                "startRecordingService" -> {
                    val intent = Intent(this, RecordingService::class.java)
                        .putExtra(RecordingService.EXTRA_TITLE, call.argument<String>("title"))
                    startForegroundService(intent)
                    result.success(null)
                }
                "stopRecordingService" -> {
                    stopService(Intent(this, RecordingService::class.java))
                    result.success(null)
                }
                "inputStatus" -> result.success(
                    inputStatus(call.argument<List<Int>>("sessions") ?: emptyList())
                )
                "exportToMusic" -> {
                    val files = call.argument<List<String>>("files") ?: emptyList()
                    val names = call.argument<List<String>>("names") ?: emptyList()
                    val folder = call.argument<String>("folder")
                    exportToMusic(files, names, folder, result)
                }
                else -> result.notImplemented()
            }
        }
        audioManager.registerAudioDeviceCallback(deviceCallback, null)
    }

    companion object {
        private const val MUSIC_FOLDER = "Reco"
        private const val COPY_BUFFER = 1 shl 16
        // AudioManager.MODE_CALL_SCREENING, API 30.
        private const val MODE_CALL_SCREENING = 4
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        audioManager.unregisterAudioDeviceCallback(deviceCallback)
        channel.setMethodCallHandler(null)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /**
     * Whether this app's capture is silenced (Android 10+ hands the microphone
     * to a call or to a privileged app and feeds the others silence) and
     * whether a phone or VoIP call is going on. Neither needs a permission.
     */
    private fun inputStatus(sessions: List<Int>): Map<String, Boolean> {
        // The list holds every app's recordings (anonymised); a silenced one
        // of another app is not our problem. Ours are told apart by the audio
        // session ids of our streams. Without any id (the core could not get
        // one) the old, coarser rule applies: anything silenced counts.
        val silenced = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
            audioManager.activeRecordingConfigurations.let { all ->
                val own = all.filter { it.clientAudioSessionId in sessions }
                if (sessions.isEmpty()) all.any { it.isClientSilenced }
                else own.any { it.isClientSilenced }
            }
        val inCall = when (audioManager.mode) {
            AudioManager.MODE_IN_CALL,
            AudioManager.MODE_IN_COMMUNICATION,
            MODE_CALL_SCREENING -> true
            else -> false
        }
        return mapOf("silenced" to silenced, "inCall" to inCall)
    }

    /**
     * Copies take files into Music/Reco[/folder] under the given display names,
     * where they survive uninstalling the app. Answers with the number of files
     * copied, or an error: NO_PERMISSION (Android 9 and older without storage
     * access) or EXPORT_FAILED.
     */
    private fun exportToMusic(
        files: List<String>,
        names: List<String>,
        folder: String?,
        result: MethodChannel.Result,
    ) {
        val legacy = Build.VERSION.SDK_INT < Build.VERSION_CODES.Q
        if (legacy && checkSelfPermission(Manifest.permission.WRITE_EXTERNAL_STORAGE) !=
            PackageManager.PERMISSION_GRANTED
        ) {
            result.error("NO_PERMISSION", "Storage access is needed to save to Music", null)
            return
        }
        val subdir = listOfNotNull(Environment.DIRECTORY_MUSIC, MUSIC_FOLDER, folder)
            .joinToString("/")
        exportExecutor.execute {
            try {
                files.forEachIndexed { i, path ->
                    val name = names.getOrElse(i) { File(path).name }
                    if (legacy) copyLegacy(File(path), subdir, name) else copyMediaStore(File(path), subdir, name)
                }
                mainHandler.post { result.success(files.size) }
            } catch (e: Exception) {
                mainHandler.post { result.error("EXPORT_FAILED", e.message ?: e.toString(), null) }
            }
        }
    }

    private fun copyMediaStore(source: File, relativePath: String, name: String) {
        val resolver = contentResolver
        val collection = MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
        val values = ContentValues().apply {
            put(MediaStore.Audio.Media.DISPLAY_NAME, name)
            // "audio/x-wav" is the type MediaStore maps to ".wav"; with
            // "audio/wav" some Android 10 builds append a second extension.
            put(MediaStore.Audio.Media.MIME_TYPE, "audio/x-wav")
            put(MediaStore.Audio.Media.RELATIVE_PATH, relativePath)
            // Hidden from other apps until the copy is complete.
            put(MediaStore.Audio.Media.IS_PENDING, 1)
        }
        val uri = resolver.insert(collection, values) ?: throw IOException("Cannot create $name")
        try {
            val out = resolver.openOutputStream(uri) ?: throw IOException("Cannot write $name")
            out.use { stream -> source.inputStream().use { it.copyTo(stream, COPY_BUFFER) } }
            values.clear()
            values.put(MediaStore.Audio.Media.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
        } catch (e: Exception) {
            resolver.delete(uri, null, null)
            throw e
        }
    }

    @Suppress("DEPRECATION")
    private fun copyLegacy(source: File, relativePath: String, name: String) {
        val dir = File(Environment.getExternalStorageDirectory(), relativePath)
        if (!dir.isDirectory && !dir.mkdirs()) throw IOException("Cannot create $dir")
        var target = File(dir, name)
        var n = 1
        while (target.exists()) {
            target = File(dir, "${name.substringBeforeLast('.')} ($n).${name.substringAfterLast('.')}")
            n++
        }
        try {
            source.inputStream().use { input -> target.outputStream().use { input.copyTo(it, COPY_BUFFER) } }
        } catch (e: Exception) {
            target.delete()
            throw e
        }
        MediaScannerConnection.scanFile(this, arrayOf(target.path), arrayOf("audio/x-wav"), null)
    }

    private fun notifyDevicesChanged() {
        runOnUiThread { channel.invokeMethod("devicesChanged", null) }
    }

    private fun listInputDevices(): List<Map<String, Any>> =
        audioManager.getDevices(AudioManager.GET_DEVICES_INPUTS)
            .mapNotNull { device ->
                val kind = kindOf(device.type) ?: return@mapNotNull null
                mapOf(
                    "id" to device.id,
                    "name" to device.productName.toString(),
                    "address" to device.address,
                    "kind" to kind,
                    "channelCounts" to device.channelCounts.toList(),
                    "sampleRates" to device.sampleRates.toList(),
                )
            }

    /** Returns null for inputs that are not real recording sources (telephony, submix...). */
    private fun kindOf(type: Int): String? = when (type) {
        AudioDeviceInfo.TYPE_BUILTIN_MIC -> "builtin"
        AudioDeviceInfo.TYPE_USB_DEVICE,
        AudioDeviceInfo.TYPE_USB_HEADSET,
        AudioDeviceInfo.TYPE_USB_ACCESSORY -> "usb"
        AudioDeviceInfo.TYPE_WIRED_HEADSET,
        AudioDeviceInfo.TYPE_LINE_ANALOG,
        AudioDeviceInfo.TYPE_LINE_DIGITAL -> "wired"
        AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
        26 /* TYPE_BLE_HEADSET, API 31 */ -> "bluetooth"
        else -> null
    }
}
