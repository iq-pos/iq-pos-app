package com.example.flutter_frontend

import android.content.Context
import android.os.Build
import android.provider.Settings
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Exposes a stable physical device identifier (ANDROID_ID) and human-readable
 * device name for terminal device pairing.
 */
class DeviceIdentityChannel(private val context: Context) :
    MethodChannel.MethodCallHandler {

    companion object {
        const val METHOD_CHANNEL = "com.example.flutter_frontend/device_identity"
        private const val KNOWN_BAD_ANDROID_ID = "9774d56d682e549c"
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getDeviceInfo" -> {
                try {
                    val rawId = Settings.Secure.getString(
                        context.contentResolver,
                        Settings.Secure.ANDROID_ID
                    )?.trim() ?: ""
                    val deviceId = if (rawId.isNotEmpty() && rawId != KNOWN_BAD_ANDROID_ID) {
                        "android-$rawId"
                    } else {
                        ""
                    }

                    val manufacturer = (Build.MANUFACTURER ?: "").trim()
                    val model = (Build.MODEL ?: "").trim()
                    val deviceName = when {
                        model.isEmpty() && manufacturer.isEmpty() -> "Android Device"
                        manufacturer.isEmpty() -> model
                        model.isEmpty() -> manufacturer.replaceFirstChar { it.uppercase() }
                        model.lowercase().startsWith(manufacturer.lowercase()) -> model
                        else -> "${manufacturer.replaceFirstChar { it.uppercase() }} $model"
                    }

                    result.success(
                        mapOf(
                            "device_id" to deviceId,
                            "device_name" to deviceName
                        )
                    )
                } catch (e: Exception) {
                    result.error("DEVICE_INFO_ERROR", e.message, null)
                }
            }

            else -> result.notImplemented()
        }
    }
}
