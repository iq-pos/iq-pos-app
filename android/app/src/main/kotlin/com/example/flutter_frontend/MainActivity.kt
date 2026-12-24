package com.example.flutter_frontend

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Android has no print spooler to hand a receipt to, so a USB printer
        // plugged into the device is driven directly. Registered on the
        // application context: the channel outlives a configuration change,
        // and its broadcast receivers must not hold this activity.
        val usbPrinter = UsbPrinterChannel(applicationContext)

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            UsbPrinterChannel.METHOD_CHANNEL
        ).setMethodCallHandler(usbPrinter)

        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            UsbPrinterChannel.EVENT_CHANNEL
        ).setStreamHandler(usbPrinter)

        // Built-in thermal printers (SUNMI, iMin, PAX). Registered on
        // applicationContext cleanly alongside USB without interfering with
        // existing LAN/USB printer workflows or non-matching hardware.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            InbuiltPrinterChannel.METHOD_CHANNEL
        ).setMethodCallHandler(InbuiltPrinterChannel(applicationContext))

        // Barcode scanners. Held as a field because it has to be handed the
        // permission callback, which arrives on the activity — unlike the
        // printer channel, which only ever talks to the application context.
        val scanner = ScannerChannel(applicationContext)
        scanner.activity = this
        scannerChannel = scanner

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            ScannerChannel.METHOD_CHANNEL
        ).setMethodCallHandler(scanner)

        // Exported barcode sheets, which have to land where the File Manager
        // will show them. Application context again: writing a file needs
        // nothing from the activity, and holding one would outlive a rotation.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            FileExportChannel.METHOD_CHANNEL
        ).setMethodCallHandler(FileExportChannel(applicationContext))

        // App self-update helpers (storage capacity check, Android unknown-apps
        // settings activity result, and FileProvider APK installation intent).
        val appUpdate = AppUpdateChannel(applicationContext)
        appUpdate.activity = this
        appUpdateChannel = appUpdate

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            AppUpdateChannel.METHOD_CHANNEL
        ).setMethodCallHandler(appUpdate)

        // Stable physical device identifier & name for terminal device pairing.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            DeviceIdentityChannel.METHOD_CHANNEL
        ).setMethodCallHandler(DeviceIdentityChannel(applicationContext))

        // Paired Bluetooth Classic (SPP/RFCOMM) thermal printers.
        val bluetoothPrinter = BluetoothPrinterChannel(applicationContext)
        bluetoothPrinter.activity = this
        bluetoothPrinterChannel = bluetoothPrinter

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            BluetoothPrinterChannel.METHOD_CHANNEL
        ).setMethodCallHandler(bluetoothPrinter)
    }

    private var scannerChannel: ScannerChannel? = null
    private var appUpdateChannel: AppUpdateChannel? = null
    private var bluetoothPrinterChannel: BluetoothPrinterChannel? = null

    /// Routed by hand rather than through a plugin registrar: this is an
    /// app-local channel, and without this the Bluetooth permission dialog's
    /// answer would never reach the Dart side, leaving the Scanner screen
    /// waiting forever on a prompt the operator had already dismissed.
    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        scannerChannel?.onRequestPermissionsResult(requestCode, permissions, grantResults)
        bluetoothPrinterChannel?.onRequestPermissionsResult(requestCode, permissions, grantResults)
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        appUpdateChannel?.onActivityResult(requestCode, resultCode, data)
    }

    override fun onDestroy() {
        // The channel outlives this activity only in the sense that Flutter may
        // not have torn it down yet; the reference must go either way.
        scannerChannel?.activity = null
        scannerChannel = null
        appUpdateChannel?.activity = null
        appUpdateChannel = null
        bluetoothPrinterChannel?.activity = null
        bluetoothPrinterChannel?.dispose()
        bluetoothPrinterChannel = null
        super.onDestroy()
    }
}
