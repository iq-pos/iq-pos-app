package com.example.flutter_frontend

import android.Manifest
import android.app.Activity
import android.bluetooth.BluetoothClass
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.content.Context
import android.content.pm.PackageManager
import android.hardware.usb.UsbConstants
import android.hardware.usb.UsbDevice
import android.hardware.usb.UsbManager
import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry

/**
 * Barcode scanner discovery and the permissions it needs, on Android.
 *
 * A scanner — USB or Bluetooth — presents itself to Android as a keyboard, so
 * the *scanning* itself needs no permission at all: the keystrokes arrive
 * through the ordinary input pipeline and `BarcodeScannerService` reads them
 * off `HardwareKeyboard`. What needs permission is telling the operator which
 * scanner they have and whether it is connected, which means reading the
 * device lists:
 *
 *   - USB:       no runtime permission. Enumerating the bus is free; only
 *                *opening* a device needs consent, and a keyboard-wedge
 *                scanner is never opened, so `usb_device_filter.xml` handles
 *                the attach prompt on its own.
 *   - Bluetooth: BLUETOOTH_CONNECT on Android 12+ to read bonded devices and
 *                their names; the legacy BLUETOOTH permission below that, which
 *                is install-time and needs no request. Without it the paired
 *                scanner simply cannot be listed.
 *
 * The permission is requested when the Barcode Scanner screen is opened rather
 * than at launch, so the prompt arrives with a reason the operator can see.
 */
class ScannerChannel(
    private val context: Context,
) : MethodChannel.MethodCallHandler, PluginRegistry.RequestPermissionsResultListener {

    /** Set by MainActivity; null while no activity is attached. */
    var activity: Activity? = null

    companion object {
        const val METHOD_CHANNEL = "pos/barcode_scanner"

        private const val REQUEST_CODE = 0x5CA4

        /**
         * Vendors whose barcode scanners appear on a POS counter.
         *
         * Used to tell a scanner apart from the till's own keyboard on the USB
         * bus, and to give a friendlier name than the "USB Keyboard" most guns
         * report. Keep in step with `usb_device_filter.xml` and
         * `_knownVendors` in `barcode_scanner_service.dart`.
         */
        private val SCANNER_VENDOR_IDS = mapOf(
            0x0c2e to "Honeywell",
            0x0536 to "Honeywell/HHP",
            0x05e0 to "Symbol/Zebra",
            0x05f9 to "Datalogic",
            0x1eab to "Newland",
            0x1a86 to "Netum",
            0x2dd6 to "Inateck",
            0x24ea to "Tera",
        )

        /**
         * The Bluetooth permissions this Android version actually uses.
         *
         * Empty below API 31: BLUETOOTH and BLUETOOTH_ADMIN are install-time
         * permissions, already granted by the manifest, and requesting them at
         * runtime returns "denied" forever on some OEM builds.
         */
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

    /** Completed by [onRequestPermissionsResult]; null when none is in flight. */
    private var pendingResult: MethodChannel.Result? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "hasPermissions" -> result.success(hasBluetoothPermissions())
            "requestPermissions" -> requestPermissions(result)
            "listScanners" -> result.success(listScanners())
            else -> result.notImplemented()
        }
    }

    // ── PERMISSIONS ───────────────────────────────────────────────

    // Platform APIs rather than androidx's ContextCompat/ActivityCompat: both
    // exist from API 23, well below anything this app runs on, and reaching
    // for them here would make the module depend on androidx.core arriving
    // transitively through the Flutter embedding.
    private fun hasBluetoothPermissions(): Boolean =
        bluetoothPermissions().all {
            context.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
        }

    private fun requestPermissions(result: MethodChannel.Result) {
        if (hasBluetoothPermissions()) {
            result.success(true)
            return
        }

        val host = activity
        if (host == null) {
            // Nothing to show a dialog on. Reported rather than queued: a
            // request the operator never sees would leave the screen waiting
            // on a prompt that is not coming.
            result.success(false)
            return
        }

        // A second request while one is open would strand the first caller's
        // Result, and completing a Result twice crashes the engine.
        if (pendingResult != null) {
            result.success(false)
            return
        }

        pendingResult = result
        host.requestPermissions(bluetoothPermissions(), REQUEST_CODE)
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != REQUEST_CODE) return false

        val result = pendingResult
        pendingResult = null

        // Re-read rather than trusting grantResults: an empty array means the
        // request was cancelled, and the permission may already have been held.
        result?.success(hasBluetoothPermissions())
        return true
    }

    // ── DISCOVERY ─────────────────────────────────────────────────

    /**
     * Every scanner Android currently knows about, in the shape
     * `barcode_scanner_model.dart` parses.
     *
     * USB and Bluetooth are collected separately because Android exposes them
     * through unrelated APIs — there is no single device list the way Windows
     * PnP gives one.
     */
    private fun listScanners(): List<Map<String, Any>> =
        usbScanners() + bluetoothScanners()

    private fun usbScanners(): List<Map<String, Any>> {
        val manager = context.getSystemService(Context.USB_SERVICE) as? UsbManager
            ?: return emptyList()

        return manager.deviceList.values
            .filter { isKeyboardLike(it) }
            .map { device ->
                val vendor = SCANNER_VENDOR_IDS[device.vendorId]
                mapOf(
                    // The device name is Android's stable bus path. Two
                    // identical scanners report the same product string, so
                    // the selection has to key on this.
                    "id" to device.deviceName,
                    "name" to (device.productName?.takeIf { it.isNotBlank() }
                        ?: vendor?.let { "$it Scanner" }
                        ?: "USB Barcode Scanner"),
                    "connection_type" to "usb",
                    // Present in deviceList means present on the bus.
                    "is_connected" to true,
                    "vendor_id" to device.vendorId,
                    "product_id" to device.productId,
                )
            }
    }

    /**
     * Whether a USB device could be a keyboard-wedge scanner.
     *
     * A known scanner vendor counts outright. Otherwise the device has to
     * declare an HID interface with the boot-keyboard protocol, which is what
     * every wedge scanner does and what excludes mice, card readers and the
     * phone somebody plugged in to charge.
     */
    private fun isKeyboardLike(device: UsbDevice): Boolean {
        if (SCANNER_VENDOR_IDS.containsKey(device.vendorId)) return true

        for (i in 0 until device.interfaceCount) {
            val iface = device.getInterface(i)
            if (iface.interfaceClass == UsbConstants.USB_CLASS_HID &&
                iface.interfaceProtocol == 1 // boot keyboard
            ) {
                return true
            }
        }
        return false
    }

    private fun bluetoothScanners(): List<Map<String, Any>> {
        if (!hasBluetoothPermissions()) return emptyList()

        val manager = context.getSystemService(Context.BLUETOOTH_SERVICE)
            as? BluetoothManager ?: return emptyList()
        val adapter = manager.adapter ?: return emptyList()
        if (!adapter.isEnabled) return emptyList()

        return try {
            adapter.bondedDevices
                .filter { isInputDevice(it) }
                .map { device ->
                    mapOf(
                        "id" to device.address,
                        "name" to (device.name?.takeIf { it.isNotBlank() }
                            ?: "Bluetooth Barcode Scanner"),
                        "connection_type" to "bluetooth",
                        "is_connected" to isConnected(device),
                    )
                }
        } catch (_: SecurityException) {
            // Permission revoked between the check above and the read. Not
            // worth crashing a till over — the list is simply empty.
            emptyList()
        }
    }

    /**
     * Paired devices that present as a keyboard or a generic peripheral.
     *
     * Filtered so the list is scanners rather than every headset and car kit
     * the tablet has ever been paired with.
     */
    private fun isInputDevice(device: BluetoothDevice): Boolean {
        val deviceClass = device.bluetoothClass ?: return false
        if (deviceClass.majorDeviceClass != BluetoothClass.Device.Major.PERIPHERAL) {
            return false
        }
        return true
    }

    /**
     * Whether a paired device is currently connected.
     *
     * `BluetoothDevice.isConnected()` is public API in behaviour but hidden
     * from the SDK, so it is reached by reflection. A failure reports "not
     * connected" rather than throwing: an over-optimistic green dot next to a
     * scanner that is actually asleep is worse than an unknown one, because
     * the operator would stop looking for the real problem.
     */
    private fun isConnected(device: BluetoothDevice): Boolean = try {
        val method = BluetoothDevice::class.java.getMethod("isConnected")
        method.invoke(device) as? Boolean ?: false
    } catch (_: Exception) {
        false
    }
}
