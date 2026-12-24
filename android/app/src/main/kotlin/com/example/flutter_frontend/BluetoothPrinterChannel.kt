package com.example.flutter_frontend

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothClass
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.io.IOException
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Paired Bluetooth Classic (SPP / RFCOMM) thermal printer driver for Android.
 *
 * Mirrors `UsbPrinterChannel.kt` and `ScannerChannel.kt`:
 * - Uses API 31+ runtime `BLUETOOTH_CONNECT` / `BLUETOOTH_SCAN` permissions
 *   (legacy install-time permissions below API 31).
 * - Enumerates bonded devices, prioritizing imaging/printer class devices.
 * - Writes raw ESC/POS bytes on a background executor via the standard SPP
 *   UUID (with reflection RFCOMM channel-1 fallback for thermal printers that
 *   reject SDP lookup).
 */
class BluetoothPrinterChannel(
    private val context: Context,
) : MethodChannel.MethodCallHandler, PluginRegistry.RequestPermissionsResultListener {

    var activity: Activity? = null

    private val executor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private var pendingPermissionResult: MethodChannel.Result? = null

    companion object {
        const val METHOD_CHANNEL = "pos/bluetooth_printer"
        private const val REQUEST_CODE = 0xB791
        private val SPP_UUID: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
        private const val WRITE_CHUNK_SIZE = 1024

        private val PRINTER_NAME_HINTS = listOf(
            "printer", "thermal", "pos", "receipt", "rpp", "mpt", "pt-",
            "tm-", "star", "epson", "xprinter", "xp-", "zj-", "bixolon",
            "hprt", "gprinter", "munbyn", "sunmi", "innerprinter", "bt-"
        )

        private fun bluetoothPermissions(): Array<String> =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                arrayOf(
                    Manifest.permission.BLUETOOTH_CONNECT,
                    Manifest.permission.BLUETOOTH_SCAN,
                )
            } else {
                emptyArray()
            }
    }

    private fun bluetoothAdapter(): BluetoothAdapter? {
        val manager = context.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        return manager?.adapter
    }

    private fun hasBluetoothPermission(): Boolean {
        val perms = bluetoothPermissions()
        if (perms.isEmpty()) return true
        return perms.all {
            context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
        }
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hasPermission" -> result.success(hasBluetoothPermission())
            "requestPermission" -> requestPermission(result)
            "list" -> listPairedDevices(result)
            "write" -> {
                val address = call.argument<String>("address")?.trim() ?: ""
                val bytes = call.argument<ByteArray>("bytes")
                if (address.isEmpty()) {
                    result.error("INVALID_ADDRESS", "Bluetooth printer address is required.", null)
                    return
                }
                if (bytes == null || bytes.isEmpty()) {
                    result.error("EMPTY_BUFFER", "No print data provided.", null)
                    return
                }
                writeToPrinter(address, bytes, result)
            }
            else -> result.notImplemented()
        }
    }

    private fun requestPermission(result: MethodChannel.Result) {
        if (hasBluetoothPermission()) {
            result.success(true)
            return
        }
        val act = activity
        if (act == null) {
            result.success(false)
            return
        }
        if (pendingPermissionResult != null) {
            result.success(false)
            return
        }
        pendingPermissionResult = result
        act.requestPermissions(bluetoothPermissions(), REQUEST_CODE)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ): Boolean {
        if (requestCode != REQUEST_CODE) return false
        val pending = pendingPermissionResult ?: return true
        pendingPermissionResult = null
        val granted = grantResults.isNotEmpty() &&
            grantResults.all { it == PackageManager.PERMISSION_GRANTED }
        pending.success(granted)
        return true
    }

    @SuppressLint("MissingPermission")
    private fun listPairedDevices(result: MethodChannel.Result) {
        val adapter = bluetoothAdapter()
        if (adapter == null) {
            result.success(emptyList<Map<String, Any>>())
            return
        }
        if (!hasBluetoothPermission()) {
            result.error(
                "PERMISSION_DENIED",
                "Bluetooth permission is required to list paired printers.",
                null
            )
            return
        }
        if (!adapter.isEnabled) {
            result.error(
                "BLUETOOTH_DISABLED",
                "Bluetooth is turned off. Please enable Bluetooth in device settings.",
                null
            )
            return
        }

        try {
            val bonded = adapter.bondedDevices ?: emptySet()
            val mapped = bonded.map { device ->
                val name = (device.name ?: "").trim().ifEmpty { device.address }
                val lower = name.lowercase()
                val isImaging = device.bluetoothClass?.majorDeviceClass ==
                    BluetoothClass.Device.Major.IMAGING
                val isLikelyPrinter = isImaging ||
                    PRINTER_NAME_HINTS.any { hint -> lower.contains(hint) }

                mapOf(
                    "address" to device.address,
                    "name" to name,
                    "bondState" to device.bondState,
                    "isPrinter" to isLikelyPrinter,
                )
            }.sortedWith(
                compareByDescending<Map<String, Any>> { it["isPrinter"] == true }
                    .thenBy { (it["name"] as String).lowercase() }
            )
            result.success(mapped)
        } catch (e: SecurityException) {
            result.error("PERMISSION_DENIED", e.message ?: "Bluetooth permission denied.", null)
        } catch (e: Exception) {
            result.error("LIST_FAILED", e.message ?: "Failed to list Bluetooth devices.", null)
        }
    }

    @SuppressLint("MissingPermission")
    private fun openSocket(device: BluetoothDevice): BluetoothSocket {
        try {
            val sock = device.createRfcommSocketToServiceRecord(SPP_UUID)
            sock.connect()
            return sock
        } catch (primaryErr: IOException) {
            // Fallback for thermal printers whose SDP record does not expose SPP cleanly.
            try {
                val method = device.javaClass.getMethod(
                    "createRfcommSocket",
                    Int::class.javaPrimitiveType
                )
                val fallback = method.invoke(device, 1) as BluetoothSocket
                fallback.connect()
                return fallback
            } catch (fallbackErr: Exception) {
                throw IOException(
                    "Could not connect to Bluetooth printer ${device.address}: ${primaryErr.message ?: fallbackErr.message}"
                )
            }
        }
    }

    @SuppressLint("MissingPermission")
    private fun writeToPrinter(
        address: String,
        bytes: ByteArray,
        result: MethodChannel.Result
    ) {
        val adapter = bluetoothAdapter()
        if (adapter == null) {
            result.error("BLUETOOTH_UNAVAILABLE", "This device does not support Bluetooth.", null)
            return
        }
        if (!hasBluetoothPermission()) {
            result.error(
                "PERMISSION_DENIED",
                "Bluetooth permission is required to print. Please allow Bluetooth access.",
                null
            )
            return
        }
        if (!adapter.isEnabled) {
            result.error(
                "BLUETOOTH_DISABLED",
                "Bluetooth is turned off. Please turn on Bluetooth and retry.",
                null
            )
            return
        }

        executor.execute {
            var socket: BluetoothSocket? = null
            try {
                try {
                    if (adapter.isDiscovering) {
                        adapter.cancelDiscovery()
                    }
                } catch (_: Exception) {}

                val device = adapter.getRemoteDevice(address)
                socket = openSocket(device)
                val out = socket.outputStream
                var offset = 0
                while (offset < bytes.size) {
                    val end = minOf(offset + WRITE_CHUNK_SIZE, bytes.size)
                    out.write(bytes, offset, end - offset)
                    out.flush()
                    offset = end
                }
                // Brief drain pause so thermal printers finish reading the trailing cut command.
                try {
                    Thread.sleep(150)
                } catch (_: InterruptedException) {}

                mainHandler.post { result.success(true) }
            } catch (e: IllegalArgumentException) {
                mainHandler.post {
                    result.error("INVALID_ADDRESS", "Invalid Bluetooth MAC address: $address", null)
                }
            } catch (e: SecurityException) {
                mainHandler.post {
                    result.error("PERMISSION_DENIED", e.message ?: "Bluetooth permission denied.", null)
                }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error("WRITE_FAILED", e.message ?: "Bluetooth printing failed.", null)
                }
            } finally {
                try {
                    socket?.close()
                } catch (_: Exception) {}
            }
        }
    }

    fun dispose() {
        executor.shutdownNow()
    }
}
