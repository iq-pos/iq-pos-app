package com.example.flutter_frontend

import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Color
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.RemoteException
import com.imin.printer.INeoPrinterCallback
import com.imin.printer.PrinterHelper
import com.imin.printerlib.IminPrintUtils
import com.pax.dal.IDAL
import com.pax.dal.IPrinter
import com.pax.dal.entity.EFontTypeAscii
import com.pax.dal.entity.EFontTypeExtCode
import com.pax.dal.exceptions.PrinterDevException
import com.pax.neptunelite.api.NeptuneLiteUser
import com.sunmi.peripheral.printer.InnerPrinterCallback
import com.sunmi.peripheral.printer.InnerPrinterManager
import com.sunmi.peripheral.printer.InnerResultCallback
import com.sunmi.peripheral.printer.SunmiPrinterService
import com.sunmi.printerx.PrinterSdk
import com.sunmi.printerx.enums.PrinterInfo
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.CountDownLatch
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicReference

/**
 * Built-in thermal printer channel for SUNMI, iMin, and PAX terminals.
 *
 * Strictly additive to the existing LAN and USB printer channels:
 * - Automatically detects device manufacturer/model and available vendor
 *   printing services without manual setup.
 * - Only touches the matching vendor SDK on that vendor's hardware, so generic
 *   Android phones/tablets and non-matching hardware never suffer side-effects.
 * - Reuses the exact ESC/POS byte stream generated on the Dart side by
 *   `buildReceiptBuffer` so printed Order Receipts remain identical to LAN/USB.
 */
class InbuiltPrinterChannel(private val context: Context) : MethodChannel.MethodCallHandler {

    companion object {
        const val METHOD_CHANNEL = "pos/inbuilt_printer"

        private const val SUNMI_PACKAGE = "woyou.aidlservice.jiuiv5"
        private const val IMIN_SERVICE_PACKAGE = "com.imin.printerservice"
        private val PAX_PACKAGES = listOf(
            "com.pax.daemon",
            "com.pax.us.neptune",
            "com.pax.neptunelite.service",
        )

        private const val BIND_TIMEOUT_MS = 2500L
        private const val ESC_CHUNK_BYTES = 8192
    }

    private enum class Vendor { NONE, SUNMI, IMIN, PAX }

    private data class DetectionResult(
        val detected: Boolean,
        val initialized: Boolean,
        val vendor: String?,
        val manufacturer: String,
        val model: String,
        val sdkName: String?,
        val paperSize: String,
        val statusText: String,
    ) {
        fun toMap(): Map<String, Any?> = mapOf(
            "detected" to detected,
            "initialized" to initialized,
            "vendor" to vendor,
            "manufacturer" to manufacturer,
            "model" to model,
            "sdkName" to sdkName,
            "paperSize" to paperSize,
            "statusText" to statusText,
        )
    }

    private val worker = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val initLock = Any()

    @Volatile
    private var activeVendor: Vendor = Vendor.NONE

    @Volatile
    private var cachedDetection: DetectionResult? = null

    // SUNMI handles
    @Volatile
    private var sunmiService: SunmiPrinterService? = null

    @Volatile
    private var sunmiPrinterX: PrinterSdk.Printer? = null

    // iMin handles
    @Volatile
    private var useIminV2: Boolean = false

    @Volatile
    private var iminV2Initialized: Boolean = false

    @Volatile
    private var iminUtils: IminPrintUtils? = null

    @Volatile
    private var iminConnectType: IminPrintUtils.PrintConnectType =
        IminPrintUtils.PrintConnectType.USB

    // PAX handles
    @Volatile
    private var paxDal: IDAL? = null

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "detectAndInit" -> {
                worker.execute {
                    val info = detectAndInitializeInternal(forceRefresh = true)
                    postSuccess(result, info.toMap())
                }
            }

            "getStatus" -> {
                worker.execute {
                    val info = cachedDetection ?: detectAndInitializeInternal(forceRefresh = false)
                    postSuccess(result, info.toMap())
                }
            }

            "printRawEscPos" -> {
                val bytes = call.argument<ByteArray>("bytes")
                val paperSize = call.argument<String>("paperSize") ?: "mm58"
                if (bytes == null || bytes.isEmpty()) {
                    result.error("bad_args", "Nothing to print.", null)
                    return
                }
                worker.execute {
                    try {
                        printRawEscPosInternal(bytes, paperSize)
                        postSuccess(result, true)
                    } catch (err: Throwable) {
                        postError(
                            result,
                            "print_failed",
                            err.message ?: "Built-in printer printing failed.",
                        )
                    }
                }
            }

            else -> result.notImplemented()
        }
    }

    private fun postSuccess(result: MethodChannel.Result, value: Any?) {
        mainHandler.post { result.success(value) }
    }

    private fun postError(result: MethodChannel.Result, code: String, message: String) {
        mainHandler.post { result.error(code, message, null) }
    }

    // ── Detection & SDK Initialization ────────────────────────────────────

    private fun detectAndInitializeInternal(forceRefresh: Boolean): DetectionResult {
        synchronized(initLock) {
            if (!forceRefresh) {
                cachedDetection?.let { existing ->
                    if (existing.detected && existing.initialized) {
                        return existing
                    }
                }
            }

            val manufacturer = (Build.MANUFACTURER ?: "").trim()
            val brand = (Build.BRAND ?: "").trim()
            val model = resolveDeviceModel()

            val vendor = identifyVendor(manufacturer, brand, model)
            val result = when (vendor) {
                Vendor.SUNMI -> initSunmi(manufacturer, model)
                Vendor.IMIN -> initImin(manufacturer, model)
                Vendor.PAX -> initPax(manufacturer, model)
                Vendor.NONE -> DetectionResult(
                    detected = false,
                    initialized = false,
                    vendor = null,
                    manufacturer = manufacturer,
                    model = model,
                    sdkName = null,
                    paperSize = "mm58",
                    statusText = "No supported built-in printer detected.",
                )
            }

            activeVendor = if (result.detected && result.initialized) vendor else Vendor.NONE
            cachedDetection = result
            return result
        }
    }

    private fun identifyVendor(manufacturer: String, brand: String, model: String): Vendor {
        val mfg = manufacturer.lowercase()
        val brd = brand.lowercase()
        val mdl = model.lowercase()

        if (mfg.contains("sunmi") || brd.contains("sunmi") || isPackageInstalled(SUNMI_PACKAGE)) {
            return Vendor.SUNMI
        }

        val neostraProp = getSystemProperty("ro.neostra.imin_model")
        val oemProp = getSystemProperty("sys.neostra_oem_id")
        if (mfg.contains("imin") ||
            mfg.contains("neostra") ||
            brd.contains("imin") ||
            brd.contains("neostra") ||
            neostraProp.isNotEmpty() ||
            oemProp.isNotEmpty() ||
            isPackageInstalled(IMIN_SERVICE_PACKAGE)
        ) {
            return Vendor.IMIN
        }

        if (mfg.contains("pax") ||
            brd.contains("pax") ||
            mdl.startsWith("a920") ||
            mdl.startsWith("a910") ||
            mdl.startsWith("a80") ||
            mdl.startsWith("e500") ||
            mdl.startsWith("e700") ||
            PAX_PACKAGES.any { isPackageInstalled(it) }
        ) {
            return Vendor.PAX
        }

        return Vendor.NONE
    }

    // ── SUNMI Initialization & Printing ───────────────────────────────────

    private fun initSunmi(manufacturer: String, model: String): DetectionResult {
        // 1. Prefer classic InnerPrinterManager AIDL (widest coverage & direct sendRAWData)
        try {
            val existing = sunmiService
            if (existing != null) {
                val state = safeSunmiState(existing)
                if (state != 505) {
                    val paper = resolveSunmiPaperSize(existing, model)
                    return DetectionResult(
                        detected = true,
                        initialized = true,
                        vendor = "SUNMI",
                        manufacturer = manufacturer,
                        model = model,
                        sdkName = "SUNMI Printer SDK",
                        paperSize = paper,
                        statusText = describeSunmiState(state),
                    )
                }
            }

            val latch = CountDownLatch(1)
            val boundService = AtomicReference<SunmiPrinterService?>(null)
            val bindOk = InnerPrinterManager.getInstance().bindService(
                context,
                object : InnerPrinterCallback() {
                    override fun onConnected(service: SunmiPrinterService?) {
                        boundService.set(service)
                        latch.countDown()
                    }

                    override fun onDisconnected() {
                        sunmiService = null
                    }
                },
            )

            if (bindOk) {
                latch.await(BIND_TIMEOUT_MS, TimeUnit.MILLISECONDS)
                val service = boundService.get()
                if (service != null) {
                    sunmiService = service
                    try {
                        service.printerInit(null)
                    } catch (_: Throwable) {
                    }
                    val state = safeSunmiState(service)
                    if (state != 505) {
                        val paper = resolveSunmiPaperSize(service, model)
                        return DetectionResult(
                            detected = true,
                            initialized = true,
                            vendor = "SUNMI",
                            manufacturer = manufacturer,
                            model = model,
                            sdkName = "SUNMI Printer SDK",
                            paperSize = paper,
                            statusText = describeSunmiState(state),
                        )
                    }
                }
            }
        } catch (_: Throwable) {
        }

        // 2. Fallback to PrinterX SDK (Sunmi OS 4+ / newer devices)
        try {
            val latch = CountDownLatch(1)
            val foundPrinter = AtomicReference<PrinterSdk.Printer?>(null)
            PrinterSdk.getInstance().getPrinter(
                context,
                object : PrinterSdk.PrinterListen {
                    override fun onDefPrinter(printer: PrinterSdk.Printer) {
                        foundPrinter.compareAndSet(null, printer)
                        latch.countDown()
                    }

                    override fun onPrinters(printers: MutableList<PrinterSdk.Printer>) {
                        if (printers.isNotEmpty()) {
                            foundPrinter.compareAndSet(null, printers.first())
                            latch.countDown()
                        }
                    }
                },
            )
            latch.await(BIND_TIMEOUT_MS, TimeUnit.MILLISECONDS)
            val px = foundPrinter.get()
            if (px != null) {
                sunmiPrinterX = px
                val paperInfo = try {
                    px.queryApi()?.getInfo(PrinterInfo.PAPER)?.toString() ?: ""
                } catch (_: Throwable) {
                    ""
                }
                val paper = if (paperInfo.contains("80")) {
                    "mm80"
                } else {
                    inferPaperFromModel(model, is80DefaultDesktop = false)
                }
                return DetectionResult(
                    detected = true,
                    initialized = true,
                    vendor = "SUNMI",
                    manufacturer = manufacturer,
                    model = model,
                    sdkName = "SUNMI PrinterX SDK",
                    paperSize = paper,
                    statusText = "Printer ready",
                )
            }
        } catch (_: Throwable) {
        }

        return DetectionResult(
            detected = false,
            initialized = false,
            vendor = "SUNMI",
            manufacturer = manufacturer,
            model = model,
            sdkName = "SUNMI Printer SDK",
            paperSize = "mm58",
            statusText = "No built-in SUNMI printer hardware detected.",
        )
    }

    private fun safeSunmiState(service: SunmiPrinterService): Int {
        return try {
            service.updatePrinterState()
        } catch (_: Throwable) {
            1
        }
    }

    private fun describeSunmiState(state: Int): String = when (state) {
        1 -> "Printer ready"
        2 -> "Preparing printer"
        3 -> "Printer communication abnormal"
        4 -> "Out of paper"
        5 -> "Printer overheated"
        6 -> "Cover open"
        7 -> "Cutter abnormal"
        9 -> "No black mark detected"
        505 -> "No printer detected"
        else -> "Printer ready"
    }

    private fun resolveSunmiPaperSize(service: SunmiPrinterService, model: String): String {
        try {
            val paper = service.printerPaper
            if (paper == 0) return "mm80"
            if (paper == 1) return "mm58"
        } catch (_: Throwable) {
        }
        try {
            val modal = service.printerModal ?: ""
            if (modal.contains("80")) return "mm80"
            if (modal.contains("58")) return "mm58"
        } catch (_: Throwable) {
        }
        return inferPaperFromModel(model, is80DefaultDesktop = false)
    }

    private fun printViaSunmi(bytes: ByteArray) {
        val service = sunmiService
        if (service != null) {
            val state = safeSunmiState(service)
            when (state) {
                4 -> throw IllegalStateException("Built-in printer is out of paper.")
                5 -> throw IllegalStateException("Built-in printer is overheated.")
                6 -> throw IllegalStateException("Built-in printer cover is open.")
                505 -> throw IllegalStateException("Built-in printer is not connected.")
            }

            // Send in <= 8KB slices so large receipts with logos never exceed Binder IPC size
            var offset = 0
            while (offset < bytes.size) {
                val end = minOf(offset + ESC_CHUNK_BYTES, bytes.size)
                val chunk = bytes.copyOfRange(offset, end)
                val latch = CountDownLatch(1)
                val errorRef = AtomicReference<String?>(null)
                service.sendRAWData(
                    chunk,
                    object : InnerResultCallback() {
                        override fun onRunResult(isSuccess: Boolean) {
                            if (!isSuccess) {
                                errorRef.set("SUNMI printer failed to process raw data.")
                            }
                            latch.countDown()
                        }

                        override fun onReturnString(result: String?) {}

                        override fun onRaiseException(code: Int, msg: String?) {
                            errorRef.set(msg ?: "SUNMI printer exception ($code).")
                            latch.countDown()
                        }

                        override fun onPrintResult(code: Int, msg: String?) {
                            if (code != 0) {
                                errorRef.set(msg ?: "SUNMI print error ($code).")
                            }
                            latch.countDown()
                        }
                    },
                )
                if (!latch.await(15, TimeUnit.SECONDS)) {
                    throw IllegalStateException("SUNMI built-in printer timed out.")
                }
                errorRef.get()?.let { throw IllegalStateException(it) }
                offset = end
            }
            return
        }

        val px = sunmiPrinterX ?: throw IllegalStateException("SUNMI printer service is unavailable.")
        px.commandApi().sendEscCommand(bytes)
    }

    // ── iMin Initialization & Printing ────────────────────────────────────

    private fun initImin(manufacturer: String, model: String): DetectionResult {
        val preferV2 = Build.VERSION.SDK_INT >= 32 || isPackageInstalled(IMIN_SERVICE_PACKAGE)
        if (preferV2) {
            try {
                useIminV2 = true
                val helper = PrinterHelper.getInstance()
                if (!iminV2Initialized) {
                    helper.initPrinterService(context)
                    Thread.sleep(350)
                    val latch = CountDownLatch(1)
                    val initSuccess = AtomicReference(false)
                    helper.initPrinter(
                        context.packageName,
                        object : INeoPrinterCallback() {
                            override fun onRunResult(isSuccess: Boolean) {
                                initSuccess.set(isSuccess)
                                latch.countDown()
                            }

                            override fun onReturnString(result: String?) {}
                            override fun onRaiseException(code: Int, msg: String?) {
                                latch.countDown()
                            }

                            override fun onPrintResult(code: Int, msg: String?) {}
                        },
                    )
                    latch.await(BIND_TIMEOUT_MS, TimeUnit.MILLISECONDS)
                    iminV2Initialized = true
                }

                val status = helper.printerStatus
                if (status != -1) {
                    val paper = try {
                        if (helper.printerPaperType == 80) "mm80"
                        else inferPaperFromModel(model, is80DefaultDesktop = true)
                    } catch (_: Throwable) {
                        inferPaperFromModel(model, is80DefaultDesktop = true)
                    }
                    return DetectionResult(
                        detected = true,
                        initialized = true,
                        vendor = "iMin",
                        manufacturer = manufacturer,
                        model = model,
                        sdkName = "iMin Printer SDK V2",
                        paperSize = paper,
                        statusText = describeIminState(status),
                    )
                }
            } catch (_: Throwable) {
            }
        }

        // Fallback / V1 SDK (`IminPrintUtils`) for older iMin terminals
        return try {
            useIminV2 = false
            val utils = iminUtils ?: IminPrintUtils.getInstance(context).also { iminUtils = it }
            val connectType = if (
                model.contains("M2-203", ignoreCase = true) ||
                model.contains("M2-202", ignoreCase = true) ||
                model.contains("M2-Pro", ignoreCase = true) ||
                model.contains("M2-Max", ignoreCase = true) ||
                model.contains("Swift", ignoreCase = true)
            ) {
                IminPrintUtils.PrintConnectType.SPI
            } else {
                IminPrintUtils.PrintConnectType.USB
            }
            iminConnectType = connectType
            utils.resetDevice()
            utils.initPrinter(connectType)

            val status = readIminV1Status(utils, connectType)
            if (status == -1 && connectType == IminPrintUtils.PrintConnectType.USB) {
                // Retry SPI just in case an OEM iMin handheld uses SPI
                utils.initPrinter(IminPrintUtils.PrintConnectType.SPI)
                val spiStatus = readIminV1Status(utils, IminPrintUtils.PrintConnectType.SPI)
                if (spiStatus != -1) {
                    iminConnectType = IminPrintUtils.PrintConnectType.SPI
                    return DetectionResult(
                        detected = true,
                        initialized = true,
                        vendor = "iMin",
                        manufacturer = manufacturer,
                        model = model,
                        sdkName = "iMin Printer SDK",
                        paperSize = inferPaperFromModel(model, is80DefaultDesktop = false),
                        statusText = describeIminState(spiStatus),
                    )
                }
            }

            if (status == -1) {
                DetectionResult(
                    detected = false,
                    initialized = false,
                    vendor = "iMin",
                    manufacturer = manufacturer,
                    model = model,
                    sdkName = "iMin Printer SDK",
                    paperSize = "mm58",
                    statusText = "No built-in iMin printer detected.",
                )
            } else {
                DetectionResult(
                    detected = true,
                    initialized = true,
                    vendor = "iMin",
                    manufacturer = manufacturer,
                    model = model,
                    sdkName = "iMin Printer SDK",
                    paperSize = inferPaperFromModel(model, is80DefaultDesktop = false),
                    statusText = describeIminState(status),
                )
            }
        } catch (_: Throwable) {
            DetectionResult(
                detected = false,
                initialized = false,
                vendor = "iMin",
                manufacturer = manufacturer,
                model = model,
                sdkName = "iMin Printer SDK",
                paperSize = "mm58",
                statusText = "iMin printer service unavailable.",
            )
        }
    }

    private fun readIminV1Status(
        utils: IminPrintUtils,
        connectType: IminPrintUtils.PrintConnectType,
    ): Int {
        return try {
            if (connectType == IminPrintUtils.PrintConnectType.SPI) {
                val latch = CountDownLatch(1)
                val statusRef = AtomicReference(-1)
                utils.getPrinterStatus(connectType) { status ->
                    statusRef.set(status)
                    latch.countDown()
                }
                latch.await(1500, TimeUnit.MILLISECONDS)
                statusRef.get()
            } else {
                utils.getPrinterStatus(connectType)
            }
        } catch (_: Throwable) {
            -1
        }
    }

    private fun describeIminState(status: Int): String = when (status) {
        0 -> "Printer ready"
        3 -> "Cover open"
        7, 8 -> "Out of paper"
        else -> "Printer status $status"
    }

    private fun printViaImin(bytes: ByteArray) {
        if (useIminV2) {
            val helper = PrinterHelper.getInstance()
            val status = helper.printerStatus
            if (status == 3) throw IllegalStateException("Built-in printer cover is open.")
            if (status == 7 || status == 8) throw IllegalStateException("Built-in printer is out of paper.")
            if (status == -1) throw IllegalStateException("Built-in iMin printer is not connected.")

            val latch = CountDownLatch(1)
            val errorRef = AtomicReference<String?>(null)
            helper.sendRAWData(
                bytes,
                object : INeoPrinterCallback() {
                    override fun onRunResult(isSuccess: Boolean) {
                        if (!isSuccess && errorRef.get() == null) {
                            errorRef.set("iMin printer rejected raw print payload.")
                        }
                        latch.countDown()
                    }

                    override fun onReturnString(result: String?) {}

                    override fun onRaiseException(code: Int, msg: String?) {
                        errorRef.set(msg ?: "iMin printer exception ($code).")
                        latch.countDown()
                    }

                    override fun onPrintResult(code: Int, msg: String?) {
                        if (code != 0 && code != 1) {
                            errorRef.set(msg ?: "iMin print error ($code).")
                        }
                        latch.countDown()
                    }
                },
            )
            if (!latch.await(15, TimeUnit.SECONDS)) {
                throw IllegalStateException("iMin built-in printer timed out.")
            }
            errorRef.get()?.let { throw IllegalStateException(it) }
            return
        }

        val utils = iminUtils ?: throw IllegalStateException("iMin printer is not initialized.")
        val status = readIminV1Status(utils, iminConnectType)
        if (status == 3) throw IllegalStateException("Built-in printer cover is open.")
        if (status == 7 || status == 8) throw IllegalStateException("Built-in printer is out of paper.")

        var offset = 0
        while (offset < bytes.size) {
            val end = minOf(offset + ESC_CHUNK_BYTES, bytes.size)
            utils.sendRAWData(bytes.copyOfRange(offset, end))
            offset = end
        }
    }

    // ── PAX Initialization & Printing ─────────────────────────────────────

    private fun initPax(manufacturer: String, model: String): DetectionResult {
        return try {
            val dal = paxDal ?: NeptuneLiteUser.getInstance().getDal(context).also { paxDal = it }
            val printer: IPrinter = dal.printer
            printer.init()
            val status = printer.status
            val paper = resolvePaxPaperSize(printer, model)
            DetectionResult(
                detected = true,
                initialized = true,
                vendor = "PAX",
                manufacturer = manufacturer,
                model = model,
                sdkName = "PAX NeptuneLite SDK",
                paperSize = paper,
                statusText = describePaxStatus(status),
            )
        } catch (err: Throwable) {
            DetectionResult(
                detected = false,
                initialized = false,
                vendor = "PAX",
                manufacturer = manufacturer,
                model = model,
                sdkName = "PAX NeptuneLite SDK",
                paperSize = "mm58",
                statusText = err.message ?: "PAX printer service unavailable.",
            )
        }
    }

    private fun resolvePaxPaperSize(printer: IPrinter, model: String): String {
        try {
            val widthDots = printer.printerSize
            if (widthDots >= 500) return "mm80"
            if (widthDots in 200..499) return "mm58"
        } catch (_: Throwable) {
        }
        return inferPaperFromModel(model, is80DefaultDesktop = false)
    }

    private fun describePaxStatus(status: Int): String = when (status) {
        0 -> "Printer ready"
        1 -> "Printer busy"
        2 -> "Out of paper"
        3 -> "Print data error"
        4 -> "Printer malfunction"
        8 -> "Printer overheated"
        9 -> "Low battery voltage"
        else -> "Printer status $status"
    }

    /**
     * PAX's NeptuneLite `IPrinter` takes structured calls (`printBitmap`, `fontSet`,
     * `printStr`, `doubleWidth`, `doubleHeight`, `setGray`, `step`, `cutPaper`,
     * `start`) rather than a raw ESC/POS stream. This adapter decodes our own
     * `buildReceiptBuffer` byte stream faithfully so logo bitmaps, alignment,
     * emphasis, column alignment, taxes, modifiers and totals match LAN/USB.
     */
    private fun printViaPax(bytes: ByteArray, paperSize: String) {
        val dal = paxDal ?: NeptuneLiteUser.getInstance().getDal(context).also { paxDal = it }
        val printer = dal.printer
        printer.init()

        val initialStatus = try {
            printer.status
        } catch (_: Throwable) {
            0
        }
        if (initialStatus == 2) {
            throw IllegalStateException("Built-in printer is out of paper.")
        }
        if (initialStatus == 8) {
            throw IllegalStateException("Built-in printer is overheated.")
        }

        val cols = if (paperSize == "mm80") 48 else 32
        val asciiFont = if (paperSize == "mm80") {
            EFontTypeAscii.FONT_8_16
        } else {
            EFontTypeAscii.FONT_12_24
        }
        printer.fontSet(asciiFont, EFontTypeExtCode.FONT_16_16)
        printer.spaceSet(0.toByte(), 4.toByte())
        printer.setGray(1)

        var alignCenter = false
        var doubleSize = false
        var wantsCut = false
        val lineBuf = ByteArrayOutputStream()

        fun flushLine(forceNewline: Boolean = false) {
            if (lineBuf.size() == 0 && !forceNewline) return
            val rawLine = lineBuf.toString("UTF-8")
            lineBuf.reset()

            val effectiveCols = if (doubleSize) (cols / 2).coerceAtLeast(16) else cols
            val output = if (alignCenter && rawLine.isNotEmpty() && rawLine.length < effectiveCols) {
                val leftPad = (effectiveCols - rawLine.length) / 2
                " ".repeat(leftPad) + rawLine
            } else {
                rawLine
            }
            printer.printStr(if (forceNewline) "$output\n" else output, "UTF-8")
        }

        var i = 0
        while (i < bytes.size) {
            val b = bytes[i].toInt() and 0xFF
            if (b == 0x1B && i + 1 < bytes.size) {
                val cmd = bytes[i + 1].toInt() and 0xFF
                when (cmd) {
                    0x40 -> { // ESC @ (init)
                        flushLine(false)
                        alignCenter = false
                        doubleSize = false
                        printer.doubleWidth(false, false)
                        printer.doubleHeight(false, false)
                        printer.setGray(1)
                        i += 2
                        continue
                    }
                    0x61 -> { // ESC a n (alignment)
                        if (i + 2 < bytes.size) {
                            val mode = bytes[i + 2].toInt() and 0xFF
                            alignCenter = (mode == 1)
                            i += 3
                            continue
                        }
                    }
                    0x45 -> { // ESC E n (bold)
                        if (i + 2 < bytes.size) {
                            flushLine(false)
                            val boldOn = (bytes[i + 2].toInt() and 0xFF) != 0
                            printer.setGray(if (boldOn) 3 else 1)
                            i += 3
                            continue
                        }
                    }
                }
            } else if (b == 0x1D && i + 1 < bytes.size) {
                val cmd = bytes[i + 1].toInt() and 0xFF
                when (cmd) {
                    0x4C -> { // GS L nL nH (left margin)
                        i += 4
                        continue
                    }
                    0x21 -> { // GS ! n (character size)
                        if (i + 2 < bytes.size) {
                            flushLine(false)
                            doubleSize = (bytes[i + 2].toInt() and 0xFF) != 0
                            printer.doubleWidth(doubleSize, doubleSize)
                            printer.doubleHeight(doubleSize, doubleSize)
                            i += 3
                            continue
                        }
                    }
                    0x56 -> { // GS V m [n] (cut)
                        flushLine(false)
                        wantsCut = true
                        val mode = if (i + 2 < bytes.size) (bytes[i + 2].toInt() and 0xFF) else 0
                        i += if (mode == 65 || mode == 66) 4 else 3
                        continue
                    }
                    0x76 -> { // GS v 0 m xL xH yL yH d1...dk (raster bit image)
                        if (i + 7 < bytes.size && (bytes[i + 2].toInt() and 0xFF) == 0x30) {
                            flushLine(false)
                            val xL = bytes[i + 4].toInt() and 0xFF
                            val xH = bytes[i + 5].toInt() and 0xFF
                            val yL = bytes[i + 6].toInt() and 0xFF
                            val yH = bytes[i + 7].toInt() and 0xFF
                            val widthBytes = xL + (xH shl 8)
                            val heightPx = yL + (yH shl 8)
                            val dataStart = i + 8
                            val dataLen = widthBytes * heightPx
                            if (widthBytes > 0 && heightPx > 0 && dataStart + dataLen <= bytes.size) {
                                val bmp = decodeRasterBitmap(bytes, dataStart, widthBytes, heightPx)
                                printer.printBitmap(bmp)
                                bmp.recycle()
                            }
                            i = (dataStart + dataLen).coerceAtMost(bytes.size)
                            continue
                        }
                    }
                    0x28 -> { // GS ( k ... QR code sequence
                        if (i + 4 < bytes.size) {
                            val pL = bytes[i + 3].toInt() and 0xFF
                            val pH = bytes[i + 4].toInt() and 0xFF
                            val len = pL + (pH shl 8)
                            i += 5 + len
                            continue
                        }
                    }
                }
            }

            if (b == 0x0A) { // '\n'
                flushLine(true)
            } else if (b != 0x0D) { // ignore CR reset byte emitted after GS v 0
                lineBuf.write(b)
            }
            i++
        }

        flushLine(false)
        printer.step(50)

        if (wantsCut) {
            try {
                if (printer.cutMode >= 0) {
                    printer.cutPaper(0)
                }
            } catch (_: PrinterDevException) {
            } catch (_: Throwable) {
            }
        }

        val startCode = printer.start()
        if (startCode != 0) {
            throw IllegalStateException("PAX built-in printer failed: ${describePaxStatus(startCode)}.")
        }
    }

    private fun decodeRasterBitmap(
        bytes: ByteArray,
        offset: Int,
        widthBytes: Int,
        height: Int,
    ): Bitmap {
        val widthPx = widthBytes * 8
        val pixels = IntArray(widthPx * height)
        for (y in 0 until height) {
            val rowBase = offset + y * widthBytes
            val outRow = y * widthPx
            for (byteIdx in 0 until widthBytes) {
                val b = bytes[rowBase + byteIdx].toInt() and 0xFF
                for (bit in 0 until 8) {
                    val isBlack = (b and (1 shl (7 - bit))) != 0
                    pixels[outRow + byteIdx * 8 + bit] = if (isBlack) Color.BLACK else Color.WHITE
                }
            }
        }
        return Bitmap.createBitmap(pixels, widthPx, height, Bitmap.Config.ARGB_8888)
    }

    // ── Dispatch & Utilities ──────────────────────────────────────────────

    private fun printRawEscPosInternal(bytes: ByteArray, paperSize: String) {
        if (activeVendor == Vendor.NONE) {
            detectAndInitializeInternal(forceRefresh = false)
        }
        when (activeVendor) {
            Vendor.SUNMI -> printViaSunmi(bytes)
            Vendor.IMIN -> printViaImin(bytes)
            Vendor.PAX -> printViaPax(bytes, paperSize)
            Vendor.NONE -> throw IllegalStateException(
                "No supported built-in printer detected on this device.",
            )
        }
    }

    private fun isPackageInstalled(packageName: String): Boolean {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                context.packageManager.getPackageInfo(
                    packageName,
                    PackageManager.PackageInfoFlags.of(0),
                )
            } else {
                @Suppress("DEPRECATION")
                context.packageManager.getPackageInfo(packageName, 0)
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun getSystemProperty(key: String): String {
        return try {
            val cls = Class.forName("android.os.SystemProperties")
            val get = cls.getMethod("get", String::class.java, String::class.java)
            (get.invoke(null, key, "") as? String)?.trim() ?: ""
        } catch (_: Throwable) {
            ""
        }
    }

    private fun resolveDeviceModel(): String {
        val neostra = getSystemProperty("ro.neostra.imin_model")
        if (neostra.isNotEmpty()) return neostra
        return (Build.MODEL ?: "POS Device").trim()
    }

    private fun inferPaperFromModel(model: String, is80DefaultDesktop: Boolean): String {
        val m = model.lowercase()
        val is80 = m.contains("t1") && !m.contains("mini") ||
            m.contains("t2") && !m.contains("mini") ||
            m.contains("t3") ||
            m.contains("d1") ||
            m.contains("d2") && !m.contains("mini") ||
            m.contains("d3") ||
            m.contains("d4") ||
            m.contains("k1") ||
            m.contains("k2") ||
            m.contains("s2") ||
            m.contains("swan") ||
            m.contains("crane") ||
            m.contains("e500") ||
            m.contains("e700") ||
            m.contains("e800")
        val is58 = m.contains("mini") ||
            m.contains("v1") ||
            m.contains("v2") ||
            m.contains("v3") && !m.contains("mix") ||
            m.contains("p2") ||
            m.contains("m2") ||
            m.contains("swift") ||
            m.contains("a920") ||
            m.contains("a910") ||
            m.contains("a80")
        return when {
            is80 -> "mm80"
            is58 -> "mm58"
            is80DefaultDesktop -> "mm80"
            else -> "mm58"
        }
    }
}
