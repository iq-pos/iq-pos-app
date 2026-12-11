package com.example.flutter_frontend

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.StatFs
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.File
import java.io.FileInputStream

/**
 * Native Android helpers for self-update:
 *  - Check available disk space (`StatFs`) before downloading an APK.
 *  - Query / open Android 8+ "Install unknown apps" permission via
 *    `startActivityForResult` so Dart learns the updated grant on return.
 *  - Launch the system package installer with a scoped FileProvider URI.
 */
class AppUpdateChannel(private val context: Context) :
    MethodChannel.MethodCallHandler,
    PluginRegistry.ActivityResultListener {

    /** Set by MainActivity; null while no foreground activity is attached. */
    var activity: Activity? = null

    private var pendingPermissionResult: MethodChannel.Result? = null

    companion object {
        const val METHOD_CHANNEL = "pos/app_update"
        private const val REQUEST_CODE_INSTALL_PERMISSION = 0xA991
        private const val APK_MIME_TYPE = "application/vnd.android.package-archive"
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getAvailableStorageBytes" -> getAvailableStorageBytes(call, result)
            "canRequestPackageInstalls" -> canRequestPackageInstalls(result)
            "openInstallPermissionSettings" -> openInstallPermissionSettings(result)
            "installApk" -> installApk(call, result)
            else -> result.notImplemented()
        }
    }

    private fun isUnknownAppSourcesAllowed(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            context.packageManager.canRequestPackageInstalls()
        } else {
            true
        }
    }

    private fun hasZipHeader(file: File): Boolean {
        return try {
            FileInputStream(file).use { input ->
                val header = ByteArray(4)
                val read = input.read(header)
                read >= 2 && header[0] == 0x50.toByte() && header[1] == 0x4B.toByte()
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun getAvailableStorageBytes(call: MethodCall, result: MethodChannel.Result) {
        try {
            val rawPath = call.argument<String>("path")
            val target = if (!rawPath.isNullOrBlank()) {
                File(rawPath).let { if (it.exists()) it else context.cacheDir }
            } else {
                context.cacheDir
            }
            val stat = StatFs(target.absolutePath)
            result.success(stat.availableBytes)
        } catch (err: Exception) {
            result.error("storage_check_failed", err.message ?: "Could not inspect storage.", null)
        }
    }

    private fun canRequestPackageInstalls(result: MethodChannel.Result) {
        try {
            result.success(isUnknownAppSourcesAllowed())
        } catch (err: Exception) {
            result.error("permission_check_failed", err.message ?: "Could not verify install permission.", null)
        }
    }

    private fun openInstallPermissionSettings(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O || isUnknownAppSourcesAllowed()) {
            result.success(true)
            return
        }

        // Complete any stale listener safely before starting a new settings flow.
        pendingPermissionResult?.let { stale ->
            pendingPermissionResult = null
            stale.success(isUnknownAppSourcesAllowed())
        }

        val packageUri = Uri.parse("package:${context.packageName}")
        val hostActivity = activity
        if (hostActivity != null && !hostActivity.isFinishing && !hostActivity.isDestroyed) {
            pendingPermissionResult = result
            try {
                // Do not add FLAG_ACTIVITY_NEW_TASK with startActivityForResult,
                // otherwise Android delivers RESULT_CANCELED immediately before
                // the user interacts with Settings.
                val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, packageUri)
                hostActivity.startActivityForResult(intent, REQUEST_CODE_INSTALL_PERMISSION)
                return
            } catch (_: ActivityNotFoundException) {
                try {
                    val fallback = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri)
                    hostActivity.startActivityForResult(fallback, REQUEST_CODE_INSTALL_PERMISSION)
                    return
                } catch (err: Exception) {
                    pendingPermissionResult = null
                    result.error(
                        "settings_open_failed",
                        err.message ?: "Could not open install permission settings.",
                        null
                    )
                    return
                }
            } catch (err: Exception) {
                pendingPermissionResult = null
                result.error(
                    "settings_open_failed",
                    err.message ?: "Could not open install permission settings.",
                    null
                )
                return
            }
        }

        try {
            val intent = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, packageUri).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }
            context.startActivity(intent)
            result.success(isUnknownAppSourcesAllowed())
        } catch (err: Exception) {
            result.error("settings_open_failed", err.message ?: "Could not open install permission settings.", null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        if (requestCode != REQUEST_CODE_INSTALL_PERMISSION) return false
        val pending = pendingPermissionResult
        pendingPermissionResult = null
        if (pending != null) {
            pending.success(isUnknownAppSourcesAllowed())
        }
        return true
    }

    private fun installApk(call: MethodCall, result: MethodChannel.Result) {
        val filePath = call.argument<String>("filePath")
        if (filePath.isNullOrBlank()) {
            result.error("bad_arguments", "APK file path is required.", null)
            return
        }

        val apkFile = File(filePath)
        if (!apkFile.exists() || apkFile.length() <= 0L) {
            result.error("file_not_found", "Downloaded APK file is missing or empty.", null)
            return
        }

        if (!hasZipHeader(apkFile)) {
            result.error(
                "install_failed",
                "Downloaded file is not a valid Android APK package.",
                null
            )
            return
        }

        try {
            if (!isUnknownAppSourcesAllowed()) {
                result.error(
                    "permission_denied",
                    "Please allow \"Install unknown apps\" for IQ Pos to install updates.",
                    null
                )
                return
            }

            val intent = Intent(Intent.ACTION_VIEW).apply {
                addCategory(Intent.CATEGORY_DEFAULT)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            }

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
                val apkUri = FileProvider.getUriForFile(
                    context,
                    "${context.packageName}.app_update.fileprovider",
                    apkFile
                )
                intent.setDataAndType(apkUri, APK_MIME_TYPE)
                intent.clipData = ClipData.newRawUri("", apkUri)
                intent.addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            } else {
                apkFile.setReadable(true, false)
                intent.setDataAndType(Uri.fromFile(apkFile), APK_MIME_TYPE)
            }

            val hostActivity = activity
            if (hostActivity != null && !hostActivity.isFinishing && !hostActivity.isDestroyed) {
                hostActivity.startActivity(intent)
            } else {
                context.startActivity(intent)
            }
            result.success(true)
        } catch (_: ActivityNotFoundException) {
            result.error(
                "install_failed",
                "No Android package installer was found on this device.",
                null
            )
        } catch (err: Exception) {
            result.error("install_failed", err.message ?: "Unable to start Android package installer.", null)
        }
    }
}
