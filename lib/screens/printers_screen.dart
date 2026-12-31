import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/printer_group_model.dart';
import '../models/printer_settings_model.dart';
import '../models/receipt_model.dart' show PrintDocument;
import '../models/receipt_routing_model.dart';
import '../printing/android_bluetooth_printer.dart';
import '../printing/android_usb_printer.dart';
import '../printing/esc_pos.dart';
import '../printing/inbuilt_printer.dart';
import '../services/auth_service.dart';
import '../services/printer_service.dart';
import '../widgets/api_error_toaster.dart';
import '../widgets/app_dropdown.dart';
import '../widgets/label_logo_dialog.dart';

/// Whether this build drives USB printers off the device's own USB bus.
///
/// True only on Android, where there is no print spooler to enumerate: the app
/// watches the bus itself, so the Printers screen has hot-plug behaviour and
/// permission prompts that the Windows build has no equivalent of.
bool get _usesDirectUsb => !kIsWeb && Platform.isAndroid;

// ══════════════════════════════════════════════════════
//  PRINTERS SCREEN
//
//  Port of `src/pages/Printers.jsx` + `src/components/printers/
//  PrinterFormModal.jsx`: a printer list on the left, an add/edit form panel
//  on the right. Backed by [PrinterService], which is the Dart equivalent of
//  the Electron `printers:*` IPC handlers.
// ══════════════════════════════════════════════════════

class PrintersScreen extends StatefulWidget {
  final VoidCallback? onMenuToggle;

  const PrintersScreen({super.key, this.onMenuToggle});

  @override
  State<PrintersScreen> createState() => _PrintersScreenState();
}

class _PrintersScreenState extends State<PrintersScreen> {
  bool _loading = true;
  List<PrinterSettings> _printers = [];

  PrinterSettings? _editingPrinter; // null = "add printer" mode
  bool _isAdding = false;
  String? _businessNameDefault;
  bool _isSyncingPrinters = false;

  /// `{ printerId: 'testing' | 'ok' | '<error message>' }`
  final Map<int, String?> _testStatus = {};

  /// USB printers currently on the bus, on platforms the app enumerates
  /// itself. Shown as a live strip so a printer that has just been plugged in
  /// is visibly detected before anyone opens the form.
  List<SystemPrinter> _detectedUsb = [];
  StreamSubscription<String>? _usbWatch;

  InbuiltPrinterInfo _inbuiltInfo = InbuiltPrinterInfo.notDetected;
  bool _inbuiltOrderReceiptEnabled = true;
  bool _inbuiltLoading = true;
  String? _inbuiltTestStatus;

  @override
  void initState() {
    super.initState();
    _loadPrinters();
    _loadBusinessName();
    _loadInbuiltPrinter();
    InbuiltPrinterManager.instance.infoNotifier
        .addListener(_onInbuiltInfoChanged);

    if (_usesDirectUsb) {
      _loadDetectedUsb();
      _usbWatch = androidUsbHotplug().listen((_) => _loadDetectedUsb());
    }
  }

  @override
  void dispose() {
    InbuiltPrinterManager.instance.infoNotifier
        .removeListener(_onInbuiltInfoChanged);
    _usbWatch?.cancel();
    super.dispose();
  }

  void _onInbuiltInfoChanged() {
    if (!mounted) return;
    setState(() {
      _inbuiltInfo = InbuiltPrinterManager.instance.currentInfo;
    });
  }

  Future<void> _loadInbuiltPrinter() async {
    final enabled =
        await InbuiltPrinterManager.instance.isOrderReceiptEnabled();
    final info = await InbuiltPrinterManager.instance.autoDetectAndInitialize(
      forceRefresh: true,
    );
    if (!mounted) return;
    setState(() {
      _inbuiltOrderReceiptEnabled = enabled;
      _inbuiltInfo = info;
      _inbuiltLoading = false;
    });
  }

  Future<void> _handleToggleInbuiltOrderReceipt(bool enabled) async {
    await InbuiltPrinterManager.instance.setOrderReceiptEnabled(enabled);
    if (!mounted) return;
    setState(() => _inbuiltOrderReceiptEnabled = enabled);
  }

  Future<void> _handleTestInbuiltPrinter() async {
    setState(() => _inbuiltTestStatus = 'testing');
    final result = await PrinterService.instance.testPrintInbuilt();
    if (!mounted) return;
    setState(() => _inbuiltTestStatus = result.success ? 'ok' : result.error);
    Future.delayed(const Duration(seconds: 5), () {
      if (!mounted) return;
      setState(() => _inbuiltTestStatus = null);
    });
  }

  Future<void> _loadDetectedUsb() async {
    final detected = await PrinterService.instance.getSystemPrinters();
    if (!mounted) return;
    setState(() => _detectedUsb = detected);
  }

  /// Flips one receipt type on one printer.
  ///
  /// Scoped to the printer that owns the switch, so a site with ten of them
  /// has ten independent pairs — this is the whole point of the setting.
  Future<void> _handleToggleRole(
    int printerId,
    ReceiptRole role,
    bool enabled,
  ) async {
    await PrinterService.instance.setPrinterRole(printerId, role, enabled);
    await _loadPrinters();
  }

  /// Test print keyed by role rather than by printer id.
  ///
  /// Negative keys so the two never collide with a printer's own row status —
  /// the routing card and the list below it can both be mid-test at once.
  Future<void> _handleTestRole(ReceiptRole role) async {
    final key = _roleStatusKey(role);
    setState(() => _testStatus[key] = 'testing');
    final result = await PrinterService.instance.testPrintRole(role);
    if (!mounted) return;
    setState(() => _testStatus[key] = result.success ? 'ok' : result.error);
    Future.delayed(const Duration(seconds: 5), () {
      if (!mounted) return;
      setState(() => _testStatus[key] = null);
    });
  }

  static int _roleStatusKey(ReceiptRole role) =>
      role == ReceiptRole.orderReceipt ? -1 : -2;

  Future<void> _loadBusinessName() async {
    final user = await AuthService.instance.getStoredUser();
    if (!mounted) return;
    setState(() => _businessNameDefault = user?.companyName);
  }

  Future<void> _loadPrinters() async {
    setState(() => _loading = true);
    await PrinterService.instance.fetchPrinterGroups(forceRefresh: true);
    final data = await PrinterService.instance.list();
    if (!mounted) return;
    setState(() {
      _printers = data;
      _loading = false;
    });
  }

  Future<void> _handleSetDefault(int id) async {
    await PrinterService.instance.setDefault(id);
    await _loadPrinters();
  }

  Future<void> _handleToggleEnabled(int id, bool isEnabled) async {
    await PrinterService.instance.toggleEnabled(id, isEnabled);
    await _loadPrinters();
  }

  Future<void> _handleTogglePrintReports(int id, bool printReports) async {
    await PrinterService.instance.togglePrintReports(id, printReports);
    await _loadPrinters();
  }

  Future<void> _handleToggleUsbLabelPrinter(
    int id,
    bool regularReceiptMode,
  ) async {
    await PrinterService.instance
        .toggleUsbLabelPrinter(id, regularReceiptMode);
    await _loadPrinters();
  }

  Future<void> _handleChangeUsbLabelSize(int id, String sizeKey) async {
    await PrinterService.instance.setUsbLabelSize(id, sizeKey);
    await _loadPrinters();
  }

  Future<void> _handleTestLabelPrint(int id) async {
    setState(() => _testStatus[id] = 'testing');
    final result = await PrinterService.instance.testPrintLabel(id);
    if (!mounted) return;
    setState(() => _testStatus[id] = result.success ? 'ok' : result.error);
    Future.delayed(const Duration(seconds: 5), () {
      if (!mounted) return;
      setState(() => _testStatus[id] = null);
    });
  }

  Future<void> _handleOpenAddLogoDialog(PrinterSettings printer) async {
    await showLabelLogoDialog(context, printer: printer);
  }

  Future<void> _handleEditPrinterGroups(PrinterSettings printer) async {
    final selectedGroups = await showDialog<List<PrinterGroupModel>>(
      context: context,
      builder: (_) => _EditPrinterGroupsDialog(printer: printer),
    );
    if (selectedGroups == null || !mounted) return;

    final res = await PrinterService.instance.updatePrinterGroups(
      printer.id,
      selectedGroups,
    );
    if (!mounted) return;
    await _loadPrinters();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.success
              ? 'Printer Groups updated for ${printer.printerName}.'
              : (res.error ?? 'Failed to update Printer Groups.'),
        ),
        backgroundColor: res.success ? AppConstants.posGreen : AppConstants.posRed,
      ),
    );
  }

  Future<void> _handleSyncPrinters() async {
    setState(() => _isSyncingPrinters = true);
    try {
      final res = await PrinterService.instance.syncLanPrintersWithServer();
      if (res.success) {
        await _loadPrinters();
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('LAN printer settings synchronized successfully.'),
            backgroundColor: AppConstants.posGreenDark,
            duration: Duration(seconds: 2),
          ),
        );
      } else {
        ApiErrorToaster.show(context);
      }
    } catch (_) {
      if (!mounted) return;
      ApiErrorToaster.show(context);
    } finally {
      if (mounted) {
        setState(() => _isSyncingPrinters = false);
      }
    }
  }

  Future<void> _handleDelete(int id) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Delete this printer?',
            style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 16).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('Cancel',
                style: GoogleFonts.inter(color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(backgroundColor: AppConstants.posRed),
            child: Text('Delete',
                style: GoogleFonts.inter(
                    color: Colors.white, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    await PrinterService.instance.delete(id);
    if (!mounted) return;
    if (_editingPrinter?.id == id) {
      setState(() {
        _editingPrinter = null;
        _isAdding = false;
      });
    }
    await _loadPrinters();
  }

  Future<void> _handleTestPrint(
    int id, {
    PrintDocument document = PrintDocument.receipt,
  }) async {
    setState(() => _testStatus[id] = 'testing');
    final result =
        await PrinterService.instance.testPrint(id, document: document);
    if (!mounted) return;
    setState(() => _testStatus[id] = result.success ? 'ok' : result.error);
    Future.delayed(const Duration(seconds: 5), () {
      if (!mounted) return;
      setState(() => _testStatus[id] = null);
    });
  }

  void _handleSaved() {
    setState(() {
      _isAdding = false;
      _editingPrinter = null;
    });
    _loadPrinters();
  }

  @override
  Widget build(BuildContext context) {
    if (_isAdding || _editingPrinter != null) {
      return _buildAddEditScreen();
    }
    return Container(
      color: AppConstants.posBackground,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: _buildListColumn(),
      ),
    );
  }

  Widget _buildAddEditScreen() {
    final isEdit = _editingPrinter != null;
    return Container(
      color: AppConstants.posBackground,
      width: double.infinity,
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top navigation bar (full width)
            Row(
              children: [
                InkWell(
                  onTap: () => setState(() {
                    _isAdding = false;
                    _editingPrinter = null;
                  }),
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppConstants.posBorderMedium),
                    ),
                    child: const Icon(
                      Icons.arrow_back_rounded,
                      size: 20,
                      color: AppConstants.posGreenDark,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: AppConstants.posGreenLight,
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: AppConstants.posGreenBorder),
                  ),
                  child: Icon(
                    isEdit ? Icons.edit_rounded : Icons.print_rounded,
                    size: 21,
                    color: AppConstants.posGreen,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        isEdit ? 'Edit Printer' : 'Add Printer',
                        style: GoogleFonts.inter(
                          fontSize: 21,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Text(
                        isEdit
                            ? 'Update hardware parameters, receipt branding, and printer group routing.'
                            : 'Configure a new USB or LAN printer and assign a Printer Group for item routing.',
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),

            // Full-width Left & Right Split Form
            PrinterFormPanel(
              key: ValueKey(_editingPrinter?.id ?? 'create'),
              initialPrinter: _editingPrinter,
              businessNameDefault: _businessNameDefault,
              onCancel: () => setState(() {
                _isAdding = false;
                _editingPrinter = null;
              }),
              onSaved: _handleSaved,
            ),

            const SizedBox(height: 16),
            _buildProTipCard(),
          ],
        ),
      ),
    );
  }

  Widget _buildListColumn() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (widget.onMenuToggle != null)
              IconButton(
                onPressed: widget.onMenuToggle,
                icon: const Icon(Icons.menu_rounded,
                    color: AppConstants.posTextDark),
              ),
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: AppConstants.posGreen,
                borderRadius: BorderRadius.circular(11),
              ),
              child: const Icon(
                Icons.print_rounded,
                size: 22,
                color: Colors.white,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Printers',
                      style: GoogleFonts.inter(
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                  Text('Manage your active printing hardware.',
                      style: GoogleFonts.inter(
                          fontSize: 13, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                ],
              ),
            ),
            ElevatedButton.icon(
              onPressed: () => setState(() {
                _isAdding = true;
                _editingPrinter = null;
              }),
              icon: const Icon(Icons.add_rounded, size: 18),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppConstants.posGreen,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              ),
              label: Text('Add printer',
                  style: GoogleFonts.inter(
                      fontSize: 13.5, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
            ),
          ],
        ),
        const SizedBox(height: 20),

        if (!_loading) ...[
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth >= 780) {
                return IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: 38, child: _buildInbuiltPrintCard()),
                      const SizedBox(width: 16),
                      Expanded(flex: 62, child: _buildCoverageCard()),
                    ],
                  ),
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildInbuiltPrintCard(),
                  const SizedBox(height: 14),
                  _buildCoverageCard(),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
        ],

        if (_usesDirectUsb && _detectedUsb.isNotEmpty) ...[
          _buildDetectedUsbCard(),
          const SizedBox(height: 16),
        ],

        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 48),
            child: Center(
                child: CircularProgressIndicator(color: AppConstants.posGreen)),
          )
        else if (_printers.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: AppConstants.posBorderMedium),
            ),
            child: Text(
              _usesDirectUsb
                  ? 'No printers set up yet. Add a USB printer (auto-detected once it is '
                      'connected to this device) or a LAN printer (manual IP + port) to '
                      'start printing receipts automatically.'
                  : 'No printers set up yet. Add a USB printer (auto-detected from Windows) or a '
                      'LAN printer (manual IP + port) to start printing receipts automatically.',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                  fontSize: 13, color: AppConstants.posTextMedium, height: 1.5).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          )
        else
          _buildPrintersGrid(),

        const SizedBox(height: 16),
        _buildHelpCard(),
      ],
    );
  }

  Widget _buildPrintersGrid() {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 780) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < _printers.length; i++) ...[
                if (i > 0) const SizedBox(height: 14),
                _buildPrinterRow(_printers[i]),
              ],
            ],
          );
        }

        final rows = <Widget>[];
        for (var i = 0; i < _printers.length; i += 2) {
          if (i > 0) rows.add(const SizedBox(height: 14));
          final left = _printers[i];
          final right = (i + 1 < _printers.length) ? _printers[i + 1] : null;
          rows.add(
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _buildPrinterRow(left)),
                  const SizedBox(width: 14),
                  Expanded(
                    child: right != null
                        ? _buildPrinterRow(right)
                        : const SizedBox.shrink(),
                  ),
                ],
              ),
            ),
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: rows,
        );
      },
    );
  }

  // ── INBUILT PRINT TESTING ───────────────────────────────────

  Widget _buildInbuiltPrintCard() {
    final isReady = _inbuiltInfo.isReady;
    final statusLabel = _inbuiltLoading
        ? 'Detecting Printer…'
        : (isReady ? 'Printer Detected' : 'No Inbuilt Printer');

    return Container(
      key: const Key('inbuilt_print_testing_card'),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isReady ? AppConstants.posGreen : AppConstants.posGreenBorder,
          width: 1.4,
        ),
      ),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppConstants.posGreenLight,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(
                  Icons.print_rounded,
                  size: 19,
                  color: AppConstants.posGreen,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Inbuilt Print Testing',
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      "Control and test the device's inbuilt printer.",
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        color: AppConstants.posTextMedium,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: isReady
                  ? const Color(0xFFEDF8EF)
                  : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: isReady
                    ? AppConstants.posGreenBorder
                    : AppConstants.posBorder,
              ),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Order Receipt',
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                Switch(
                  key: const Key('inbuilt_order_receipt_switch'),
                  value: _inbuiltOrderReceiptEnabled,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  thumbColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.disabled)) {
                      return Colors.white.withValues(alpha: 0.9);
                    }
                    return Colors.white;
                  }),
                  trackColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.disabled)) {
                      return const Color(0xFFE2E8F0);
                    }
                    if (states.contains(WidgetState.selected)) {
                      return AppConstants.posGreen;
                    }
                    return const Color(0xFFCBD5E1);
                  }),
                  trackOutlineColor:
                      const WidgetStatePropertyAll(Colors.transparent),
                  onChanged:
                      isReady ? _handleToggleInbuiltOrderReceipt : null,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Column(
            children: [
              Center(
                child: Tooltip(
                  message: isReady
                      ? 'Tap to send test print to ${_inbuiltInfo.displayName}'
                      : 'Tap to re-scan for built-in thermal printer',
                  child: InkWell(
                    key: const Key('inbuilt_printer_status_pill'),
                    onTap: _inbuiltLoading
                        ? null
                        : (isReady
                            ? _handleTestInbuiltPrinter
                            : _loadInbuiltPrinter),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 9),
                      decoration: BoxDecoration(
                        color: isReady
                            ? AppConstants.posGreenLight
                            : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: isReady
                              ? AppConstants.posGreenBorder
                              : AppConstants.posBorderMedium,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.04),
                            blurRadius: 6,
                            offset: const Offset(0, 2),
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isReady
                                ? Icons.check_circle_rounded
                                : Icons.print_disabled_rounded,
                            size: 17,
                            color: isReady
                                ? AppConstants.posGreen
                                : AppConstants.posTextLight,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            statusLabel,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: isReady
                                  ? AppConstants.posTextDark
                                  : AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              if (_inbuiltTestStatus != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    _inbuiltTestStatus == 'testing'
                        ? 'Sending test print…'
                        : _inbuiltTestStatus == 'ok'
                            ? 'Test print sent to ${_inbuiltInfo.displayName}.'
                            : _inbuiltTestStatus!,
                    textAlign: TextAlign.center,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: _inbuiltTestStatus == 'ok'
                          ? AppConstants.posGreen
                          : _inbuiltTestStatus == 'testing'
                              ? AppConstants.posTextMedium
                              : AppConstants.posRed,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  // ── RECEIPT COVERAGE ────────────────────────────────────────

  Widget _buildCoverageCard() {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppConstants.posBorderMedium),
      ),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppConstants.posGreenLight,
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.description_rounded,
                    size: 18, color: AppConstants.posGreen),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Receipt Coverage',
                        style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                    Text(
                      'Each printer below carries its own set of switches. Any '
                      'number of printers can take a receipt, or none.',
                      style: GoogleFonts.inter(
                          fontSize: 11.5, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Tooltip(
                message: 'Sync LAN printer settings',
                child: InkWell(
                  onTap: _isSyncingPrinters ? null : _handleSyncPrinters,
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppConstants.posBorderMedium),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_isSyncingPrinters)
                          const SizedBox(
                            width: 13,
                            height: 13,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppConstants.posGreen,
                            ),
                          )
                        else
                          const Icon(Icons.sync_rounded,
                              size: 15, color: AppConstants.posGreen),
                        const SizedBox(width: 5),
                        Text(
                          _isSyncingPrinters ? 'Syncing...' : 'Sync',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          for (final role in ReceiptRole.values) ...[
            if (role != ReceiptRole.values.first) const SizedBox(height: 9),
            _buildCoverageRow(role),
          ],
          if (_printers.any((p) => p.isUsbLabelPrinterMode)) ...[
            const SizedBox(height: 9),
            _buildUsbLabelCoverageRow(),
          ],
        ],
      ),
    );
  }

  Widget _buildUsbLabelCoverageRow() {
    final activeLabels = _printers
        .where((p) => p.isEnabled && p.isUsbLabelPrinterMode)
        .toList();
    final hasCoverage = activeLabels.isNotEmpty;
    final detail = hasCoverage
        ? activeLabels.map((p) {
            final sz = p.resolvedLabelSize;
            return '${p.printerName} (${sz.name} ${sz.widthMm}×${sz.heightMm} mm)';
          }).join(', ')
        : 'USB Label Printer is inactive.';
    final tint = hasCoverage ? AppConstants.posGreen : AppConstants.posRed;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: hasCoverage
            ? const Color(0xFFF6FBF7)
            : AppConstants.posRedLight.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: hasCoverage
              ? const Color(0xFFE3F2E5)
              : AppConstants.posRed.withValues(alpha: 0.22),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(
            hasCoverage
                ? Icons.label_outline_rounded
                : Icons.error_outline_rounded,
            size: 17,
            color: tint,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Product Labels  →  ',
                    style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                Text(detail,
                    style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: tint).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCoverageRow(ReceiptRole role) {
    final active =
        _printers.where((p) => p.printsNow(role)).toList();
    final configuredButOff =
        _printers.where((p) => p.prints(role) && !p.isEnabled).toList();
    final inbuiltCoversRole = role == ReceiptRole.orderReceipt &&
        _inbuiltInfo.isReady &&
        _inbuiltOrderReceiptEnabled;

    final status = _testStatus[_roleStatusKey(role)];

    final bool hasCoverage = active.isNotEmpty || inbuiltCoversRole;
    final String detail;
    final Color tint;
    if (hasCoverage) {
      final names = <String>[
        ...active.map((p) => p.printerName),
        if (inbuiltCoversRole) _inbuiltInfo.displayName,
      ];
      detail = names.join(', ');
      tint = AppConstants.posGreen;
    } else if (configuredButOff.isNotEmpty) {
      detail =
          'Nothing — ${configuredButOff.map((p) => p.printerName).join(', ')} '
          '${configuredButOff.length == 1 ? 'is' : 'are'} inactive.';
      tint = AppConstants.posRed;
    } else {
      detail = 'Nothing — no printer is set to print this.';
      tint = AppConstants.posRed;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: hasCoverage
            ? const Color(0xFFF6FBF7)
            : AppConstants.posRedLight.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: hasCoverage
              ? const Color(0xFFE3F2E5)
              : AppConstants.posRed.withValues(alpha: 0.22),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Icon(
            hasCoverage
                ? Icons.check_circle_rounded
                : Icons.error_outline_rounded,
            size: 17,
            color: tint,
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text('${role.label}  →  ',
                        style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                    Text(detail,
                        style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: tint).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                  ],
                ),
                if (status != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      status == 'testing'
                          ? 'Sending test print…'
                          : status == 'ok'
                              ? 'Test print sent.'
                              : status,
                      style: GoogleFonts.inter(
                          fontSize: 11,
                          color: status == 'ok'
                              ? AppConstants.posGreen
                              : status == 'testing'
                                  ? AppConstants.posTextMedium
                                  : AppConstants.posRed).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
              ],
            ),
          ),
          if (hasCoverage) ...[
            const SizedBox(width: 8),
            _smallButton('Test', () => _handleTestRole(role)),
          ],
        ],
      ),
    );
  }

  /// One printer card matching the grid layout: identity header + DEFAULT/menu,
  /// four switches, summary text, and action buttons.
  Widget _buildPrinterRow(PrinterSettings printer) {
    final status = _testStatus[printer.id];
    final isLan = printer.connectionType == 'lan';
    final isWifi = printer.connectionType == 'wifi';
    final isBt = printer.connectionType == 'bluetooth';
    final badgeBg = isLan
        ? AppConstants.posGreenLight
        : isWifi
            ? const Color(0xFFE0F2FE)
            : isBt
                ? const Color(0xFFEDE9FE)
                : const Color(0xFFEEF2FF);
    final badgeFg = isLan
        ? AppConstants.posGreen
        : isWifi
            ? const Color(0xFF0369A1)
            : isBt
                ? const Color(0xFF6D28D9)
                : const Color(0xFF4F46E5);

    return Opacity(
      opacity: printer.isEnabled ? 1 : 0.65,
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: printer.isDefault
                ? AppConstants.posGreen
                : AppConstants.posBorderMedium,
            width: printer.isDefault ? 1.4 : 1.0,
          ),
        ),
        padding: const EdgeInsets.fromLTRB(16, 15, 16, 15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // ── TOP IDENTITY ROW ──
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: printer.isEnabled
                        ? AppConstants.posGreenLight
                        : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(Icons.print_rounded,
                      size: 21,
                      color: printer.isEnabled
                          ? AppConstants.posGreen
                          : AppConstants.posTextLight),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 7,
                        runSpacing: 4,
                        children: [
                          Text(printer.printerName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w800,
                                  color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                          _chip(printer.connectionType.toUpperCase(),
                              badgeBg, badgeFg),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Wrap(
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          Text(
                            (isLan || isWifi)
                                ? '${printer.ipAddress}:${printer.port}'
                                : isBt
                                    ? (printer.bluetoothAddress?.isNotEmpty == true
                                        ? printer.bluetoothAddress!
                                        : 'Bluetooth')
                                    : (_usesDirectUsb
                                        ? (printer.usbDeviceKey ?? 'USB')
                                        : 'USB / OS-installed'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.robotoMono(
                                fontSize: 11.5,
                                color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil']),
                          ),
                          _chip(
                            printer.isUsbLabelPrinterMode
                                ? '${printer.resolvedLabelSize.widthMm}×${printer.resolvedLabelSize.heightMm}MM LABEL'
                                : (printer.paperSize == PaperSize.mm58
                                    ? '58MM'
                                    : '80MM'),
                            printer.isUsbLabelPrinterMode
                                ? const Color(0xFFFEF3C7)
                                : const Color(0xFFF1F5F9),
                            printer.isUsbLabelPrinterMode
                                ? const Color(0xFFB45309)
                                : AppConstants.posTextMedium,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (printer.isDefault)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFFDCFCE7),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Text(
                          'DEFAULT',
                          style: GoogleFonts.inter(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posGreenDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    PopupMenuButton<String>(
                      icon: const Icon(Icons.more_vert_rounded,
                          size: 19, color: AppConstants.posTextMedium),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 160),
                      color: Colors.white,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                      onSelected: (value) {
                        if (value == 'default') {
                          _handleSetDefault(printer.id);
                        } else if (value == 'groups') {
                          _handleEditPrinterGroups(printer);
                        } else if (value == 'edit') {
                          setState(() {
                            _isAdding = false;
                            _editingPrinter = printer;
                          });
                        } else if (value == 'delete') {
                          _handleDelete(printer.id);
                        }
                      },
                      itemBuilder: (_) => [
                        if (!printer.isUsbLabelPrinterMode && !printer.isDefault)
                          const PopupMenuItem(
                            value: 'default',
                            child: Text('Make default'),
                          ),
                        if (!printer.isUsbLabelPrinterMode)
                          const PopupMenuItem(
                            value: 'groups',
                            child: Text('Edit Printer Group'),
                          ),
                        if (!printer.isUsbLabelPrinterMode)
                          const PopupMenuItem(
                            value: 'edit',
                            child: Text('Edit'),
                          ),
                        const PopupMenuItem(
                          value: 'delete',
                          child: Text('Delete',
                              style: TextStyle(color: AppConstants.posRed)),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),

            if (status != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  status == 'testing'
                      ? 'Sending test print…'
                      : status == 'ok'
                          ? 'Test print sent.'
                          : status,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                      fontSize: 11,
                      color: status == 'ok'
                          ? AppConstants.posGreen
                          : status == 'testing'
                              ? AppConstants.posTextMedium
                              : AppConstants.posRed).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),

            // ── FOUR TOGGLE SWITCHES ──
            Padding(
              padding: const EdgeInsets.only(top: 14),
              child: Wrap(
                alignment: WrapAlignment.spaceEvenly,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  _rowSwitch(
                    value: printer.isEnabled,
                    onChanged: (v) => _handleToggleEnabled(printer.id, v),
                    onLabel: 'ACTIVE',
                    offLabel: 'INACTIVE',
                    onColor: AppConstants.posGreen,
                  ),
                  for (final role in ReceiptRole.values)
                    _rowSwitch(
                      value: printer.isUsbLabelPrinterMode
                          ? false
                          : printer.prints(role),
                      onChanged: printer.isUsbLabelPrinterMode
                          ? null
                          : (v) => _handleToggleRole(printer.id, role, v),
                      onLabel: role == ReceiptRole.orderReceipt
                          ? 'ORDER ON'
                          : 'KITCHEN ON',
                      offLabel: role == ReceiptRole.orderReceipt
                          ? 'ORDER OFF'
                          : 'KITCHEN OFF',
                      onColor: role == ReceiptRole.orderReceipt
                          ? AppConstants.posGreen
                          : const Color(0xFFF59E0B),
                    ),
                  _rowSwitch(
                    value: printer.isUsbLabelPrinterMode
                        ? false
                        : printer.printReports,
                    onChanged: printer.isUsbLabelPrinterMode
                        ? null
                        : (v) => _handleTogglePrintReports(printer.id, v),
                    onLabel: 'REPORTS ON',
                    offLabel: 'REPORTS OFF',
                    onColor: const Color(0xFF4F46E5),
                  ),
                ],
              ),
            ),

            // ── USB-ONLY LABEL PRINTER OPTION ──
            if (printer.isUsb) _buildUsbLabelModeControl(printer),

            // ── SUMMARY LINE & GROUPS ──
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Column(
                children: [
                  _printerSummary(printer),
                  if (!printer.isUsbLabelPrinterMode &&
                      printer.effectivePrinterGroups.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 6,
                      runSpacing: 4,
                      children: [
                        for (final g in printer.effectivePrinterGroups)
                          _chip(
                            'GROUP: ${(g.name.isNotEmpty ? g.name : 'GROUP #${g.id}').toUpperCase()} (${g.assignmentType.toUpperCase()})',
                            const Color(0xFFEFF6FF),
                            const Color(0xFF2563EB),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),

            // ── BOTTOM ACTION BUTTONS & LABEL SIZE CONFIG ──
            if (printer.isUsbLabelPrinterMode) ...[
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: _buildUsbLabelSizeRadioSelector(
                  selectedKey: printer.resolvedLabelSize.key,
                  keyPrefix: 'usb_label_size_radio_${printer.id}',
                  onSelected: (sizeKey) =>
                      _handleChangeUsbLabelSize(printer.id, sizeKey),
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 8,
                  children: [
                    _smallButton(
                      'Test label',
                      () => _handleTestLabelPrint(printer.id),
                      icon: Icons.label_outline_rounded,
                    ),
                    if (printer.isEnabled)
                      _smallButton(
                        'Add Logo',
                        () => _handleOpenAddLogoDialog(printer),
                        icon: Icons.add_photo_alternate_outlined,
                        buttonKey: Key('usb_add_logo_button_${printer.id}'),
                      ),
                    _smallButton('Delete', () => _handleDelete(printer.id),
                        danger: true, icon: Icons.delete_outline_rounded),
                  ],
                ),
              ),
            ] else
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Wrap(
                  alignment: WrapAlignment.center,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 8,
                  children: [
                    _smallButton('Test print', () => _handleTestPrint(printer.id),
                        icon: Icons.print_outlined),
                    if (printer.kitchenReceiptEnabled)
                      _smallButton(
                        'Test kitchen',
                        () => _handleTestPrint(printer.id,
                            document: PrintDocument.kitchenTicket),
                        icon: Icons.restaurant_rounded,
                      ),
                    _smallButton(
                      'Edit Printer Group',
                      () => _handleEditPrinterGroups(printer),
                      icon: Icons.group_outlined,
                    ),
                    _smallButton(
                      'Edit',
                      () => setState(() {
                        _isAdding = false;
                        _editingPrinter = printer;
                      }),
                      icon: Icons.edit_outlined,
                    ),
                    _smallButton('Delete', () => _handleDelete(printer.id),
                        danger: true, icon: Icons.delete_outline_rounded),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// USB-only toggle controlling regular Receipt Printer (ON) vs
  /// Label Printer (OFF). Never rendered for LAN printers.
  Widget _buildUsbLabelModeControl(PrinterSettings printer) {
    final isRegularMode = printer.labelPrinterToggle;
    final size = printer.resolvedLabelSize;
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: isRegularMode
            ? const Color(0xFFF8FAFC)
            : const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isRegularMode
              ? AppConstants.posBorderMedium
              : const Color(0xFFFCD34D),
        ),
      ),
      child: Row(
        children: [
          Icon(
            Icons.label_outline_rounded,
            size: 16,
            color: isRegularMode
                ? AppConstants.posGreen
                : const Color(0xFFB45309),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Text(
                      'Label Printer',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(width: 6),
                    _chip(
                      isRegularMode ? 'ON' : 'OFF',
                      isRegularMode
                          ? AppConstants.posGreenLight
                          : const Color(0xFFFEF3C7),
                      isRegularMode
                          ? AppConstants.posGreenDark
                          : const Color(0xFFB45309),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  isRegularMode
                      ? 'Regular receipt printer (Order & Kitchen Receipts)'
                      : 'Label Printer active — ${size.name} (${size.dimensionsLabel}) labels only',
                  style: GoogleFonts.inter(
                    fontSize: 10.5,
                    color: isRegularMode
                        ? AppConstants.posTextMedium
                        : const Color(0xFF92400E),
                    fontWeight:
                        isRegularMode ? FontWeight.w500 : FontWeight.w600,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
          Switch(
            key: Key('usb_label_printer_switch_${printer.id}'),
            value: isRegularMode,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            thumbColor: const WidgetStatePropertyAll(Colors.white),
            trackColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.selected)) {
                return AppConstants.posGreen;
              }
              return const Color(0xFFCBD5E1);
            }),
            trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
            onChanged: (v) => _handleToggleUsbLabelPrinter(printer.id, v),
          ),
        ],
      ),
    );
  }

  Widget _buildUsbLabelSizeRadioSelector({
    required String selectedKey,
    required String keyPrefix,
    required ValueChanged<String> onSelected,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFFCD34D)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Select Label Size (Width × Height)',
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: const Color(0xFF92400E),
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 8),
          RadioGroup<String>(
            groupValue: selectedKey,
            onChanged: (val) {
              if (val != null) onSelected(val);
            },
            child: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final preset in UsbLabelSize.presets)
                  InkWell(
                    key: Key('${keyPrefix}_${preset.key}'),
                    onTap: () => onSelected(preset.key),
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 6),
                      decoration: BoxDecoration(
                        color: selectedKey == preset.key
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.7),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: selectedKey == preset.key
                              ? const Color(0xFFB45309)
                              : const Color(0xFFFDE68A),
                          width: selectedKey == preset.key ? 1.5 : 1.0,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Radio<String>(
                            value: preset.key,
                            materialTapTargetSize:
                                MaterialTapTargetSize.shrinkWrap,
                            visualDensity: VisualDensity.compact,
                            fillColor: WidgetStateProperty.resolveWith((s) =>
                                s.contains(WidgetState.selected)
                                    ? const Color(0xFFB45309)
                                    : AppConstants.posTextMedium),
                          ),
                          const SizedBox(width: 2),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                preset.name,
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: AppConstants.posTextDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                              Text(
                                'W: ${preset.widthMm}mm · H: ${preset.heightMm}mm',
                                style: GoogleFonts.inter(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w600,
                                  color: const Color(0xFF92400E),
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// What this printer will actually produce, in one line.
  Widget _printerSummary(PrinterSettings printer) {
    if (!printer.isEnabled) {
      return Text(
        'Inactive — nothing prints on this machine.',
        textAlign: TextAlign.center,
        style: GoogleFonts.inter(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: AppConstants.posTextLight,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      );
    }

    if (printer.isUsbLabelPrinterMode) {
      final sz = printer.resolvedLabelSize;
      return Text(
        'Prints: Product Labels Only (${sz.name} · ${sz.dimensionsLabel})',
        textAlign: TextAlign.center,
        style: GoogleFonts.inter(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          color: const Color(0xFFB45309),
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      );
    }

    final roles = ReceiptRole.values.where(printer.prints).toList();
    final List<String> roleLabels = roles.map((r) => r.label).toList();
    if (printer.printReports) {
      roleLabels.add('Reports');
    }

    final String text;
    final Color tint;
    if (roleLabels.isEmpty) {
      text = 'Set up, but printing nothing.';
      tint = AppConstants.posTextLight;
    } else {
      final roleText = roleLabels.join(' · ');
      final groups = printer.effectivePrinterGroups;
      final String groupText;
      if (groups.length > 1) {
        final names = groups
            .map((g) => g.name.isNotEmpty ? g.name : 'Group #${g.id}')
            .join(', ');
        groupText = ' · Routing: $names (${groups.length} groups)';
      } else if (groups.length == 1 && printer.hasItemFilter) {
        final g = groups.first;
        groupText =
            ' · Routing: ${g.name} (${g.assignmentType == 'Category' ? '${g.categoryIds.length} categories' : '${g.productIds.length} products'})';
      } else {
        groupText = ' · All products';
      }
      text = 'Prints: $roleText$groupText';
      tint = AppConstants.posGreen;
    }

    return Text(
      text,
      textAlign: TextAlign.center,
      style: GoogleFonts.inter(
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: tint,
      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
    );
  }

  /// A switch with its state spelled out beneath it.
  ///
  /// The label is not decoration: two adjacent switches with no words are a
  /// guessing game, and getting the kitchen one wrong is silent — the paper
  /// simply never appears. A null [onChanged] renders it inert and grey.
  Widget _rowSwitch({
    required bool value,
    required ValueChanged<bool>? onChanged,
    required String onLabel,
    required String offLabel,
    required Color onColor,
  }) {
    final live = onChanged != null;
    return SizedBox(
      width: 76,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Switch(
            value: value,
            materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            thumbColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.disabled)) {
                return Colors.white.withValues(alpha: 0.85);
              }
              return Colors.white;
            }),
            trackColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.disabled)) {
                return const Color(0xFFE2E8F0);
              }
              if (states.contains(WidgetState.selected)) {
                return onColor;
              }
              return const Color(0xFFCBD5E1);
            }),
            trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
            onChanged: onChanged,
          ),
          Text(
            value ? onLabel : offLabel,
            textAlign: TextAlign.center,
            style: GoogleFonts.inter(
              fontSize: 9,
              fontWeight: FontWeight.w800,
              letterSpacing: 0.4,
              color: !live
                  ? AppConstants.posTextLight
                  : value
                      ? onColor
                      : AppConstants.posTextLight,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ],
      ),
    );
  }

  /// Live strip of USB printers on the bus right now.
  ///
  /// The form's dropdown already lists these, but only once it is open on the
  /// USB tab — an operator who has just plugged a printer in wants to see the
  /// app notice it without having to go looking. Each one says whether it is
  /// already set up, so the strip answers "is it detected?" and "do I need to
  /// add it?" in one glance.
  Widget _buildDetectedUsbCard() {
    // Matched on the platform address, not the display name: two printers of
    // the same model report the same product string.
    final configured = _printers
        .where((p) => p.connectionType == 'usb')
        .map((p) => (p.usbDeviceKey ?? p.printerName).toLowerCase())
        .toSet();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: AppConstants.posGreenLight,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppConstants.posGreenBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.usb_rounded,
                  size: 17, color: AppConstants.posGreenDark),
              const SizedBox(width: 8),
              Text(
                  'Detected on USB (${_detectedUsb.length})',
                  style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: AppConstants.posGreenDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
            ],
          ),
          const SizedBox(height: 8),
          for (final device in _detectedUsb)
            Padding(
              padding: const EdgeInsets.only(left: 25, bottom: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(device.displayName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                            fontSize: 12.5,
                            color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                  ),
                  const SizedBox(width: 8),
                  Text(
                      configured.contains(device.name.toLowerCase())
                          ? 'Added'
                          : 'Not added yet',
                      style: GoogleFonts.inter(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: configured.contains(device.name.toLowerCase())
                              ? AppConstants.posGreenDark
                              : AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.only(left: 25, top: 4),
            child: Text(
                'Use Add printer → USB to set one up. Detection refreshes on its own '
                'when a printer is plugged in or removed.',
                style: GoogleFonts.inter(
                    fontSize: 11, color: AppConstants.posTextMedium, height: 1.4).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
          ),
        ],
      ),
    );
  }

  Widget _chip(String label, Color bg, Color fg) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration:
            BoxDecoration(color: bg, borderRadius: BorderRadius.circular(20)),
        child: Text(label,
            style: GoogleFonts.inter(
                fontSize: 9, fontWeight: FontWeight.w800, color: fg).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
      );

  Widget _smallButton(String label, VoidCallback onTap,
          {bool danger = false, IconData? icon, Key? buttonKey}) =>
      InkWell(
        key: buttonKey,
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: danger ? AppConstants.posRedLight : Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: danger
                  ? AppConstants.posRed.withValues(alpha: 0.25)
                  : AppConstants.posBorderMedium,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(
                  icon,
                  size: 13.5,
                  color: danger ? AppConstants.posRed : AppConstants.posTextDark,
                ),
                const SizedBox(width: 5),
              ],
              Text(label,
                  style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: danger
                          ? AppConstants.posRed
                          : AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
            ],
          ),
        ),
      );

  Widget _buildHelpCard() => Container(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
              color: AppConstants.posBorderMedium,
              style: BorderStyle.solid,
              width: 1),
        ),
        child: Column(
          children: [
            const Icon(Icons.point_of_sale_rounded,
                size: 34, color: AppConstants.posTextLight),
            const SizedBox(height: 8),
            Text('Need to connect a printer?',
                style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
            const SizedBox(height: 4),
            SizedBox(
              width: 300,
              child: Text(
                'USB and LAN printers are supported. Ensure they are on the same subnet as your terminal.',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                    fontSize: 11.5,
                    color: AppConstants.posTextMedium,
                    height: 1.5).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ],
        ),
      );

  Widget _buildProTipCard() => Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: AppConstants.posBorder),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Icon(Icons.lightbulb_outline_rounded,
                size: 18, color: AppConstants.posGreen),
            const SizedBox(width: 10),
            Expanded(
              child: RichText(
                text: TextSpan(
                  style: GoogleFonts.inter(
                      fontSize: 12.5,
                      color: AppConstants.posTextMedium,
                      height: 1.5).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  children: [
                    TextSpan(
                        text: 'Pro Tip: ',
                        style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                    const TextSpan(text: 'Always perform a '),
                    TextSpan(
                        text: 'Test Print',
                        style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                            color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
                    const TextSpan(
                        text:
                            ' after adding a new device to ensure formatting and paper sizes are synchronized.'),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
}

// ══════════════════════════════════════════════════════
//  PRINTER FORM PANEL  (port of PrinterFormModal.jsx)
// ══════════════════════════════════════════════════════

const List<Map<String, String>> _paperSizes = [
  {'value': PaperSize.mm80, 'label': '80mm roll'},
  {'value': PaperSize.mm58, 'label': '58mm roll'},
];

class PrinterFormPanel extends StatefulWidget {
  final PrinterSettings? initialPrinter;
  final String? businessNameDefault;
  final VoidCallback onCancel;
  final VoidCallback onSaved;

  const PrinterFormPanel({
    super.key,
    this.initialPrinter,
    this.businessNameDefault,
    required this.onCancel,
    required this.onSaved,
  });

  @override
  State<PrinterFormPanel> createState() => _PrinterFormPanelState();
}

class _PrinterFormPanelState extends State<PrinterFormPanel> {
  late String _connectionType;
  late TextEditingController _businessName;
  late TextEditingController _printerName;

  /// Platform address of the selected USB printer — the spooler name on
  /// Windows, `usb:<vendor>:<product>` on Android. Held apart from
  /// [_printerName] so the list can show something a person would recognise.
  String? _usbDeviceKey;
  late TextEditingController _bluetoothAddress;
  List<AndroidBluetoothPrinter> _bluetoothDevices = [];
  bool _loadingBluetooth = false;
  String? _bluetoothNotice;
  late TextEditingController _ipAddress;
  late TextEditingController _port;
  late String _paperSize;
  bool _printReports = false;
  bool _labelPrinterToggle = true;
  String _labelSizeKey = UsbLabelSize.standard.key;
  int _labelWidthMm = UsbLabelSize.standard.widthMm;
  int _labelHeightMm = UsbLabelSize.standard.heightMm;

  /// The value to save — either null (no logo), an absolute path (newly
  /// picked file, copied on save) or a filename already in the app dir.
  String? _storeLogo;

  late TextEditingController _addrLine1;
  late TextEditingController _addrLine2;
  late TextEditingController _addrLine3;
  late TextEditingController _addrLine4;
  late TextEditingController _phoneNumber;

  /// Raw bytes used only for the image preview shown in this form.
  Uint8List? _logoPreview;

  List<SystemPrinter> _systemPrinters = [];
  List<PrinterGroupModel> _printerGroups = [];
  Set<int> _selectedPrinterGroupIds = {};
  bool _loadingGroups = false;
  String _error = '';
  bool _submitting = false;

  /// Re-enumerates the bus whenever a cable moves, on platforms that have one
  /// to watch. Without it a printer plugged in after this panel opened would
  /// stay invisible until the screen was left and reopened.
  StreamSubscription<String>? _usbWatch;

  bool get _isEdit => widget.initialPrinter != null;

  @override
  void initState() {
    super.initState();
    final p = widget.initialPrinter;

    _connectionType = p?.connectionType ?? 'usb';
    _businessName = TextEditingController(
        text: p?.businessName.isNotEmpty == true
            ? p!.businessName
            : (widget.businessNameDefault ?? ''));
    _printerName = TextEditingController(text: p?.printerName ?? '');
    // Printers saved before the split addressed the device by its name.
    _usbDeviceKey = p?.usbDeviceKey ?? (p?.connectionType == 'usb' ? p?.printerName : null);
    _bluetoothAddress = TextEditingController(text: p?.bluetoothAddress ?? '');
    _ipAddress = TextEditingController(text: p?.ipAddress ?? '');
    _port = TextEditingController(
        text: p?.port != null ? p!.port.toString() : '9100');
    _paperSize = p?.paperSize ?? PaperSize.mm80;
    _printReports = p?.printReports ?? false;
    _labelPrinterToggle =
        (p != null && p.isUsb) ? p.labelPrinterToggle : true;
    final initialLabelSize = (p != null && p.isUsb)
        ? p.resolvedLabelSize
        : UsbLabelSize.standard;
    _labelSizeKey = initialLabelSize.key;
    _labelWidthMm = initialLabelSize.widthMm;
    _labelHeightMm = initialLabelSize.heightMm;
    _storeLogo = p?.storeLogoPath;
    _addrLine1 = TextEditingController(text: p?.addrLine1 ?? '');
    _addrLine2 = TextEditingController(text: p?.addrLine2 ?? '');
    _addrLine3 = TextEditingController(text: p?.addrLine3 ?? '');
    _addrLine4 = TextEditingController(text: p?.addrLine4 ?? '');
    _phoneNumber = TextEditingController(text: p?.phoneNumber ?? '');
    _selectedPrinterGroupIds = p?.effectivePrinterGroupIds.toSet() ?? {};

    // On edit mode: load the existing logo as a preview
    if (p?.storeLogoPath != null) {
      PrinterService.instance.readLogoBytes(p!.storeLogoPath).then((bytes) {
        if (!mounted || bytes == null) return;
        setState(() => _logoPreview = bytes);
      });
    }

    _loadSystemPrinters();
    if (_connectionType == 'bluetooth') {
      _loadBluetoothPrinters();
    }
    _loadPrinterGroups();

    if (_usesDirectUsb) {
      _usbWatch = androidUsbHotplug().listen((_) => _loadSystemPrinters());
    }
  }

  Future<void> _loadPrinterGroups() async {
    setState(() => _loadingGroups = true);
    try {
      final groups = await PrinterService.instance.fetchPrinterGroups(forceRefresh: true);
      if (!mounted) return;
      setState(() {
        _printerGroups = groups;
        _loadingGroups = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingGroups = false);
    }
  }

  @override
  void dispose() {
    _usbWatch?.cancel();
    _businessName.dispose();
    _printerName.dispose();
    _bluetoothAddress.dispose();
    _ipAddress.dispose();
    _port.dispose();
    _addrLine1.dispose();
    _addrLine2.dispose();
    _addrLine3.dispose();
    _addrLine4.dispose();
    _phoneNumber.dispose();
    super.dispose();
  }

  Future<void> _loadSystemPrinters() async {
    if (_connectionType != 'usb') return;
    final printers = await PrinterService.instance.getSystemPrinters();
    if (!mounted) return;
    setState(() => _systemPrinters = printers);
  }

  Future<void> _loadBluetoothPrinters({bool requestPermission = false}) async {
    if (_connectionType != 'bluetooth') return;
    if (!kIsWeb && !Platform.isAndroid) {
      setState(() {
        _bluetoothDevices = const [];
        _loadingBluetooth = false;
        _bluetoothNotice =
            'Direct Bluetooth printing (SPP) is supported on Android. On Windows, enter a MAC address or pair the printer in Windows Settings and add it as a USB printer.';
      });
      return;
    }

    setState(() {
      _loadingBluetooth = true;
      _bluetoothNotice = null;
    });

    if (requestPermission) {
      final granted = await requestAndroidBluetoothPermission();
      if (!mounted) return;
      if (!granted) {
        setState(() {
          _loadingBluetooth = false;
          _bluetoothNotice =
              'Bluetooth permission was denied. Please allow Nearby Devices / Bluetooth access to list paired printers.';
        });
        return;
      }
    }

    var res = await PrinterService.instance.getBluetoothPrinters();
    if (!mounted) return;
    if (res.error != null &&
        res.error!.toLowerCase().contains('permission') &&
        !requestPermission) {
      final granted = await requestAndroidBluetoothPermission();
      if (!mounted) return;
      if (granted) {
        res = await PrinterService.instance.getBluetoothPrinters();
        if (!mounted) return;
      }
    }

    setState(() {
      _loadingBluetooth = false;
      _bluetoothDevices = res.devices;
      _bluetoothNotice = res.error;
    });
  }

  List<DropdownMenuItem<String>> _bluetoothDropdownItems() {
    final items = _bluetoothDevices
        .map((d) => DropdownMenuItem<String>(
              value: d.address,
              child: Text(
                d.isLikelyPrinter
                    ? '${d.displayName} (${d.address}) ★'
                    : '${d.displayName} (${d.address})',
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(fontSize: 13).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ))
        .toList();

    final saved = _bluetoothAddress.text.trim();
    if (saved.isNotEmpty && !_bluetoothDevices.any((d) => d.address == saved)) {
      final label = _printerName.text.trim().isEmpty
          ? saved
          : '${_printerName.text.trim()} ($saved)';
      items.add(DropdownMenuItem<String>(
        value: saved,
        child: Text(
          '$label — saved',
          overflow: TextOverflow.ellipsis,
          style: GoogleFonts.inter(
            fontSize: 13,
            color: AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ));
    }
    return items;
  }

  void _handlePickBluetoothDevice(String? address) {
    if (address == null) return;
    final match = _bluetoothDevices.where((d) => d.address == address).firstOrNull;
    setState(() {
      _bluetoothAddress.text = address;
      if (match != null) {
        _printerName.text = match.displayName;
      }
      _error = '';
    });
  }

  /// The dropdown's options, keyed by platform address: every detected printer,
  /// plus the one already saved here when it is not currently among them.
  ///
  /// That last entry is not cosmetic — a DropdownButtonFormField whose value is
  /// absent from its items asserts, and a saved USB printer disappears from the
  /// bus every time it is unplugged. Editing its address lines while the cable
  /// is out has to keep working.
  List<DropdownMenuItem<String>> _detectedPrinterItems() {
    final items = _systemPrinters
        .map((p) => DropdownMenuItem<String>(
              value: p.name,
              child: Text(p.displayName,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(fontSize: 13).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
            ))
        .toList();

    final saved = _usbDeviceKey;
    if (saved != null &&
        saved.isNotEmpty &&
        !_systemPrinters.any((p) => p.name == saved)) {
      final label =
          _printerName.text.isEmpty ? saved : _printerName.text;
      items.add(DropdownMenuItem<String>(
        value: saved,
        child: Text('$label — not connected',
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
                fontSize: 13, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
      ));
    }
    return items;
  }

  /// Records the chosen printer and, where the app drives USB itself, secures
  /// access to it now.
  ///
  /// The permission prompt is deliberately pulled forward to this screen: asked
  /// lazily it would surface on the first Complete of the day, putting an
  /// Android system dialog between the cashier and the customer's receipt.
  Future<void> _handlePickSystemPrinter(String? value) async {
    String? detectedName;
    for (final p in _systemPrinters) {
      if (p.name == value) {
        detectedName = p.displayName;
        break;
      }
    }

    setState(() {
      _usbDeviceKey = value;
      // Falls back to the key when the device is not on the bus, so the
      // "not connected" option can be re-selected without blanking the name.
      _printerName.text = detectedName ?? value ?? '';
      _error = '';
    });

    if (value != null && value.isNotEmpty) {
      final duplicate = await PrinterService.instance.findDuplicateUsbPrinter(
        usbDeviceKey: value,
        printerName: detectedName ?? value,
        excludeId: widget.initialPrinter?.id,
      );
      if (!mounted) return;
      if (duplicate != null) {
        setState(() {
          _error =
              'USB printer "${duplicate.printerName}" is already added. Duplicate USB printers are not allowed.';
        });
        return;
      }
    }

    if (value == null || value.isEmpty || !_usesDirectUsb) return;

    final granted = await requestAndroidUsbPermission(value);
    if (!mounted || granted) return;
    setState(() => _error =
        'USB access was not granted for that printer, so it cannot be printed '
        'to. Reconnect it and allow access when Android asks.');
  }

  Future<void> _handlePickLogo() async {
    final filePath = await PrinterService.instance.pickLogo();
    if (filePath == null || !mounted) return;

    setState(() => _storeLogo = filePath);

    final bytes = await PrinterService.instance.readLogoBytes(filePath);
    if (!mounted) return;
    setState(() => _logoPreview = bytes);
  }

  void _handleRemoveLogo() {
    setState(() {
      _storeLogo = null;
      _logoPreview = null;
    });
  }

  Future<void> _handleSubmit() async {
    setState(() => _error = '');

    if (_printerName.text.trim().isEmpty) {
      setState(() => _error = _connectionType == 'usb'
          ? 'Choose a detected printer.'
          : 'Printer name is required.');
      return;
    }
    if ((_connectionType == 'lan' || _connectionType == 'wifi') &&
        (_ipAddress.text.trim().isEmpty || _port.text.trim().isEmpty)) {
      setState(() => _error =
          'IP address and port are required for ${_connectionType == 'wifi' ? 'Wi-Fi' : 'LAN'} printers.');
      return;
    }
    if (_connectionType == 'bluetooth' &&
        _bluetoothAddress.text.trim().isEmpty) {
      setState(() => _error =
          'Select a paired Bluetooth printer or enter its MAC address.');
      return;
    }

    setState(() => _submitting = true);

    final chosenGroups = _resolveSelectedPrinterGroups(
      _selectedPrinterGroupIds,
      _printerGroups,
      widget.initialPrinter?.effectivePrinterGroups ?? const [],
    );
    final primaryGroup = chosenGroups.isNotEmpty ? chosenGroups.first : null;
    final isNet = _connectionType == 'lan' || _connectionType == 'wifi';

    final result = _isEdit
        ? await PrinterService.instance.update(
            id: widget.initialPrinter!.id,
            businessName: _businessName.text.trim(),
            printerName: _printerName.text.trim(),
            connectionType: _connectionType,
            bluetoothAddress: _connectionType == 'bluetooth'
                ? _bluetoothAddress.text.trim()
                : null,
            usbDeviceKey: _connectionType == 'usb' ? _usbDeviceKey : null,
            ipAddress: isNet ? _ipAddress.text.trim() : null,
            port: isNet ? int.tryParse(_port.text.trim()) : null,
            paperSize: _paperSize,
            storeLogo: _storeLogo,
            addrLine1: _nullIfEmpty(_addrLine1.text),
            addrLine2: _nullIfEmpty(_addrLine2.text),
            addrLine3: _nullIfEmpty(_addrLine3.text),
            addrLine4: _nullIfEmpty(_addrLine4.text),
            phoneNumber: _nullIfEmpty(_phoneNumber.text),
            printerGroups: chosenGroups,
            printerGroupId: primaryGroup?.id,
            printerGroupName: primaryGroup?.name,
            assignmentType: primaryGroup?.assignmentType,
            categoryIds: primaryGroup?.categoryIds,
            productIds: primaryGroup?.productIds,
            categoryNames: primaryGroup?.categoryNames,
            productNames: primaryGroup?.productNames,
            printReports: _printReports,
            labelPrinterToggle:
                _connectionType == 'usb' ? _labelPrinterToggle : null,
            labelSize: _connectionType == 'usb' ? _labelSizeKey : null,
            labelWidthMm: _connectionType == 'usb' ? _labelWidthMm : null,
            labelHeightMm: _connectionType == 'usb' ? _labelHeightMm : null,
          )
        : await PrinterService.instance.create(
            businessName: _businessName.text.trim(),
            printerName: _printerName.text.trim(),
            connectionType: _connectionType,
            bluetoothAddress: _connectionType == 'bluetooth'
                ? _bluetoothAddress.text.trim()
                : null,
            usbDeviceKey: _connectionType == 'usb' ? _usbDeviceKey : null,
            ipAddress: isNet ? _ipAddress.text.trim() : null,
            port: isNet ? int.tryParse(_port.text.trim()) : null,
            paperSize: _paperSize,
            storeLogo: _storeLogo,
            addrLine1: _nullIfEmpty(_addrLine1.text),
            addrLine2: _nullIfEmpty(_addrLine2.text),
            addrLine3: _nullIfEmpty(_addrLine3.text),
            addrLine4: _nullIfEmpty(_addrLine4.text),
            phoneNumber: _nullIfEmpty(_phoneNumber.text),
            printerGroups: chosenGroups,
            printerGroupId: primaryGroup?.id,
            printerGroupName: primaryGroup?.name,
            assignmentType: primaryGroup?.assignmentType,
            categoryIds: primaryGroup?.categoryIds,
            productIds: primaryGroup?.productIds,
            categoryNames: primaryGroup?.categoryNames,
            productNames: primaryGroup?.productNames,
            printReports: _printReports,
            labelPrinterToggle:
                _connectionType == 'usb' ? _labelPrinterToggle : null,
            labelSize: _connectionType == 'usb' ? _labelSizeKey : null,
            labelWidthMm: _connectionType == 'usb' ? _labelWidthMm : null,
            labelHeightMm: _connectionType == 'usb' ? _labelHeightMm : null,
          );

    if (!mounted) return;
    setState(() => _submitting = false);

    if (!result.success) {
      setState(() => _error = result.error ?? 'Failed to save printer.');
      return;
    }
    widget.onSaved();
  }

  static String? _nullIfEmpty(String v) => v.trim().isEmpty ? null : v.trim();

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isWide = constraints.maxWidth >= 760;

        final leftSection = _buildLeftHardwareCard();
        final rightSection = _buildRightBrandingCard();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (isWide)
              Row(
                key: const Key('printer_form_split_row'),
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    key: const Key('printer_form_left_section'),
                    child: leftSection,
                  ),
                  const SizedBox(width: 20),
                  Expanded(
                    key: const Key('printer_form_right_section'),
                    child: rightSection,
                  ),
                ],
              )
            else ...[
              KeyedSubtree(
                key: const Key('printer_form_left_section'),
                child: leftSection,
              ),
              const SizedBox(height: 16),
              KeyedSubtree(
                key: const Key('printer_form_right_section'),
                child: rightSection,
              ),
            ],

            if (_error.isNotEmpty) ...[
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                decoration: BoxDecoration(
                  color: AppConstants.posRedLight,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: AppConstants.posRed.withValues(alpha: 0.3)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.error_outline_rounded,
                        size: 18, color: AppConstants.posRed),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _error,
                        style: GoogleFonts.inter(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppConstants.posRed).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 18),
            // Full-width Action Bar Card
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppConstants.posBorder),
              ),
              child: Row(
                children: [
                  const Icon(Icons.verified_user_outlined,
                      size: 18, color: AppConstants.posGreen),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _connectionType == 'lan'
                          ? 'LAN printer settings & group routing sync automatically across terminals.'
                          : _connectionType == 'wifi'
                              ? 'Wi-Fi printer settings & group routing sync automatically across terminals.'
                              : _connectionType == 'bluetooth'
                                  ? 'Bluetooth printer settings & group routing are saved locally on this terminal.'
                                  : 'USB printer settings & group routing are saved locally on this terminal.',
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: AppConstants.posTextMedium,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  const SizedBox(width: 16),
                  OutlinedButton.icon(
                    onPressed: widget.onCancel,
                    icon: const Icon(Icons.close_rounded,
                        size: 16, color: AppConstants.posTextMedium),
                    label: Text(
                      'Cancel',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    style: OutlinedButton.styleFrom(
                      side:
                          const BorderSide(color: AppConstants.posBorderMedium),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 13),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton.icon(
                    onPressed: _submitting ? null : _handleSubmit,
                    icon: Icon(
                      _submitting
                          ? Icons.hourglass_top_rounded
                          : Icons.check_circle_outline_rounded,
                      size: 17,
                      color: Colors.white,
                    ),
                    label: Text(
                      _submitting
                          ? 'Saving…'
                          : _isEdit
                              ? 'Save changes'
                              : 'Add printer',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppConstants.posGreen,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 22, vertical: 13),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildSectionCard({
    required IconData icon,
    required String title,
    required String subtitle,
    Widget? trailing,
    required List<Widget> children,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppConstants.posBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            decoration: const BoxDecoration(
              color: Color(0xFFFAFCFB),
              borderRadius: BorderRadius.vertical(top: Radius.circular(13)),
              border:
                  Border(bottom: BorderSide(color: AppConstants.posBorder)),
            ),
            child: Row(
              children: [
                Container(
                  width: 34,
                  height: 34,
                  decoration: BoxDecoration(
                    color: AppConstants.posGreenLight,
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(color: AppConstants.posGreenBorder),
                  ),
                  child: Icon(icon, size: 18, color: AppConstants.posGreen),
                ),
                const SizedBox(width: 11),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: GoogleFonts.inter(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color: AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
                ?trailing,
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(18),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: children,
            ),
          ),
        ],
      ),
    );
  }

  /// Left Section: Hardware connection, USB/LAN fields, Printer Group & Paper size
  Widget _buildLeftHardwareCard() {
    final p = widget.initialPrinter;
    final allowReceiptSections =
        _connectionType != 'usb' || _labelPrinterToggle;
    final showPrinterGroupSection = allowReceiptSections &&
        (!_isEdit || (p?.kitchenReceiptEnabled ?? false));
    final showPaperSizeSection = allowReceiptSections &&
        (!_isEdit ||
            ((p?.orderReceiptEnabled ?? false) ||
                (p?.kitchenReceiptEnabled ?? false) ||
                (p?.printReports ?? false)));
    final showReportPrintingSection =
        allowReceiptSections && (!_isEdit || (p?.printReports ?? false));

    return _buildSectionCard(
      icon: Icons.settings_input_component_rounded,
      title: 'Hardware & Routing',
      subtitle: 'Connection mode, printer identity, paper size, and item group',
      trailing: Tooltip(
        message:
            'USB printers are auto-detected; LAN and Wi-Fi connect via IP + port; Bluetooth connects to paired SPP printers.',
        child: const Icon(Icons.info_outline_rounded,
            size: 18, color: AppConstants.posGreen),
      ),
      children: [
        // Connection type toggle (Add Printer mode only — hidden in Edit Printer mode)
        if (!_isEdit) ...[
          _labelWithIcon(Icons.swap_horiz_rounded, 'Connection Type'),
          const SizedBox(height: 8),
          Container(
            key: const Key('printer_connection_type_toggle'),
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppConstants.posBorderMedium),
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    _buildConnectionToggleOption(
                      type: 'usb',
                      label: 'USB Printer',
                      icon: Icons.usb_rounded,
                    ),
                    const SizedBox(width: 4),
                    _buildConnectionToggleOption(
                      type: 'lan',
                      label: 'LAN Printer',
                      icon: Icons.lan_rounded,
                    ),
                  ],
                ),
                const SizedBox(height: 4),
                Row(
                  children: [
                    _buildConnectionToggleOption(
                      type: 'wifi',
                      label: 'Wi-Fi Printer',
                      icon: Icons.wifi_rounded,
                    ),
                    const SizedBox(width: 4),
                    _buildConnectionToggleOption(
                      type: 'bluetooth',
                      label: 'Bluetooth Printer',
                      icon: Icons.bluetooth_rounded,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],

        // Connection-specific printer configuration fields
        if (_connectionType == 'usb') ...[
          Row(
            children: [
              Expanded(
                child: _labelWithIcon(Icons.usb_rounded, 'Detected USB Printer'),
              ),
              InkWell(
                onTap: _loadSystemPrinters,
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.refresh_rounded,
                          size: 14, color: AppConstants.posGreen),
                      const SizedBox(width: 4),
                      Text(
                        'Scan',
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: AppConstants.posGreenDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _dropdown(
            value: (_usbDeviceKey?.isEmpty ?? true) ? null : _usbDeviceKey,
            hint: 'Choose a USB printer…',
            items: _detectedPrinterItems(),
            onChanged: _handlePickSystemPrinter,
          ),
          if (_systemPrinters.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _usesDirectUsb
                    ? 'No USB printer detected yet — connect the printer to this device '
                        '(an OTG adapter is needed on most phones and tablets) and it '
                        'appears here on its own. Allow USB access when Android asks.'
                    : 'No printers detected by Windows yet — make sure the USB printer is '
                        'plugged in and its driver is installed.',
                style: GoogleFonts.inter(
                    fontSize: 11.5,
                    color: AppConstants.posTextMedium,
                    height: 1.4).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
        ] else if (_connectionType == 'bluetooth') ...[
          Row(
            children: [
              Expanded(
                child: _labelWithIcon(
                    Icons.bluetooth_rounded, 'Paired Bluetooth Printer'),
              ),
              InkWell(
                onTap: _loadingBluetooth
                    ? null
                    : () => _loadBluetoothPrinters(requestPermission: true),
                borderRadius: BorderRadius.circular(6),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_loadingBluetooth)
                        const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: AppConstants.posGreen,
                          ),
                        )
                      else
                        const Icon(Icons.refresh_rounded,
                            size: 14, color: AppConstants.posGreen),
                      const SizedBox(width: 4),
                      Text(
                        'Scan',
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: AppConstants.posGreenDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          _dropdown(
            value: _bluetoothAddress.text.trim().isEmpty
                ? null
                : _bluetoothAddress.text.trim(),
            hint: 'Choose a paired Bluetooth printer…',
            items: _bluetoothDropdownItems(),
            onChanged: _handlePickBluetoothDevice,
          ),
          if (_bluetoothNotice != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                _bluetoothNotice!,
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: const Color(0xFFB45309),
                  height: 1.4,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            )
          else if (_bluetoothDevices.isEmpty && !_loadingBluetooth)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'Pair your thermal printer in device Bluetooth Settings first, then tap Scan to pick it — or enter its MAC address below.',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  color: AppConstants.posTextMedium,
                  height: 1.4,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          const SizedBox(height: 14),
          _labelWithIcon(Icons.print_rounded, 'Printer name'),
          const SizedBox(height: 6),
          _textField(
            _printerName,
            hint: 'e.g. Handheld BT Printer',
            prefixIcon: Icons.badge_outlined,
          ),
          const SizedBox(height: 14),
          _labelWithIcon(Icons.bluetooth_connected_rounded, 'MAC address'),
          const SizedBox(height: 6),
          _textField(
            _bluetoothAddress,
            hint: 'AA:BB:CC:DD:EE:FF',
            mono: true,
            prefixIcon: Icons.tag_rounded,
          ),
        ] else ...[
          _labelWithIcon(Icons.print_rounded, 'Printer name'),
          const SizedBox(height: 6),
          _textField(
            _printerName,
            hint: _connectionType == 'wifi'
                ? 'e.g. Wi-Fi Counter printer'
                : 'e.g. Counter printer',
            prefixIcon: Icons.badge_outlined,
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                flex: 3,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _labelWithIcon(Icons.router_rounded, 'IP address'),
                    const SizedBox(height: 6),
                    _textField(
                      _ipAddress,
                      hint: '192.168.1.50',
                      mono: true,
                      prefixIcon: Icons.wifi_rounded,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _labelWithIcon(Icons.dns_rounded, 'Port'),
                    const SizedBox(height: 6),
                    _textField(
                      _port,
                      hint: '9100',
                      mono: true,
                      numeric: true,
                      prefixIcon: Icons.tag_rounded,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
        if (showPrinterGroupSection) ...[
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _labelWithIcon(
                  Icons.layers_rounded,
                  _loadingGroups
                      ? 'Printer Group (Fetching from Admin Panel...)'
                      : 'Printer Group (Item Routing)',
                ),
              ),
              if (_loadingGroups)
                const SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: AppConstants.posGreen,
                  ),
                )
              else
                InkWell(
                  onTap: _loadPrinterGroups,
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.refresh_rounded,
                            size: 14, color: AppConstants.posGreen),
                        const SizedBox(width: 4),
                        Text(
                          'Refresh',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: AppConstants.posGreenDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          _buildPrinterGroupSelector(),
        ],
        if (showPaperSizeSection) ...[
          const SizedBox(height: 16),
          _labelWithIcon(Icons.receipt_long_rounded, 'Paper size'),
          const SizedBox(height: 6),
          AppDropdown<String>(
            value: _paperSize,
            hint: 'Paper size',
            icon: Icons.receipt_long_rounded,
            items: _paperSizes
                .map((p) => AppDropdownItem<String>(
                      value: p['value']!,
                      label: p['label']!,
                    ))
                .toList(),
            onChanged: (v) => setState(() => _paperSize = v),
          ),
        ],
        if (showReportPrintingSection) ...[
          const SizedBox(height: 16),
          _labelWithIcon(Icons.assessment_outlined, 'Report Printing'),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: AppConstants.posBorderMedium),
            ),
            child: Row(
              children: [
                const Icon(Icons.print_outlined,
                    size: 20, color: Color(0xFF6366F1)),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Print Reports',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      Text(
                        'Allow this printer to receive cash register, daily, and analytics reports.',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: _printReports,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  thumbColor: const WidgetStatePropertyAll(Colors.white),
                  trackColor: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) {
                      return const Color(0xFF6366F1);
                    }
                    return const Color(0xFFCBD5E1);
                  }),
                  trackOutlineColor:
                      const WidgetStatePropertyAll(Colors.transparent),
                  onChanged: (_connectionType == 'usb' && !_labelPrinterToggle)
                      ? null
                      : (val) => setState(() => _printReports = val),
                ),
              ],
            ),
          ),
        ],
        if (_connectionType == 'usb') ...[
          const SizedBox(height: 16),
          _labelWithIcon(Icons.label_outline_rounded, 'Label Printer'),
          const SizedBox(height: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: _labelPrinterToggle
                  ? const Color(0xFFF8FAFC)
                  : const Color(0xFFFFFBEB),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: _labelPrinterToggle
                    ? AppConstants.posBorderMedium
                    : const Color(0xFFFCD34D),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.label_outline_rounded,
                      size: 20,
                      color: _labelPrinterToggle
                          ? AppConstants.posGreen
                          : const Color(0xFFB45309),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _labelPrinterToggle
                                ? 'Label Printer (ON — Regular Receipt Mode)'
                                : 'Label Printer (OFF — Label Mode Active)',
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          Text(
                            _labelPrinterToggle
                                ? 'Functions as a regular receipt printer for Order Receipts & Kitchen Receipts.'
                                : 'Prints $_labelWidthMm × $_labelHeightMm mm product & barcode labels only. Order & Kitchen Receipts are disabled.',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: _labelPrinterToggle
                                  ? AppConstants.posTextMedium
                                  : const Color(0xFF92400E),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      key: const Key('form_usb_label_printer_switch'),
                      value: _labelPrinterToggle,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      thumbColor: const WidgetStatePropertyAll(Colors.white),
                      trackColor: WidgetStateProperty.resolveWith((states) {
                        if (states.contains(WidgetState.selected)) {
                          return AppConstants.posGreen;
                        }
                        return const Color(0xFFCBD5E1);
                      }),
                      trackOutlineColor:
                          const WidgetStatePropertyAll(Colors.transparent),
                      onChanged: (val) =>
                          setState(() => _labelPrinterToggle = val),
                    ),
                  ],
                ),
                if (!_labelPrinterToggle) ...[
                  const SizedBox(height: 10),
                  Text(
                    'Select Label Size (Width × Height)',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF92400E),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  const SizedBox(height: 6),
                  RadioGroup<String>(
                    groupValue: _labelSizeKey,
                    onChanged: (v) {
                      if (v == null) return;
                      final preset = UsbLabelSize.byKey(v);
                      setState(() {
                        _labelSizeKey = preset.key;
                        _labelWidthMm = preset.widthMm;
                        _labelHeightMm = preset.heightMm;
                      });
                    },
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        for (final preset in UsbLabelSize.presets)
                          InkWell(
                            key: Key('form_usb_label_size_radio_${preset.key}'),
                            onTap: () => setState(() {
                              _labelSizeKey = preset.key;
                              _labelWidthMm = preset.widthMm;
                              _labelHeightMm = preset.heightMm;
                            }),
                            borderRadius: BorderRadius.circular(8),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 6),
                              decoration: BoxDecoration(
                                color: _labelSizeKey == preset.key
                                    ? Colors.white
                                    : Colors.white.withValues(alpha: 0.7),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: _labelSizeKey == preset.key
                                      ? const Color(0xFFB45309)
                                      : const Color(0xFFFDE68A),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Radio<String>(
                                    value: preset.key,
                                    materialTapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                    visualDensity: VisualDensity.compact,
                                  ),
                                  const SizedBox(width: 2),
                                  Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        preset.name,
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: AppConstants.posTextDark,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                      Text(
                                        'W: ${preset.widthMm}mm · H: ${preset.heightMm}mm',
                                        style: GoogleFonts.inter(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w600,
                                          color: const Color(0xFF92400E),
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ],
    );
  }

  /// Right Section: Business name, store logo, address lines (2x2 grid) & phone
  Widget _buildRightBrandingCard() {
    final p = widget.initialPrinter;
    final allowReceiptSections =
        _connectionType != 'usb' || _labelPrinterToggle;
    final showBrandingSection = allowReceiptSections &&
        (!_isEdit ||
            ((p?.orderReceiptEnabled ?? false) || (p?.printReports ?? false)));

    return _buildSectionCard(
      icon: Icons.storefront_rounded,
      title: 'Receipt Branding & Store Details',
      subtitle: 'Business name, logo, address, and phone printed on receipts',
      children: !showBrandingSection
          ? [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppConstants.posBorderMedium),
                ),
                child: Row(
                  children: [
                    const Icon(
                      Icons.info_outline_rounded,
                      size: 18,
                      color: AppConstants.posTextMedium,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        !allowReceiptSections
                            ? 'Label Printer mode is active — receipt branding settings are hidden.'
                            : 'Order Receipt and Print Reports toggles are OFF — enable either toggle to configure store receipt branding.',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: AppConstants.posTextMedium,
                          height: 1.4,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ],
                ),
              ),
            ]
          : [
              _labelWithIcon(
                  Icons.business_rounded, 'Business name (printed on receipts)'),
              const SizedBox(height: 6),
              _textField(
                _businessName,
                hint: 'Siva Stores',
                prefixIcon: Icons.store_rounded,
              ),
              const SizedBox(height: 16),

              // Store logo
              _labelWithIcon(
                  Icons.image_rounded, 'Store logo (printed at top of receipt)'),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFF9FAFB),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppConstants.posBorderMedium),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppConstants.posBorderMedium),
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: _logoPreview != null
                          ? Padding(
                              padding: const EdgeInsets.all(4),
                              child: Image.memory(
                                _logoPreview!,
                                fit: BoxFit.contain,
                                errorBuilder: (_, _, _) => const Icon(
                                  Icons.image_outlined,
                                  color: AppConstants.posGreen,
                                ),
                              ),
                            )
                          : const Icon(
                              Icons.add_photo_alternate_outlined,
                              size: 24,
                              color: AppConstants.posGreen,
                            ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              OutlinedButton.icon(
                                onPressed: _handlePickLogo,
                                icon: const Icon(Icons.upload_rounded,
                                    size: 15, color: AppConstants.posGreen),
                                label: Text(
                                  _storeLogo != null
                                      ? 'Change logo'
                                      : 'Upload logo',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: AppConstants.posTextDark,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                style: OutlinedButton.styleFrom(
                                  backgroundColor: Colors.white,
                                  side: const BorderSide(
                                      color: AppConstants.posGreenBorder),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 8),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8)),
                                ),
                              ),
                              if (_storeLogo != null)
                                TextButton.icon(
                                  onPressed: _handleRemoveLogo,
                                  icon: const Icon(Icons.delete_outline_rounded,
                                      size: 14, color: AppConstants.posRed),
                                  label: Text(
                                    'Remove',
                                    style: GoogleFonts.inter(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: AppConstants.posRed,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                  style: TextButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 4),
                                    minimumSize: Size.zero,
                                    tapTargetSize:
                                        MaterialTapTargetSize.shrinkWrap,
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'PNG or JPG · printed at the top of every receipt.',
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: AppConstants.posTextLight,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Address & phone (clean 2-column rows)
              _labelWithIcon(
                Icons.location_on_rounded,
                'Store address & phone (optional — printed below logo)',
              ),
              const SizedBox(height: 10),
              ..._addressFields(),
            ],
    );
  }

  List<Widget> _addressFields() {
    return [
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _label('Address line 1'),
                const SizedBox(height: 4),
                _textField(_addrLine1, hint: 'e.g. 12 Main Street'),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _label('Address line 2'),
                const SizedBox(height: 4),
                _textField(_addrLine2, hint: 'e.g. City Centre'),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _label('Address line 3'),
                const SizedBox(height: 4),
                _textField(_addrLine3, hint: 'e.g. Coimbatore'),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _label('Address line 4'),
                const SizedBox(height: 4),
                _textField(_addrLine4, hint: 'e.g. Tamil Nadu — 641001'),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: 12),
      _labelWithIcon(Icons.phone_rounded, 'Phone number'),
      const SizedBox(height: 4),
      _textField(
        _phoneNumber,
        hint: 'e.g. +91 98765 43210',
        prefixIcon: Icons.call_rounded,
      ),
    ];
  }

  Widget _label(String text) => Text(text,
      style: GoogleFonts.inter(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']));

  Widget _labelWithIcon(IconData icon, String text) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AppConstants.posGreen),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      );

  Widget _textField(
    TextEditingController ctrl, {
    String? hint,
    bool mono = false,
    bool numeric = false,
    IconData? prefixIcon,
  }) =>
      TextField(
        controller: ctrl,
        keyboardType: numeric ? TextInputType.number : TextInputType.text,
        inputFormatters:
            numeric ? [FilteringTextInputFormatter.digitsOnly] : null,
        style: mono
            ? GoogleFonts.robotoMono(
                fontSize: 13, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Roboto Mono', 'NotoSansTamil'])
            : GoogleFonts.inter(fontSize: 13, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle:
              GoogleFonts.inter(fontSize: 13, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          prefixIcon: prefixIcon != null
              ? Icon(prefixIcon, size: 17, color: AppConstants.posGreen)
              : null,
          prefixIconConstraints: prefixIcon != null
              ? const BoxConstraints(minWidth: 38, minHeight: 38)
              : null,
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          filled: true,
          fillColor: const Color(0xFFF9FAFB),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: AppConstants.posBorderMedium),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: AppConstants.posBorderMedium),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide:
                const BorderSide(color: AppConstants.posGreen, width: 1.5),
          ),
        ),
      );

  Widget _buildConnectionToggleOption({
    required String type,
    required String label,
    required IconData icon,
  }) {
    final active = _connectionType == type;
    return Expanded(
      child: GestureDetector(
        key: Key('connection_toggle_$type'),
        behavior: HitTestBehavior.opaque,
        onTap: () {
          if (_connectionType == type) return;
          setState(() {
            _connectionType = type;
            _error = '';
            _printerName.text = '';
            _usbDeviceKey = null;
            if ((type == 'lan' || type == 'wifi') && _port.text.trim().isEmpty) {
              _port.text = '9100';
            }
          });
          if (type == 'usb') {
            _loadSystemPrinters();
          } else if (type == 'bluetooth') {
            _loadBluetoothPrinters();
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 10),
          decoration: BoxDecoration(
            color: active ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
            border: active
                ? Border.all(color: AppConstants.posGreenBorder, width: 1.2)
                : null,
            boxShadow: active
                ? const [
                    BoxShadow(
                      color: Color(0x0D000000),
                      blurRadius: 4,
                      offset: Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 16,
                color: active
                    ? AppConstants.posGreenDark
                    : AppConstants.posTextMedium,
              ),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                    color: active
                        ? AppConstants.posGreenDark
                        : AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _dropdown({
    required String? value,
    required String hint,
    required List<DropdownMenuItem<String>> items,
    required ValueChanged<String?> onChanged,
  }) =>
      DropdownButtonFormField<String>(
        initialValue: value,
        isExpanded: true,
        dropdownColor: Colors.white,
        style: GoogleFonts.inter(
            fontSize: 13, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        hint: Text(hint,
            style: GoogleFonts.inter(
                fontSize: 13, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
        items: items,
        onChanged: onChanged,
        decoration: InputDecoration(
          isDense: true,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
          filled: true,
          fillColor: const Color(0xFFF9FAFB),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: AppConstants.posBorderMedium),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: AppConstants.posBorderMedium),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: const BorderSide(color: AppConstants.posGreen),
          ),
        ),
      );

  Widget _buildPrinterGroupSelector() {
    return _PrinterGroupCheckboxPicker(
      availableGroups: _printerGroups,
      fallbackSavedGroups: widget.initialPrinter?.effectivePrinterGroups ?? const [],
      selectedIds: _selectedPrinterGroupIds,
      isLoading: _loadingGroups,
      onChanged: (nextIds) => setState(() => _selectedPrinterGroupIds = nextIds),
    );
  }
}

List<PrinterGroupModel> _mergePrinterGroupsForDisplay(
  List<PrinterGroupModel> available,
  List<PrinterGroupModel> saved,
) {
  final seen = <int>{};
  final merged = <PrinterGroupModel>[];
  for (final g in available) {
    if (g.id > 0 && seen.add(g.id)) {
      merged.add(g);
    }
  }
  for (final g in saved) {
    if (g.id > 0 && seen.add(g.id)) {
      merged.add(g);
    }
  }
  return merged;
}

List<PrinterGroupModel> _resolveSelectedPrinterGroups(
  Set<int> selectedIds,
  List<PrinterGroupModel> available,
  List<PrinterGroupModel> saved,
) {
  if (selectedIds.isEmpty) return const [];
  final merged = _mergePrinterGroupsForDisplay(available, saved);
  final map = <int, PrinterGroupModel>{for (final g in merged) g.id: g};
  final selected = <PrinterGroupModel>[];
  for (final g in merged) {
    if (selectedIds.contains(g.id)) {
      selected.add(g);
    }
  }
  for (final gid in selectedIds) {
    if (!map.containsKey(gid)) {
      selected.add(PrinterGroupModel(id: gid, name: 'Group #$gid'));
    }
  }
  return selected;
}

/// Shared multi-select checkbox picker for assigning Printer Groups to a printer.
class _PrinterGroupCheckboxPicker extends StatelessWidget {
  final List<PrinterGroupModel> availableGroups;
  final List<PrinterGroupModel> fallbackSavedGroups;
  final Set<int> selectedIds;
  final ValueChanged<Set<int>> onChanged;
  final bool isLoading;
  final double maxListHeight;

  const _PrinterGroupCheckboxPicker({
    required this.availableGroups,
    required this.fallbackSavedGroups,
    required this.selectedIds,
    required this.onChanged,
    this.isLoading = false,
    this.maxListHeight = 220,
  });

  @override
  Widget build(BuildContext context) {
    final allGroups = _mergePrinterGroupsForDisplay(
      availableGroups,
      fallbackSavedGroups,
    );
    final selectedGroups = _resolveSelectedPrinterGroups(
      selectedIds,
      availableGroups,
      fallbackSavedGroups,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          decoration: BoxDecoration(
            color: const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppConstants.posBorderMedium),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 8, 6),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        selectedGroups.isEmpty
                            ? 'None selected (Prints all products by default)'
                            : '${selectedGroups.length} Printer Group${selectedGroups.length == 1 ? '' : 's'} selected',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: selectedGroups.isEmpty
                              ? AppConstants.posTextMedium
                              : AppConstants.posGreenDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                    if (allGroups.isNotEmpty) ...[
                      TextButton(
                        onPressed: () {
                          onChanged(allGroups.map((g) => g.id).toSet());
                        },
                        style: TextButton.styleFrom(
                          foregroundColor: AppConstants.posGreenDark,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 28),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          'Select All',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                      TextButton(
                        onPressed: selectedIds.isEmpty
                            ? null
                            : () => onChanged(<int>{}),
                        style: TextButton.styleFrom(
                          foregroundColor: AppConstants.posTextMedium,
                          disabledForegroundColor: AppConstants.posTextLight,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 28),
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        child: Text(
                          'Clear',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const Divider(height: 1, color: AppConstants.posBorderMedium),
              if (isLoading && allGroups.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 18),
                  child: Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(
                        strokeWidth: 2.2,
                        color: AppConstants.posGreen,
                      ),
                    ),
                  ),
                )
              else if (allGroups.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Text(
                    'No Printer Groups found. Create groups in the Admin Panel or leave unselected to print all items.',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: maxListHeight),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < allGroups.length; i++) ...[
                          if (i > 0)
                            const Divider(
                              height: 1,
                              color: Color(0xFFE5E7EB),
                            ),
                          _buildGroupCheckboxTile(allGroups[i]),
                        ],
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (selectedGroups.isEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xFFF9FAFB),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: AppConstants.posBorderMedium),
            ),
            child: Row(
              children: [
                const Icon(Icons.info_outline_rounded,
                    size: 16, color: AppConstants.posTextLight),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Default printing behaviour: When no printer group is assigned, this printer prints all applicable products in the order.',
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          )
        else
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFF0FDF4),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                  color: AppConstants.posGreen.withValues(alpha: 0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  selectedGroups.length == 1
                      ? '${selectedGroups.first.name} — ${selectedGroups.first.assignmentType} Assignment (${selectedGroups.first.summaryLabel})'
                      : '${selectedGroups.length} Printer Groups Active — Separate Kitchen Receipt Printed Per Group',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posGreenDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 4),
                Text(
                  selectedGroups.length == 1
                      ? (selectedGroups.first.isCategoryBased
                          ? 'Kitchen Receipts: Only products belonging to the assigned categories will print through this printer. Order Receipts always print all products.'
                          : 'Kitchen Receipts: Only the assigned products will print through this printer. Order Receipts always print all products.')
                      : 'Kitchen Receipts: A separate Kitchen Receipt will print for each selected Printer Group with its group name at the top. Order Receipts always print all products.',
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    color: const Color(0xFF166534),
                    height: 1.35,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 8),
                for (final g in selectedGroups) ...[
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              g.isCategoryBased
                                  ? Icons.category_rounded
                                  : Icons.fastfood_rounded,
                              size: 14,
                              color: AppConstants.posGreen,
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                '${g.name} (${g.assignmentType} · ${g.summaryLabel})',
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: AppConstants.posGreenDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                          ],
                        ),
                        if ((g.isCategoryBased ? g.categoryNames : g.productNames)
                            .isNotEmpty) ...[
                          const SizedBox(height: 5),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: (g.isCategoryBased
                                    ? g.categoryNames
                                    : g.productNames)
                                .map((name) {
                              return Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(
                                      color: AppConstants.posGreenBorder),
                                ),
                                child: Text(
                                  name,
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: AppConstants.posGreenDark,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                        if (g.description != null &&
                            g.description!.trim().isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            g.description!.trim(),
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildGroupCheckboxTile(PrinterGroupModel g) {
    final isChecked = selectedIds.contains(g.id);
    void toggle() {
      final next = Set<int>.from(selectedIds);
      if (isChecked) {
        next.remove(g.id);
      } else {
        next.add(g.id);
      }
      onChanged(next);
    }

    return InkWell(
      onTap: toggle,
      child: Container(
        color: isChecked ? const Color(0xFFF0FDF4) : Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            Checkbox(
              value: isChecked,
              activeColor: AppConstants.posGreen,
              checkColor: Colors.white,
              side: const BorderSide(color: AppConstants.posTextMedium, width: 1.5),
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              onChanged: (_) => toggle(),
            ),
            Icon(
              g.isCategoryBased
                  ? Icons.category_rounded
                  : Icons.fastfood_rounded,
              size: 16,
              color: isChecked
                  ? AppConstants.posGreenDark
                  : AppConstants.posTextMedium,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    g.name.isNotEmpty ? g.name : 'Group #${g.id}',
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                  Text(
                    '${g.assignmentType} · ${g.summaryLabel}',
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      color: AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EditPrinterGroupsDialog extends StatefulWidget {
  final PrinterSettings printer;

  const _EditPrinterGroupsDialog({required this.printer});

  @override
  State<_EditPrinterGroupsDialog> createState() =>
      _EditPrinterGroupsDialogState();
}

class _EditPrinterGroupsDialogState extends State<_EditPrinterGroupsDialog> {
  List<PrinterGroupModel> _groups = [];
  late Set<int> _selectedIds;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _selectedIds = widget.printer.effectivePrinterGroupIds.toSet();
    _groups = PrinterService.instance.cachedPrinterGroups;
    _loadGroups();
  }

  Future<void> _loadGroups() async {
    setState(() => _loading = true);
    try {
      final fetched =
          await PrinterService.instance.fetchPrinterGroups(forceRefresh: true);
      if (!mounted) return;
      setState(() {
        _groups = fetched;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fallbackSaved = widget.printer.effectivePrinterGroups;
    return AlertDialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppConstants.posGreenLight,
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.layers_rounded,
                size: 20, color: AppConstants.posGreen),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Edit Printer Group',
                  style: GoogleFonts.inter(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                Text(
                  widget.printer.printerName,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _loadGroups,
            icon: const Icon(Icons.refresh_rounded,
                size: 18, color: AppConstants.posGreenDark),
          ),
        ],
      ),
      content: SizedBox(
        width: 500,
        child: SingleChildScrollView(
          child: _PrinterGroupCheckboxPicker(
            availableGroups: _groups,
            fallbackSavedGroups: fallbackSaved,
            selectedIds: _selectedIds,
            isLoading: _loading,
            maxListHeight: 260,
            onChanged: (next) => setState(() => _selectedIds = next),
          ),
        ),
      ),
      actionsPadding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          style: TextButton.styleFrom(
            foregroundColor: AppConstants.posTextMedium,
          ),
          child: Text(
            'Cancel',
            style: GoogleFonts.inter(fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
        ElevatedButton.icon(
          onPressed: () {
            final chosen = _resolveSelectedPrinterGroups(
              _selectedIds,
              _groups,
              fallbackSaved,
            );
            Navigator.pop(context, chosen);
          },
          icon: const Icon(Icons.check_rounded, size: 16),
          label: Text(
            'Save',
            style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: AppConstants.posGreen,
            foregroundColor: Colors.white,
            elevation: 0,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
          ),
        ),
      ],
    );
  }
}
