package com.example.flutter_app

import android.content.Context
import android.content.Intent
import android.media.AudioDeviceCallback
import android.media.AudioDeviceInfo
import android.media.AudioManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

/**
 * Platform glue for things the native audio core cannot do itself:
 * listing input devices (Java-only API) and running the foreground service.
 * Audio itself never goes through this channel - see native_audio/.
 */
class MainActivity : FlutterActivity() {
    private lateinit var channel: MethodChannel
    private lateinit var audioManager: AudioManager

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
                else -> result.notImplemented()
            }
        }
        audioManager.registerAudioDeviceCallback(deviceCallback, null)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        audioManager.unregisterAudioDeviceCallback(deviceCallback)
        channel.setMethodCallHandler(null)
        super.cleanUpFlutterEngine(flutterEngine)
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
