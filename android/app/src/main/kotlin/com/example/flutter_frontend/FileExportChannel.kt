package com.example.flutter_frontend

import android.content.ContentValues
import android.content.Context
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.MediaStore
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * Saves a file into a named folder of the device's shared storage.
 *
 * What the app writes for itself — its database, its logs — belongs in private
 * storage and stays there. An exported barcode sheet is the opposite: it is
 * produced to be found, opened and printed by whoever asked for it, so it has
 * to land somewhere the File Manager will show. Private storage cannot do that
 * on a modern Android, which is why this channel exists at all.
 *
 * Two ways of getting there, split at Android 10:
 *
 *  - API 29+ has scoped storage, and the File API cannot create a folder in
 *    shared storage at all. MediaStore can, without any permission, as long as
 *    the file goes under a public collection — so the folder is created as a
 *    `RELATIVE_PATH` beneath Downloads and the bytes go through the resolver.
 *  - API 28 and below have no such restriction, and MediaStore has no Downloads
 *    collection to insert into, so the folder is made and written directly and
 *    the media scanner is told about the result.
 *
 * A repeat export does not overwrite: MediaStore renames a colliding file to
 * `name (1).pdf`, and the name it actually used is read back so the app can
 * report where the sheet really went.
 */
class FileExportChannel(private val context: Context) :
    MethodChannel.MethodCallHandler {

    companion object {
        const val METHOD_CHANNEL = "pos/file_export"
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "saveToDownloads" -> saveToDownloads(call, result)
            else -> result.notImplemented()
        }
    }

    private fun saveToDownloads(call: MethodCall, result: MethodChannel.Result) {
        val folder = (call.argument<String>("folder") ?: "").trim('/')
        val fileName = call.argument<String>("fileName")
        val bytes = call.argument<ByteArray>("bytes")
        val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"

        if (fileName.isNullOrBlank() || bytes == null) {
            result.error("bad_arguments", "A file name and bytes are required.", null)
            return
        }

        try {
            val path = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                writeThroughMediaStore(folder, fileName, bytes, mimeType)
            } else {
                writeDirectly(folder, fileName, bytes)
            }
            result.success(path)
        } catch (err: Exception) {
            // Reported rather than thrown across the channel: the Dart side
            // answers a failure here by writing to private storage instead, so
            // an export still produces a file on a device that will not give up
            // its Downloads folder.
            result.error("write_failed", err.message ?: "Could not save the file.", null)
        }
    }

    /** Android 10 and up. Creates the folder as part of the insert. */
    private fun writeThroughMediaStore(
        folder: String,
        fileName: String,
        bytes: ByteArray,
        mimeType: String,
    ): String {
        val relativePath = if (folder.isEmpty()) {
            Environment.DIRECTORY_DOWNLOADS
        } else {
            "${Environment.DIRECTORY_DOWNLOADS}/$folder"
        }

        val resolver = context.contentResolver
        val pending = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, fileName)
            put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
            put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
            // Marked pending until the bytes are all there, so a file manager
            // watching the folder cannot open a half-written PDF.
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }

        val uri: Uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, pending)
            ?: throw IllegalStateException("Shared storage is not available on this device.")

        try {
            val stream = resolver.openOutputStream(uri)
                ?: throw IllegalStateException("Could not open $relativePath for writing.")
            stream.use { it.write(bytes) }

            val done = ContentValues().apply {
                put(MediaStore.MediaColumns.IS_PENDING, 0)
            }
            resolver.update(uri, done, null, null)
        } catch (err: Exception) {
            // A pending row with no bytes behind it would sit in the collection
            // as a zero-length file nobody wrote.
            resolver.delete(uri, null, null)
            throw err
        }

        return publicPath(relativePath, storedName(uri) ?: fileName)
    }

    /** Android 9 and below. The folder is a real directory, made here. */
    private fun writeDirectly(folder: String, fileName: String, bytes: ByteArray): String {
        @Suppress("DEPRECATION")
        val downloads =
            Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
        val directory = if (folder.isEmpty()) downloads else File(downloads, folder)

        // Reused when it is already there — `mkdirs` makes the missing levels
        // only, so a second export lands beside the first rather than in a
        // second folder.
        if (!directory.isDirectory && !directory.mkdirs()) {
            throw IllegalStateException("Could not create ${directory.absolutePath}.")
        }

        val file = File(directory, fileName)
        file.writeBytes(bytes)

        // Without this the file exists but does not appear in the File Manager
        // or any app that lists documents until the next boot-time scan.
        MediaScannerConnection.scanFile(context, arrayOf(file.absolutePath), null, null)
        return file.absolutePath
    }

    /** The name MediaStore actually stored, which may be de-duplicated. */
    private fun storedName(uri: Uri): String? {
        return try {
            context.contentResolver.query(
                uri,
                arrayOf(MediaStore.MediaColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0) else null
            }
        } catch (err: Exception) {
            null
        }
    }

    /**
     * The path a person would type to find the file.
     *
     * Built rather than read out of MediaStore's `DATA` column, which is
     * deprecated and may be empty. It is only ever shown to the operator — the
     * app itself keeps no handle on the file after writing it.
     */
    private fun publicPath(relativePath: String, fileName: String): String {
        @Suppress("DEPRECATION")
        val root = Environment.getExternalStorageDirectory()
        return File(File(root, relativePath), fileName).absolutePath
    }
}
