package com.example.flutter_app

import io.flutter.embedding.android.FlutterActivity

import android.os.Bundle
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val CHANNEL = "native_audio/device"

    companion object {
        @JvmStatic
        external fun initJuceDeviceManagerJNI()
    }

    external fun getNumInputDevicesJNI(): Int
    external fun getNumInputChannelsJNI(): Int
    external fun getInputLevelsJNI(): DoubleArray
    external fun getInputClippingJNI(): IntArray

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        System.loadLibrary("native_audio_app") // Ensure native lib is loaded

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CHANNEL
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "initJuceDeviceManager" -> {
                    runOnUiThread {
                        try {
                            initJuceDeviceManagerJNI()
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("JNI_ERROR", e.message, null)
                        }
                    }
                }
                "getNumInputDevices" -> {
                    runOnUiThread {
                        try {
                            val num = getNumInputDevicesJNI()
                            result.success(num)
                        } catch (e: Exception) {
                            result.error("JNI_ERROR", e.message, null)
                        }
                    }
                }
                "getNumInputChannels" -> {
                    runOnUiThread {
                        try {
                            val num = getNumInputChannelsJNI()
                            result.success(num)
                        } catch (e: Exception) {
                            result.error("JNI_ERROR", e.message, null)
                        }
                    }
                }
                "getInputLevels" -> {
                    runOnUiThread {
                        try {
                            val levels = getInputLevelsJNI()
                            result.success(levels.toList())
                        } catch (e: Exception) {
                            result.error("JNI_ERROR", e.message, null)
                        }
                    }
                }
                "getInputClipping" -> {
                    runOnUiThread {
                        try {
                            val clipping = getInputClippingJNI()
                            result.success(clipping.toList())
                        } catch (e: Exception) {
                            result.error("JNI_ERROR", e.message, null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
    }
}
