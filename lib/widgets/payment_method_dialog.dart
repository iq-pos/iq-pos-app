import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../services/product_service.dart';
import '../services/settings_service.dart';
import '../state/product_catalog.dart';
import '../utils/api_error_helper.dart';
import '../utils/currency.dart';
import 'api_error_toaster.dart';
import 'cash_float/register_closed_dialog.dart';
import 'custom_numeric_keypad.dart';
import 'product_sync_required_dialog.dart';
import 'stock_validation_helper.dart';

/// Result returned by [PaymentMethodSelectionDialog].
///
/// For standard single tender transactions, [paymentMethod] holds the chosen
/// payment method name (e.g. 'Cash', 'Card', 'UPI') and [splitPayments] is `null`.
/// For split payments across multiple tenders, [paymentMethod] is `'Split'` and
/// [splitPayments] contains the breakdown of each tender line, e.g.:
/// `[ {'payment_method': 'Google Pay', 'amount': 10.0}, {'payment_method': 'Cash', 'amount': 40.0} ]`.
class PaymentSelectionResult {
  final String paymentMethod;
  final List<Map<String, dynamic>>? splitPayments;
  final int? pointsUsed;

  const PaymentSelectionResult({
    required this.paymentMethod,
    this.splitPayments,
    this.pointsUsed,
  });

  bool get isSplit =>
      paymentMethod.toLowerCase() == 'split' &&
      splitPayments != null &&
      splitPayments!.isNotEmpty;

  @override
  String toString() => paymentMethod;
}

/// Helper model for an individual line in Split Payment mode.
class _SplitPaymentLine {
  String method;
  final TextEditingController controller;
  final TextEditingController pointsController;
  final FocusNode focusNode;
  final FocusNode pointsFocusNode;
  bool isSyncing = false;

  _SplitPaymentLine({
    required this.method,
    required double initialAmount,
    int? initialPoints,
  })  : controller = TextEditingController(
          text: initialAmount > 0 ? initialAmount.toStringAsFixed(2) : '',
        ),
        pointsController = TextEditingController(
          text: (initialPoints != null && initialPoints > 0)
              ? initialPoints.toString()
              : '',
        ),
        focusNode = FocusNode(),
        pointsFocusNode = FocusNode();

  double get amount => double.tryParse(controller.text.trim()) ?? 0.0;
  int get points => int.tryParse(pointsController.text.trim()) ?? 0;

  void dispose() {
    controller.dispose();
    pointsController.dispose();
    focusNode.dispose();
    pointsFocusNode.dispose();
  }
}

/// Opens a modal dialog requiring the operator to select a POS payment type
/// before completing an order, with full support for Split Payments.
///
/// Payment options are read from local [SharedPreferences] populated by the
/// Sync Settings API (no repeated `/api/payment-methods` API calls during order
/// completion), fetching from the Admin Panel (`GET /api/payment-methods?enabled_only=true&channel=pos`)
/// only when no synced payment types are present locally yet or when explicitly
/// refreshed. Returns a [PaymentSelectionResult], or `null` if cancelled.
Future<PaymentSelectionResult?> showPaymentMethodSelectionDialog(
  BuildContext context, {
  String? orderNumber,
  String? subtitle,
  double? grandTotal,
  int? customerId,
  String? customerName,
  double? customerCredits,
  int? customerPoints,
  Future<void> Function()? preLoadCheck,
}) {
  return showDialog<PaymentSelectionResult>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => PaymentMethodSelectionDialog(
      orderNumber: orderNumber,
      subtitle: subtitle,
      grandTotal: grandTotal,
      customerId: customerId,
      customerName: customerName,
      customerCredits: customerCredits,
      customerPoints: customerPoints,
      preLoadCheck: preLoadCheck,
    ),
  );
}

IconData iconForPaymentMethod({String? code, String? name}) {
  final haystack = '${code ?? ''} ${name ?? ''}'.trim().toLowerCase();
  if (haystack.contains('credit balance') || haystack == 'credits' || haystack == 'credit') {
    return Icons.account_balance_wallet_rounded;
  }
  if (haystack == 'points' ||
      haystack == 'point' ||
      haystack.contains('customer point') ||
      haystack.contains('loyalty point')) {
    return Icons.stars_rounded;
  }
  if (haystack.contains('cash')) return Icons.payments_rounded;
  if (haystack.contains('card') ||
      haystack.contains('credit card') ||
      haystack.contains('debit')) {
    return Icons.credit_card_rounded;
  }
  if (haystack.contains('upi') ||
      haystack.contains('qr') ||
      haystack.contains('gpay') ||
      haystack.contains('phonepe') ||
      haystack.contains('paytm')) {
    return Icons.qr_code_2_rounded;
  }
  if (haystack.contains('wallet')) return Icons.account_balance_wallet_rounded;
  if (haystack.contains('bank') ||
      haystack.contains('net') ||
      haystack.contains('transfer')) {
    return Icons.account_balance_rounded;
  }
  if (haystack.contains('counter')) return Icons.point_of_sale_rounded;
  return Icons.payment_rounded;
}

class PaymentMethodSelectionDialog extends StatefulWidget {
  final String? orderNumber;
  final String? subtitle;
  final double? grandTotal;
  final int? customerId;
  final String? customerName;
  final double? customerCredits;
  final int? customerPoints;
  final Future<void> Function()? preLoadCheck;

  const PaymentMethodSelectionDialog({
    super.key,
    this.orderNumber,
    this.subtitle,
    this.grandTotal,
    this.customerId,
    this.customerName,
    this.customerCredits,
    this.customerPoints,
    this.preLoadCheck,
  });

  @override
  State<PaymentMethodSelectionDialog> createState() =>
      _PaymentMethodSelectionDialogState();
}

class _PaymentMethodSelectionDialogState
    extends State<PaymentMethodSelectionDialog> {
  bool _isLoading = true;
  String? _errorMessage;
  bool _isOfflineError = false;
  bool _isSyncRequired = false;
  List<int> _pendingProductIds = const [];
  List<int> _pendingModifierIds = const [];
  List<int> _pendingModifierSetIds = const [];
  bool _hasModifierChanges = false;
  bool _isUpdating = false;
  List<Map<String, dynamic>> _methods = const [];
  String? _selectedName;

  // Split payment state
  bool _isSplitMode = false;
  int? _activeKeypadLineIndex;
  final List<_SplitPaymentLine> _splitLines = [];

  // Locally synchronized points redemption conversion (100 Points = ₹X)
  double _pointsRedeemAmount = SettingsService.defaultPointsRedeemAmount;
  bool _customerCreditsEnabled = SettingsService.instance.cachedCustomerCreditsEnabled;
  bool _customerPointsEnabled = SettingsService.instance.cachedCustomerPointsEnabled;

  @override
  void initState() {
    super.initState();
    _pointsRedeemAmount = SettingsService.instance.cachedPointsRedeemAmount;
    _loadSyncedPointsSettings();
    _loadPosPaymentMethods();
  }

  Future<void> _loadSyncedPointsSettings() async {
    final cfg = await SettingsService.instance.getPointsSettings();
    if (!mounted) return;
    if ((cfg.redeemAmount - _pointsRedeemAmount).abs() > 0.001) {
      setState(() {
        _pointsRedeemAmount = cfg.redeemAmount;
      });
    }
  }

  Future<void> _handleUpdateProduct() async {
    if (_isUpdating) return;
    setState(() {
      _isUpdating = true;
    });

    try {
      final success = await ProductCatalog.instance.syncUpdatedProducts(
        _pendingProductIds,
        modifierIds: _pendingModifierIds,
        modifierSetIds: _pendingModifierSetIds,
        syncModifiersToo: _hasModifierChanges,
      );
      if (!mounted) return;
      if (success) {
        setState(() {
          _isUpdating = false;
          _isSyncRequired = false;
          _errorMessage = null;
          _isOfflineError = false;
        });
        Navigator.of(context).pop();
        await showProductUpdateSuccessDialog(
          context,
          actionTitle: 'Complete Order',
        );
      } else {
        ApiErrorToaster.show(context);
        setState(() {
          _isUpdating = false;
          _isOfflineError = false;
          _errorMessage = ApiErrorHelper.standardErrorMessage;
        });
      }
    } catch (e) {
      if (!mounted) return;
      final err = ApiErrorHelper.fromException(e);
      ApiErrorToaster.showIfStandardFailure(context, result: err);
      setState(() {
        _isUpdating = false;
        _isOfflineError = err['offline'] == true;
        _errorMessage = err['message']?.toString();
      });
    }
  }

  @override
  void dispose() {
    for (final line in _splitLines) {
      line.dispose();
    }
    super.dispose();
  }

  static bool _isCreditsMethod(Map<String, dynamic> method) {
    final code = method['code']?.toString().toLowerCase().trim() ?? '';
    final name = method['name']?.toString().toLowerCase().trim() ?? '';
    return code == 'credits' || name == 'credits' || name == 'credit balance';
  }

  static bool _isCreditsLine(_SplitPaymentLine line) {
    final name = line.method.trim().toLowerCase();
    return name == 'credits' || name == 'credit balance';
  }

  static bool _isPointsMethod(Map<String, dynamic> method) {
    final code = method['code']?.toString().toLowerCase().trim() ?? '';
    final name = method['name']?.toString().toLowerCase().trim() ?? '';
    return code == 'points' ||
        name == 'points' ||
        name == 'point' ||
        name == 'customer points' ||
        name == 'loyalty points';
  }

  static bool _isPointsLine(_SplitPaymentLine line) {
    final name = line.method.trim().toLowerCase();
    return name == 'points' ||
        name == 'point' ||
        name == 'customer points' ||
        name == 'loyalty points';
  }

  void _applyMethods(List<Map<String, dynamic>> list) {
    final processed = List<Map<String, dynamic>>.from(list);
    if (widget.customerId == null || !_customerCreditsEnabled) {
      processed.removeWhere(_isCreditsMethod);
    }
    if (widget.customerId == null || !_customerPointsEnabled) {
      processed.removeWhere(_isPointsMethod);
    }

    if (widget.customerId != null) {
      if (_customerCreditsEnabled) {
        final creditsIdx = processed.indexWhere(_isCreditsMethod);
        if (creditsIdx == -1) {
          processed.insert(0, {
            'id': -999,
            'name': 'Credits',
            'code': 'credits',
            'channel': 'POS',
          });
        }
      }

      if (_customerPointsEnabled) {
        // Place Points directly below Credits when Credits is enabled, or at top otherwise
        final existingPtsIdx = processed.indexWhere(_isPointsMethod);
        final Map<String, dynamic> pointsEntry = existingPtsIdx != -1
            ? processed.removeAt(existingPtsIdx)
            : {
                'id': -998,
                'name': 'Points',
                'code': 'points',
                'channel': 'POS',
              };
        final creditsIdx = _customerCreditsEnabled
            ? processed.indexWhere(_isCreditsMethod)
            : -1;
        processed.insert(creditsIdx >= 0 ? creditsIdx + 1 : 0, pointsEntry);
      }
    }

    String? defaultSelection = _selectedName;
    if (widget.customerId != null && _customerCreditsEnabled) {
      final creditsItem = processed.firstWhere(
        _isCreditsMethod,
        orElse: () => const {},
      );
      if (creditsItem.isNotEmpty) {
        defaultSelection = creditsItem['name']?.toString() ?? 'Credits';
      }
    }
    if (defaultSelection != null &&
        !processed.any((m) => m['name']?.toString() == defaultSelection)) {
      defaultSelection = null;
    }

    setState(() {
      _methods = processed;
      _selectedName = defaultSelection;
      _isLoading = false;
    });
  }

  Future<void> _loadPosPaymentMethods({bool forceRefresh = false}) async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _isOfflineError = false;
      _isSyncRequired = false;
    });

    if (widget.preLoadCheck != null) {
      try {
        await widget.preLoadCheck!();
        if (!mounted) return;
        _isSyncRequired = false;
      } on RegisterClosedPreCheckException {
        if (!mounted) return;
        final nav = Navigator.of(context);
        final hostCtx = nav.context;
        nav.pop();
        if (hostCtx.mounted) {
          await RegisterClosedDialog.showSetupPrompt(hostCtx);
        }
        return;
      } on InsufficientStockPreCheckException catch (e) {
        if (!mounted) return;
        final nav = Navigator.of(context);
        final hostCtx = nav.context;
        nav.pop();
        if (hostCtx.mounted) {
          await showOutOfStockDialog(
            hostCtx,
            message: e.message,
            insufficientItems: e.insufficientItems,
          );
        }
        return;
      } on ProductSyncRequiredException catch (e) {
        if (!mounted) return;
        setState(() {
          _methods = const [];
          _selectedName = null;
          _isLoading = false;
          _isSyncRequired = true;
          _isOfflineError = false;
          _pendingProductIds = e.pendingProductIds;
          _pendingModifierIds = e.pendingModifierIds;
          _pendingModifierSetIds = e.pendingModifierSetIds;
          _hasModifierChanges = e.hasModifierUpdates;
          _errorMessage = e.message;
        });
        return;
      } catch (e) {
        if (!mounted) return;
        final msg = e.toString().replaceFirst(RegExp(r'^Exception:\s*'), '');
        final isSync = msg.toLowerCase().contains('out of sync') ||
            msg.toLowerCase().contains('updated in the admin panel');
        final err = isSync ? null : ApiErrorHelper.fromException(e);
        final sanitized = isSync
            ? msg
            : (err!['message']?.toString() ??
                ApiErrorHelper.standardErrorMessage);
        if (!isSync) {
          ApiErrorToaster.showIfStandardFailure(
            context,
            result: err,
            message: sanitized,
          );
        }
        setState(() {
          _methods = const [];
          _selectedName = null;
          _isLoading = false;
          _isSyncRequired = isSync;
          _isOfflineError = !isSync && (err?['offline'] == true);
          _errorMessage = sanitized;
        });
        return;
      }
    }

    if (widget.customerId != null) {
      final flags = await Future.wait<bool>([
        SettingsService.instance.getCustomerCreditsEnabled(),
        SettingsService.instance.getCustomerPointsEnabled(),
      ]);
      if (!mounted) return;
      _customerCreditsEnabled = flags[0];
      _customerPointsEnabled = flags[1];
    } else {
      _customerCreditsEnabled = false;
      _customerPointsEnabled = false;
    }

    if (!forceRefresh &&
        await SettingsService.instance.hasSyncedPaymentMethods(posOnly: true)) {
      final list = await SettingsService.instance.getLocalPaymentMethods(
        enabledOnly: true,
        channel: 'pos',
      );
      if (!mounted) return;
      _applyMethods(list);
      return;
    }

    final res = await SettingsService.instance.fetchPaymentMethodsWithStatus(
      enabledOnly: true,
      channel: 'pos',
    );
    if (!mounted) return;

    if (res['success'] == true) {
      final list = List<Map<String, dynamic>>.from(
        res['payment_methods'] as List<dynamic>? ?? const [],
      );
      await SettingsService.instance.saveSyncedPosPaymentMethods(list);
      if (!mounted) return;
      _applyMethods(list);
    } else {
      final isOffline = res['offline'] == true ||
          ApiErrorHelper.classifyResult(res) == ApiErrorKind.offline;
      ApiErrorToaster.showIfStandardFailure(context, result: res);
      setState(() {
        _methods = const [];
        _selectedName = null;
        _isLoading = false;
        _isOfflineError = isOffline;
        _errorMessage = ApiErrorHelper.sanitizeFailureMessage(
          res['message']?.toString(),
          isConnectivityError: isOffline,
        );
      });
    }
  }

  bool get _isCreditsSelected {
    if (_selectedName == null) return false;
    final match = _methods.firstWhere(
      (m) => m['name']?.toString() == _selectedName,
      orElse: () => const {},
    );
    return match.isNotEmpty && _isCreditsMethod(match);
  }

  bool get _hasInsufficientCreditsSingle {
    if (!_isCreditsSelected) return false;
    final avail = widget.customerCredits ?? 0.0;
    final needed = widget.grandTotal ?? 0.0;
    return avail < needed;
  }

  bool get _isPointsSelected {
    if (_selectedName == null) return false;
    final match = _methods.firstWhere(
      (m) => m['name']?.toString() == _selectedName,
      orElse: () => const {},
    );
    return match.isNotEmpty && _isPointsMethod(match);
  }

  int get _pointsRequiredForTotal {
    final total = widget.grandTotal ?? 0.0;
    if (total <= 0) return 0;
    return SettingsService.computePointsRequiredForCurrency(
      total,
      redeemAmount: _pointsRedeemAmount,
    );
  }

  bool get _hasInsufficientPointsSingle {
    if (!_isPointsSelected) return false;
    final total = widget.grandTotal ?? 0.0;
    if (total <= 0) return false;
    final avail = widget.customerPoints ?? 0;
    return avail <= 0 || avail < _pointsRequiredForTotal;
  }

  // ── Split Payment Helpers ─────────────────────────────────────

  void _onSplitLinesChanged() {
    if (mounted) setState(() {});
  }

  double get _splitTotalAllocated {
    return _splitLines.fold(0.0, (acc, line) => acc + line.amount);
  }

  double get _splitRemaining {
    final total = widget.grandTotal ?? 0.0;
    return (total * 100 - _splitTotalAllocated * 100).round() / 100;
  }

  bool get _isSplitSettled {
    return _splitRemaining.abs() < 0.005;
  }

  bool get _hasDuplicateMethods {
    final seen = <String>{};
    for (final line in _splitLines) {
      final m = line.method.trim().toLowerCase();
      if (seen.contains(m)) return true;
      seen.add(m);
    }
    return false;
  }

  bool _hasInvalidCreditLine() {
    for (final line in _splitLines) {
      if (_isCreditsLine(line)) {
        final avail = widget.customerCredits ?? 0.0;
        if (line.amount > avail + 0.005) {
          return true;
        }
      }
    }
    return false;
  }

  int _pointsUsedForLine(_SplitPaymentLine line) {
    if (!_isPointsLine(line)) return 0;
    if (line.points > 0) return line.points;
    return SettingsService.computePointsRequiredForCurrency(
      line.amount,
      redeemAmount: _pointsRedeemAmount,
    );
  }

  bool _hasInvalidPointsLine() {
    final avail = widget.customerPoints ?? 0;
    for (final line in _splitLines) {
      if (_isPointsLine(line)) {
        if (line.amount <= 0) return true;
        final pts = _pointsUsedForLine(line);
        if (pts <= 0 || pts > avail) {
          return true;
        }
      }
    }
    return false;
  }

  void _syncSplitAmountFromPoints(_SplitPaymentLine line) {
    if (line.isSyncing) return;
    line.isSyncing = true;
    final pts = line.points;
    if (pts <= 0) {
      line.controller.text = '';
    } else {
      final val = SettingsService.computePointsValueInCurrency(
        pts,
        redeemAmount: _pointsRedeemAmount,
      );
      line.controller.text = val.toStringAsFixed(2);
    }
    line.isSyncing = false;
    setState(() {});
  }

  void _syncSplitPointsFromAmount(_SplitPaymentLine line) {
    if (line.isSyncing || !_isPointsLine(line)) return;
    line.isSyncing = true;
    final amt = line.amount;
    if (amt <= 0) {
      line.pointsController.text = '';
    } else {
      final pts = SettingsService.computePointsRequiredForCurrency(
        amt,
        redeemAmount: _pointsRedeemAmount,
      );
      line.pointsController.text = pts.toString();
    }
    line.isSyncing = false;
  }

  void _applyMaxPointsToLine(_SplitPaymentLine line, int maxUsablePoints, double maxUsableCurrency) {
    if (maxUsablePoints <= 0 || maxUsableCurrency <= 0) return;
    line.isSyncing = true;
    line.pointsController.text = maxUsablePoints.toString();
    line.controller.text = maxUsableCurrency.toStringAsFixed(2);
    line.controller.selection =
        TextSelection.collapsed(offset: line.controller.text.length);
    line.isSyncing = false;
    setState(() {});
  }

  bool get _canConfirmSplit {
    if (_isLoading || _errorMessage != null || _methods.isEmpty) return false;
    if (_splitLines.length < 2) return false;
    if (_hasDuplicateMethods) return false;
    if (_hasInvalidCreditLine()) return false;
    if (_hasInvalidPointsLine()) return false;
    for (final line in _splitLines) {
      if (line.amount <= 0) return false;
    }
    return _isSplitSettled;
  }

  void _switchToSplitMode() {
    if (_isSplitMode) return;
    if (_splitLines.isEmpty && _methods.isNotEmpty) {
      final firstMethod =
          _selectedName ?? _methods.first['name']?.toString() ?? 'Cash';
      final secondMethodItem = _methods.firstWhere(
        (m) =>
            m['name']?.toString() != firstMethod &&
            !_isCreditsMethod(m) &&
            !_isPointsMethod(m),
        orElse: () => _methods.firstWhere(
          (m) => m['name']?.toString() != firstMethod,
          orElse: () => _methods.length > 1 ? _methods[1] : _methods.first,
        ),
      );
      final secondMethod = secondMethodItem['name']?.toString() ?? 'Card';

      final line1 = _SplitPaymentLine(
        method: firstMethod,
        initialAmount: 0.0,
      );
      line1.controller.addListener(() {
        _syncSplitPointsFromAmount(line1);
        _onSplitLinesChanged();
      });

      final line2 = _SplitPaymentLine(
        method: secondMethod,
        initialAmount: 0.0,
      );
      line2.controller.addListener(() {
        _syncSplitPointsFromAmount(line2);
        _onSplitLinesChanged();
      });

      _splitLines.addAll([line1, line2]);
    }
    setState(() => _isSplitMode = true);
  }

  void _addSplitLine() {
    final usedMethods =
        _splitLines.map((l) => l.method.trim().toLowerCase()).toSet();
    final nextMethodItem = _methods.firstWhere(
      (m) {
        final name = m['name']?.toString().trim() ?? '';
        if (_isCreditsMethod(m)) {
          return widget.customerId != null &&
              (widget.customerCredits ?? 0.0) > 0 &&
              !usedMethods.contains(name.toLowerCase());
        }
        if (_isPointsMethod(m)) {
          return widget.customerId != null &&
              (widget.customerPoints ?? 0) > 0 &&
              !usedMethods.contains(name.toLowerCase());
        }
        return !usedMethods.contains(name.toLowerCase());
      },
      orElse: () => _methods.first,
    );

    final nextMethod = nextMethodItem['name']?.toString() ?? 'Cash';
    final remaining = _splitRemaining;
    final initialAmt = remaining > 0 ? remaining : 0.0;

    final line = _SplitPaymentLine(
      method: nextMethod,
      initialAmount: initialAmt,
    );
    if (_isPointsLine(line) && initialAmt > 0) {
      _syncSplitPointsFromAmount(line);
    }
    line.controller.addListener(() {
      _syncSplitPointsFromAmount(line);
      _onSplitLinesChanged();
    });

    setState(() {
      _splitLines.add(line);
    });
  }

  void _removeSplitLine(int index) {
    if (_splitLines.length <= 2) return;
    setState(() {
      final line = _splitLines.removeAt(index);
      line.dispose();
    });
  }

  void _fillRemaining(_SplitPaymentLine line) {
    final current = line.amount;
    final remaining = _splitRemaining;
    var newAmt = current + remaining;
    if (_isPointsLine(line)) {
      final maxPtsAmt = SettingsService.computeMaxRedeemableCurrency(
        widget.customerPoints ?? 0,
        redeemAmount: _pointsRedeemAmount,
      );
      if (maxPtsAmt <= 0) return;
      if (newAmt > maxPtsAmt) newAmt = maxPtsAmt;
    }
    if (newAmt > 0) {
      line.controller.text = newAmt.toStringAsFixed(2);
      line.controller.selection =
          TextSelection.collapsed(offset: line.controller.text.length);
      _syncSplitPointsFromAmount(line);
      setState(() {});
    }
  }

  void _confirmSingle() {
    if (_selectedName == null ||
        _hasInsufficientCreditsSingle ||
        _hasInsufficientPointsSingle) {
      return;
    }
    Navigator.pop(
      context,
      PaymentSelectionResult(
        paymentMethod: _selectedName!,
        pointsUsed: _isPointsSelected ? _pointsRequiredForTotal : null,
      ),
    );
  }

  void _confirmSplit() {
    if (!_canConfirmSplit) return;
    final splitList = _splitLines.map((l) {
      final entry = <String, dynamic>{
        'payment_method': l.method,
        'amount': double.parse(l.amount.toStringAsFixed(2)),
      };
      if (_isPointsLine(l)) {
        entry['points_used'] = _pointsUsedForLine(l);
      }
      return entry;
    }).toList();

    Navigator.pop(
      context,
      PaymentSelectionResult(
        paymentMethod: 'Split',
        splitPayments: splitList,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final canConfirmSingle = !_isLoading &&
        _errorMessage == null &&
        _methods.isNotEmpty &&
        _selectedName != null &&
        !_hasInsufficientCreditsSingle &&
        !_hasInsufficientPointsSingle;

    final canConfirm = _isSplitMode ? _canConfirmSplit : canConfirmSingle;

    final metaParts = <String>[
      if (widget.orderNumber != null && widget.orderNumber!.trim().isNotEmpty)
        '#${widget.orderNumber!.trim()}',
      if (widget.subtitle != null && widget.subtitle!.trim().isNotEmpty)
        widget.subtitle!.trim(),
      if (widget.customerName != null && widget.customerName!.trim().isNotEmpty)
        widget.customerName!.trim(),
    ];

    final hasTotal = widget.grandTotal != null && widget.grandTotal! > 0;

    return Dialog(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 240),
        curve: Curves.easeOutCubic,
        constraints: BoxConstraints(
          maxWidth: _isSplitMode ? 540 : 440,
          maxHeight: _isSplitMode ? 680 : 580,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Container(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
              decoration: const BoxDecoration(
                color: Color(0xFFF8FAFC),
                borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
                border: Border(bottom: BorderSide(color: AppConstants.posBorder)),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 200),
                      child: Icon(
                        _isSplitMode
                            ? Icons.call_split_rounded
                            : Icons.payments_rounded,
                        key: ValueKey('pay_hdr_icon_$_isSplitMode'),
                        color: AppConstants.posGreen,
                        size: 22,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AnimatedSwitcher(
                          duration: const Duration(milliseconds: 200),
                          layoutBuilder: (current, previous) => Stack(
                            alignment: Alignment.centerLeft,
                            children: [...previous, ?current],
                          ),
                          child: Text(
                            _isSplitMode
                                ? 'Split Payment'
                                : 'Select Payment Type',
                            key: ValueKey('pay_hdr_title_$_isSplitMode'),
                            style: GoogleFonts.inter(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                        if (metaParts.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            metaParts.join('  •  '),
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (widget.grandTotal != null) ...[
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: AppConstants.posGreenLight,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppConstants.posGreenBorder),
                      ),
                      child: Text(
                        formatCurrency(widget.grandTotal!),
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posGreenDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ],
                ],
              ),
            ),

            // Mode Switcher (Single vs Split)
            if (hasTotal && !_isLoading && _errorMessage == null && _methods.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                child: Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _buildModeTab(
                          title: 'Single Payment',
                          icon: Icons.payment_rounded,
                          isSelected: !_isSplitMode,
                          onTap: () => setState(() => _isSplitMode = false),
                        ),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: _buildModeTab(
                          title: 'Split Payment',
                          icon: Icons.call_split_rounded,
                          isSelected: _isSplitMode,
                          onTap: _switchToSplitMode,
                        ),
                      ),
                    ],
                  ),
                ),
              ),

            // Body (smooth transition between Single and Split Payment)
            Flexible(
              child: AnimatedSize(
                duration: const Duration(milliseconds: 240),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 240),
                    reverseDuration: const Duration(milliseconds: 180),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, animation) {
                      final keyStr = child.key is ValueKey<String>
                          ? (child.key as ValueKey<String>).value
                          : '';
                      final begin = keyStr == 'pay_body_split'
                          ? const Offset(0.03, 0)
                          : const Offset(-0.03, 0);
                      return FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: begin,
                            end: Offset.zero,
                          ).animate(animation),
                          child: child,
                        ),
                      );
                    },
                    child: KeyedSubtree(
                      key: ValueKey(
                        _isLoading
                            ? 'pay_body_loading'
                            : (_errorMessage != null
                                ? 'pay_body_error'
                                : (_methods.isEmpty
                                    ? 'pay_body_empty'
                                    : (_isSplitMode
                                        ? 'pay_body_split'
                                        : 'pay_body_single'))),
                      ),
                      child: _buildBody(),
                    ),
                  ),
                ),
              ),
            ),

            // Footer
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              decoration: const BoxDecoration(
                border: Border(top: BorderSide(color: AppConstants.posBorder)),
              ),
              child: Wrap(
                alignment: WrapAlignment.end,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                runSpacing: 8,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, null),
                    child: Text(
                      'Cancel',
                      style: GoogleFonts.inter(
                        color: AppConstants.posTextMedium,
                        fontWeight: FontWeight.w600,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: canConfirm
                        ? (_isSplitMode ? _confirmSplit : _confirmSingle)
                        : null,
                    icon: Icon(
                      _isSplitMode
                          ? Icons.check_circle_outline_rounded
                          : Icons.check_circle_rounded,
                      size: 18,
                    ),
                    label: Text(
                      _isSplitMode
                          ? (widget.grandTotal != null
                              ? 'Confirm Split Payment (${formatCurrency(widget.grandTotal!)})'
                              : 'Confirm Split Payment')
                          : 'Confirm & Complete',
                      style: GoogleFonts.inter(
                        fontWeight: FontWeight.w700,
                        fontSize: 13.5,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppConstants.posGreen,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFFE2E8F0),
                      disabledForegroundColor: const Color(0xFF94A3B8),
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 12),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildModeTab({
    required String title,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.06),
                    blurRadius: 4,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: isSelected
                  ? AppConstants.posGreenDark
                  : const Color(0xFF64748B),
            ),
            const SizedBox(width: 6),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                  color: isSelected
                      ? AppConstants.posTextDark
                      : const Color(0xFF64748B),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: AppConstants.posGreen),
            const SizedBox(height: 14),
            Text(
              'Loading configured POS payment types…',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: AppConstants.posTextMedium,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
      );
    }

    if (_errorMessage != null) {
      final isOffline = _isOfflineError;
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: isOffline ? const Color(0xFFFEF3C7) : const Color(0xFFFEF2F2),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isOffline ? const Color(0xFFFDE68A) : const Color(0xFFFECACA),
          ),
        ),
        child: Column(
          children: [
            Icon(
              _isSyncRequired
                  ? Icons.sync_rounded
                  : (isOffline ? Icons.wifi_off_rounded : Icons.error_outline_rounded),
              color: _isSyncRequired
                  ? AppConstants.posGreen
                  : (isOffline ? const Color(0xFFD97706) : const Color(0xFFDC2626)),
              size: 28,
            ),
            const SizedBox(height: 10),
            Text(
              _isSyncRequired
                  ? 'Product Update Required'
                  : (isOffline ? 'Connection Error' : 'Could Not Load Payment Types'),
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: _isSyncRequired
                    ? AppConstants.posTextDark
                    : (isOffline ? const Color(0xFF92400E) : const Color(0xFF991B1B)),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(height: 6),
            Text(
              _errorMessage!,
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                color: _isSyncRequired
                    ? AppConstants.posTextMedium
                    : (isOffline ? const Color(0xFF78350F) : const Color(0xFFB91C1C)),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(height: 12),
            _isSyncRequired
                ? ElevatedButton.icon(
                    onPressed: _isUpdating ? null : _handleUpdateProduct,
                    icon: _isUpdating
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.sync_rounded, size: 16, color: Colors.white),
                    label: Text(_isUpdating ? 'Updating…' : 'Update Product'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppConstants.posGreen,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 10,
                      ),
                    ),
                  )
                : OutlinedButton.icon(
                    onPressed: () => _loadPosPaymentMethods(forceRefresh: true),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Retry'),
                  ),
          ],
        ),
      );
    }

    if (_methods.isEmpty) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFFFFFBEB),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: const Color(0xFFFDE68A)),
        ),
        child: Column(
          children: [
            const Icon(Icons.warning_amber_rounded,
                color: Color(0xFFD97706), size: 30),
            const SizedBox(height: 10),
            Text(
              'No POS Payment Types Configured',
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: const Color(0xFF92400E),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(height: 6),
            Text(
              'No enabled payment types are assigned to POS in Admin Panel → Payment Configuration. Please enable a POS or Both payment type first.',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                color: const Color(0xFF78350F),
                height: 1.4,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => _loadPosPaymentMethods(forceRefresh: true),
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Refresh'),
            ),
          ],
        ),
      );
    }

    if (_isSplitMode) {
      return _buildSplitPaymentBody();
    }

    return _buildSinglePaymentBody();
  }

  // ── Single Payment View ────────────────────────────────────────

  Widget _buildSinglePaymentBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Choose how the customer paid for this order:',
          style: GoogleFonts.inter(
            fontSize: 12.5,
            fontWeight: FontWeight.w600,
            color: AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 12),
        for (var i = 0; i < _methods.length; i++) ...[
          if (i > 0) const SizedBox(height: 8),
          _buildMethodTile(_methods[i]),
        ],
        if (_isPointsSelected) ...[
          const SizedBox(height: 14),
          _buildSinglePointsConversionPanel(),
        ],
        if (_hasInsufficientCreditsSingle) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFFECACA)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  color: Color(0xFFDC2626),
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Insufficient Credits',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF991B1B),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Customer has ${formatCurrency(widget.customerCredits ?? 0.0)}, but order payable total is ${formatCurrency(widget.grandTotal ?? 0.0)}. Payment with credits cannot proceed until credits are topped up, or use Split Payment to pay the rest with Cash/Card.',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: const Color(0xFFB91C1C),
                          height: 1.35,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
        if (_hasInsufficientPointsSingle) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: const Color(0xFFFECACA)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.error_outline_rounded,
                  color: Color(0xFFDC2626),
                  size: 20,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Insufficient Points',
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF991B1B),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Customer has ${widget.customerPoints ?? 0} Points (${formatCurrency(SettingsService.computePointsValueInCurrency(widget.customerPoints ?? 0, redeemAmount: _pointsRedeemAmount))}), but $_pointsRequiredForTotal Points are required for ${formatCurrency(widget.grandTotal ?? 0.0)}. Use Split Payment to pay partially with Points and the remaining balance with Cash/Card.',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: const Color(0xFFB91C1C),
                          height: 1.35,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSinglePointsConversionPanel() {
    final availablePoints = widget.customerPoints ?? 0;
    final redeemableAmt = SettingsService.computePointsValueInCurrency(
      availablePoints,
      redeemAmount: _pointsRedeemAmount,
    );
    final rateDisplay = _pointsRedeemAmount % 1 == 0
        ? _pointsRedeemAmount.toStringAsFixed(0)
        : _pointsRedeemAmount.toStringAsFixed(2);
    final reqPoints = _pointsRequiredForTotal;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFBFDBFE)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.stars_rounded, size: 17, color: Color(0xFF2563EB)),
                    const SizedBox(width: 6),
                    Text(
                      'Customer Points Redemption',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF1E3A8A),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
                Text(
                  '100 Points = ₹$rateDisplay',
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF2563EB),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text(
                  'Available: $availablePoints Points',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                Text(
                  'Redeemable: ${formatCurrency(redeemableAmt)}',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: const Color(0xFF1D4ED8),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
          if ((widget.grandTotal ?? 0) > 0) ...[
            const SizedBox(height: 4),
            Text(
              'Points required for ${formatCurrency(widget.grandTotal!)}: $reqPoints Points',
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: _hasInsufficientPointsSingle
                    ? const Color(0xFFDC2626)
                    : AppConstants.posGreenDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildMethodTile(Map<String, dynamic> method) {
    final name = method['name']?.toString().trim() ?? '';
    final code = method['code']?.toString().trim() ?? '';
    final isSelected = _selectedName == name;
    final isCredits = _isCreditsMethod(method);
    final isPoints = _isPointsMethod(method);
    final availableCredits = widget.customerCredits ?? 0.0;
    final availablePoints = widget.customerPoints ?? 0;
    final redeemablePointsAmt = SettingsService.computePointsValueInCurrency(
      availablePoints,
      redeemAmount: _pointsRedeemAmount,
    );
    final total = widget.grandTotal ?? 0.0;
    final isCreditsInsufficient = isCredits && availableCredits < total;
    final isPointsInsufficient =
        isPoints && total > 0 && (availablePoints <= 0 || availablePoints < _pointsRequiredForTotal);
    final isSelectedInvalid =
        (isCredits && isCreditsInsufficient) || (isPoints && isPointsInsufficient);

    return InkWell(
      onTap: () => setState(() => _selectedName = name),
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: isSelected
              ? (isSelectedInvalid
                  ? const Color(0xFFFEF2F2)
                  : AppConstants.posGreenLight)
              : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: isSelected
                ? (isSelectedInvalid
                    ? const Color(0xFFEF4444)
                    : AppConstants.posGreen)
                : const Color(0xFFE2E8F0),
            width: isSelected ? 1.8 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                color: isSelected
                    ? (isSelectedInvalid
                        ? const Color(0xFFFEE2E2)
                        : AppConstants.posGreen.withValues(alpha: 0.16))
                    : const Color(0xFFF1F5F9),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(
                iconForPaymentMethod(code: code, name: name),
                size: 20,
                color: isSelected
                    ? (isSelectedInvalid
                        ? const Color(0xFFDC2626)
                        : AppConstants.posGreenDark)
                    : const Color(0xFF475569),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Text(
                        name,
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: isSelected
                              ? (isSelectedInvalid
                                  ? const Color(0xFF991B1B)
                                  : AppConstants.posGreenDark)
                              : AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      if (isCredits && isCreditsInsufficient) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEE2E2),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFFFECACA)),
                          ),
                          child: Text(
                            'Insufficient',
                            style: GoogleFonts.inter(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFFDC2626),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      ],
                      if (isPoints && isPointsInsufficient) ...[
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFEE2E2),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: const Color(0xFFFECACA)),
                          ),
                          child: Text(
                            'Insufficient Pts',
                            style: GoogleFonts.inter(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFFDC2626),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ),
                      ],
                    ],
                  ),
                  if (isCredits) ...[
                    const SizedBox(height: 2),
                    Text(
                      'Available: ${formatCurrency(availableCredits)}',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: isCreditsInsufficient
                            ? const Color(0xFFDC2626)
                            : AppConstants.posTextMedium,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                  if (isPoints) ...[
                    const SizedBox(height: 2),
                    Text(
                      'Available: $availablePoints pts (${formatCurrency(redeemablePointsAmt)})',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: isPointsInsufficient
                            ? const Color(0xFFDC2626)
                            : const Color(0xFF2563EB),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ],
              ),
            ),
            Icon(
              isSelected
                  ? Icons.radio_button_checked_rounded
                  : Icons.radio_button_unchecked_rounded,
              color: isSelected
                  ? (isSelectedInvalid
                      ? const Color(0xFFDC2626)
                      : AppConstants.posGreen)
                  : const Color(0xFFCBD5E1),
              size: 22,
            ),
          ],
        ),
      ),
    );
  }

  // ── Split Payment View ────────────────────────────────────────

  Widget _buildSplitPaymentBody() {
    final grandTotal = widget.grandTotal ?? 0.0;
    final totalAllocated = _splitTotalAllocated;
    final remaining = _splitRemaining;
    final isSettled = _isSplitSettled;
    final isOverpaid = remaining < -0.005;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Balance Summary Card
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: isSettled
                ? const Color(0xFFF0FDF4)
                : (isOverpaid
                    ? const Color(0xFFFEF2F2)
                    : const Color(0xFFFFFBEB)),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSettled
                  ? const Color(0xFFBBF7D0)
                  : (isOverpaid
                      ? const Color(0xFFFECACA)
                      : const Color(0xFFFDE68A)),
            ),
          ),
          child: Column(
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  _buildSummaryCol(
                    label: 'Total Payable',
                    value: formatCurrency(grandTotal),
                    color: AppConstants.posTextDark,
                  ),
                  _buildSummaryCol(
                    label: 'Total Allocated',
                    value: formatCurrency(totalAllocated),
                    color: isOverpaid
                        ? const Color(0xFFDC2626)
                        : (isSettled
                            ? AppConstants.posGreenDark
                            : const Color(0xFF2563EB)),
                  ),
                  _buildSummaryCol(
                    label: isSettled
                        ? 'Status'
                        : (isOverpaid ? 'Overpaid' : 'Remaining'),
                    value: isSettled
                        ? 'Settled ✓'
                        : (isOverpaid
                            ? formatCurrency(-remaining)
                            : formatCurrency(remaining)),
                    color: isSettled
                        ? AppConstants.posGreenDark
                        : (isOverpaid
                            ? const Color(0xFFDC2626)
                            : const Color(0xFFD97706)),
                    isBold: true,
                  ),
                ],
              ),
              if (!isSettled) ...[
                const SizedBox(height: 8),
                Text(
                  isOverpaid
                      ? 'Total payments exceed bill by ${formatCurrency(-remaining)}. Please reduce amount.'
                      : 'Allocate remaining ${formatCurrency(remaining)} to complete this split order.',
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: isOverpaid
                        ? const Color(0xFFB91C1C)
                        : const Color(0xFF92400E),
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),

        const SizedBox(height: 16),

        if (_hasDuplicateMethods) ...[
          Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xFFFEF2F2),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: const Color(0xFFFECACA)),
            ),
            child: Row(
              children: [
                const Icon(Icons.warning_amber_rounded,
                    color: Color(0xFFDC2626), size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Duplicate payment method selected. Please use distinct methods for each split tender.',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFFB91C1C),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ],
            ),
          ),
        ],

        // Split Tender Lines
        for (var i = 0; i < _splitLines.length; i++) ...[
          if (i > 0) const SizedBox(height: 10),
          _buildSplitLineCard(i, _splitLines[i]),
        ],

        const SizedBox(height: 14),

        // Add Tender Line Button
        OutlinedButton.icon(
          onPressed: _addSplitLine,
          icon: const Icon(Icons.add_circle_outline_rounded, size: 18),
          label: Text(
            remaining > 0.005
                ? 'Add Payment Method (${formatCurrency(remaining)} remaining)'
                : 'Add Another Payment Method',
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: AppConstants.posGreen,
            side: const BorderSide(color: AppConstants.posGreen, width: 1.2),
            padding: const EdgeInsets.symmetric(vertical: 12),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(10),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSummaryCol({
    required String label,
    required String value,
    required Color color,
    bool isBold = false,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: const Color(0xFF64748B),
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: GoogleFonts.inter(
            fontSize: 14,
            fontWeight: isBold ? FontWeight.w800 : FontWeight.w700,
            color: color,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ],
    );
  }

  Future<void> _openSplitAmountKeypad(
    int index,
    _SplitPaymentLine line,
  ) async {
    final otherSum = _splitTotalAllocated - line.amount;
    final grandTotal = widget.grandTotal ?? 0.0;
    final availableForLine = (grandTotal - otherSum).clamp(0.0, grandTotal);
    setState(() => _activeKeypadLineIndex = index);

    final nextAmount = await showRightSideAmountKeypadDialog(
      context: context,
      title: 'Tender ${index + 1} • ${line.method}',
      initialAmount: line.amount,
      remainingToFill: availableForLine > 0.005 ? availableForLine : null,
      totalPayable: grandTotal > 0 ? grandTotal : null,
    );

    if (!mounted) return;
    setState(() {
      _activeKeypadLineIndex = null;
      if (nextAmount != null) {
        line.controller.text =
            nextAmount > 0 ? nextAmount.toStringAsFixed(2) : '';
        if (_isPointsLine(line)) {
          _syncSplitPointsFromAmount(line);
        }
      }
    });
  }

  Widget _buildSplitLineCard(int index, _SplitPaymentLine line) {
    final isCredits = _isCreditsLine(line);
    final isPoints = _isPointsLine(line);
    final availableCredits = widget.customerCredits ?? 0.0;
    final availablePoints = widget.customerPoints ?? 0;
    final maxPointsCurrency = SettingsService.computeMaxRedeemableCurrency(
      availablePoints,
      redeemAmount: _pointsRedeemAmount,
    );
    final linePointsUsed = _pointsUsedForLine(line);
    final isCreditsExceeded = isCredits && line.amount > availableCredits + 0.005;
    final isPointsExceeded =
        isPoints && line.amount > 0 && linePointsUsed > availablePoints;
    final remaining = _splitRemaining;
    final canFillRemaining = remaining > 0.005;
    final isKeypadActive = _activeKeypadLineIndex == index;

    final maxCapCurrency = (line.amount + remaining)
        .clamp(0.0, maxPointsCurrency);
    final maxUsablePts = maxCapCurrency <= 0
        ? 0
        : availablePoints.clamp(
            0,
            SettingsService.computePointsRequiredForCurrency(
              maxCapCurrency,
              redeemAmount: _pointsRedeemAmount,
            ),
          );
    final maxUsableCurrency = SettingsService.computePointsValueInCurrency(
      maxUsablePts,
      redeemAmount: _pointsRedeemAmount,
    );

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: (isCreditsExceeded || isPointsExceeded)
              ? const Color(0xFFFCA5A5)
              : (isKeypadActive
                  ? AppConstants.posGreen
                  : const Color(0xFFE2E8F0)),
          width: isKeypadActive ? 1.6 : 1.0,
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x08000000),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Row 1: Index badge + Payment Method Dropdown + Remove button
          Row(
            children: [
              Container(
                width: 28,
                height: 28,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: AppConstants.posGreenLight,
                  shape: BoxShape.circle,
                  border: Border.all(color: AppConstants.posGreenBorder),
                ),
                child: Text(
                  '${index + 1}',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posGreenDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<String>(
                  key: ValueKey('split_method_dropdown_$index'),
                  value: _methods.any((m) => m['name']?.toString() == line.method)
                      ? line.method
                      : (_methods.isNotEmpty
                          ? _methods.first['name']?.toString()
                          : null),
                  isExpanded: true,
                  dropdownColor: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  icon: const Icon(
                    Icons.keyboard_arrow_down_rounded,
                    color: Color(0xFF475569),
                  ),
                  decoration: InputDecoration(
                    labelText: 'Payment Method',
                    labelStyle: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF64748B),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    isDense: true,
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(
                        color: AppConstants.posGreen,
                        width: 1.5,
                      ),
                    ),
                    filled: true,
                    fillColor: const Color(0xFFF8FAFC),
                  ),
                  items: _methods.map((m) {
                    final name = m['name']?.toString().trim() ?? '';
                    final code = m['code']?.toString().trim() ?? '';
                    final isCred = _isCreditsMethod(m);
                    final isPts = _isPointsMethod(m);
                    return DropdownMenuItem<String>(
                      value: name,
                      child: Row(
                        children: [
                          Icon(
                            iconForPaymentMethod(code: code, name: name),
                            size: 17,
                            color: AppConstants.posGreenDark,
                          ),
                          const SizedBox(width: 9),
                          Expanded(
                            child: Text(
                              isCred
                                  ? '$name (${formatCurrency(availableCredits)})'
                                  : (isPts
                                      ? '$name ($availablePoints pts)'
                                      : name),
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    );
                  }).toList(),
                  onChanged: (val) {
                    if (val != null && val != line.method) {
                      setState(() {
                        line.method = val;
                        if (_isPointsLine(line)) {
                          _syncSplitPointsFromAmount(line);
                        }
                      });
                    }
                  },
                ),
              ),
              if (_splitLines.length > 2) ...[
                const SizedBox(width: 6),
                IconButton(
                  icon: const Icon(
                    Icons.delete_outline_rounded,
                    color: Color(0xFFEF4444),
                    size: 20,
                  ),
                  tooltip: 'Remove tender',
                  onPressed: () => _removeSplitLine(index),
                ),
              ],
            ],
          ),

          const SizedBox(height: 12),

          // Row 2: Custom Keypad Amount Input (system keyboard suppressed) + Fill helper
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  key: ValueKey('split_amount_field_$index'),
                  controller: line.controller,
                  focusNode: line.focusNode,
                  readOnly: true,
                  showCursor: false,
                  enableInteractiveSelection: false,
                  keyboardType: TextInputType.none,
                  onTap: () => _openSplitAmountKeypad(index, line),
                  textAlign: TextAlign.end,
                  style: GoogleFonts.inter(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posTextDark,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  decoration: InputDecoration(
                    labelText: 'Amount',
                    labelStyle: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: isKeypadActive
                          ? AppConstants.posGreenDark
                          : const Color(0xFF64748B),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    prefixText: '₹ ',
                    prefixStyle: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF64748B),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    suffixIcon: Icon(
                      Icons.dialpad_rounded,
                      size: 18,
                      color: isKeypadActive
                          ? AppConstants.posGreen
                          : const Color(0xFF64748B),
                    ),
                    hintText: '0.00',
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFFCBD5E1)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide(
                        color: isKeypadActive
                            ? AppConstants.posGreen
                            : const Color(0xFFCBD5E1),
                        width: isKeypadActive ? 1.5 : 1.0,
                      ),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(
                        color: AppConstants.posGreen,
                        width: 1.6,
                      ),
                    ),
                    filled: true,
                    fillColor: isKeypadActive
                        ? const Color(0xFFF0FDF4)
                        : const Color(0xFFF8FAFC),
                  ),
                ),
              ),
              if (canFillRemaining && line.amount == 0 && !isPoints) ...[
                const SizedBox(width: 10),
                InkWell(
                  onTap: () => _fillRemaining(line),
                  borderRadius: BorderRadius.circular(9),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: AppConstants.posGreenBorder),
                    ),
                    child: Text(
                      '+ Fill Remaining (${formatCurrency(remaining)})',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posGreenDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ),
              ],
            ],
          ),

          // Points Conversion & Partial Redemption Row in Split Mode
          if (isPoints) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0xFFBFDBFE)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Available: $availablePoints pts (${formatCurrency(SettingsService.computePointsValueInCurrency(availablePoints, redeemAmount: _pointsRedeemAmount))})',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF1D4ED8),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          '100 Points = ${formatCurrency(_pointsRedeemAmount)}',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            color: const Color(0xFF475569),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 110,
                    child: TextFormField(
                      controller: line.pointsController,
                      focusNode: line.pointsFocusNode,
                      keyboardType: TextInputType.number,
                      inputFormatters: [
                        FilteringTextInputFormatter.digitsOnly,
                      ],
                      textAlign: TextAlign.end,
                      onChanged: (_) => _syncSplitAmountFromPoints(line),
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      decoration: InputDecoration(
                        hintText: 'Points',
                        suffixText: ' pts',
                        suffixStyle: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: const Color(0xFF64748B),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 7),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(6),
                          borderSide:
                              const BorderSide(color: Color(0xFF93C5FD)),
                        ),
                        filled: true,
                        fillColor: Colors.white,
                      ),
                    ),
                  ),
                  if (maxUsablePts > 0 && linePointsUsed != maxUsablePts) ...[
                    const SizedBox(width: 6),
                    InkWell(
                      onTap: () => _applyMaxPointsToLine(
                          line, maxUsablePts, maxUsableCurrency),
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFFDBEAFE),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: const Color(0xFF93C5FD)),
                        ),
                        child: Text(
                          'Use Max ($maxUsablePts)',
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF1D4ED8),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],

          // Line Helpers & Validation Messages
          if (isCreditsExceeded || isPointsExceeded) ...[
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                if (isCreditsExceeded)
                  Flexible(
                    child: Text(
                      'Exceeds credit balance (${formatCurrency(availableCredits)})',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFFDC2626),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                if (isPointsExceeded)
                  Flexible(
                    child: Text(
                      'Requires $linePointsUsed pts (Available: $availablePoints pts)',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFFDC2626),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Opens a custom numeric keypad drawer sliding smoothly in from the right edge.
/// Suppresses native system keyboards and selection UI completely.
Future<double?> showRightSideAmountKeypadDialog({
  required BuildContext context,
  required String title,
  required double initialAmount,
  double? remainingToFill,
  double? totalPayable,
}) {
  return showGeneralDialog<double>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'Close numeric keypad',
    barrierColor: Colors.black.withValues(alpha: 0.25),
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (ctx, animation, secondaryAnimation) => Align(
      alignment: Alignment.centerRight,
      child: _RightSideAmountKeypadPanel(
        title: title,
        initialAmount: initialAmount,
        remainingToFill: remainingToFill,
        totalPayable: totalPayable,
      ),
    ),
    transitionBuilder: (ctx, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(1.0, 0.0),
          end: Offset.zero,
        ).animate(curved),
        child: FadeTransition(
          opacity: curved,
          child: child,
        ),
      );
    },
  );
}

class _RightSideAmountKeypadPanel extends StatefulWidget {
  final String title;
  final double initialAmount;
  final double? remainingToFill;
  final double? totalPayable;

  const _RightSideAmountKeypadPanel({
    required this.title,
    required this.initialAmount,
    this.remainingToFill,
    this.totalPayable,
  });

  @override
  State<_RightSideAmountKeypadPanel> createState() =>
      _RightSideAmountKeypadPanelState();
}

class _RightSideAmountKeypadPanelState
    extends State<_RightSideAmountKeypadPanel> {
  late String _rawValue;
  bool _isFirstInput = true;

  @override
  void initState() {
    super.initState();
    _rawValue =
        widget.initialAmount > 0 ? widget.initialAmount.toStringAsFixed(2) : '';
  }

  void _onKey(String key) {
    setState(() {
      _rawValue = CustomNumericKeypad.appendKey(
        _rawValue,
        key,
        isFirstInput: _isFirstInput,
        maxDecimalPlaces: 2,
      );
      _isFirstInput = false;
    });
  }

  void _onBackspace() {
    setState(() {
      _rawValue = CustomNumericKeypad.handleBackspace(_rawValue);
      _isFirstInput = false;
    });
  }

  void _onClear() {
    setState(() {
      _rawValue = '';
      _isFirstInput = false;
    });
  }

  void _setAmount(double value) {
    setState(() {
      _rawValue = value > 0 ? value.toStringAsFixed(2) : '';
      _isFirstInput = true;
    });
  }

  void _apply() {
    final parsed = double.tryParse(_rawValue.trim()) ?? 0.0;
    Navigator.of(context).pop(parsed < 0 ? 0.0 : parsed);
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.sizeOf(context).width;
    final panelWidth = (screenWidth * 0.92).clamp(280.0, 340.0);
    final displayText = _rawValue.isEmpty ? '0.00' : _rawValue;

    return Material(
      color: Colors.transparent,
      child: Container(
        key: const Key('split_amount_keypad_dialog'),
        width: panelWidth,
        margin: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppConstants.posBorder),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.16),
              blurRadius: 24,
              offset: const Offset(-4, 6),
            ),
          ],
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: const Icon(
                      Icons.dialpad_rounded,
                      size: 18,
                      color: AppConstants.posGreenDark,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    color: AppConstants.posTextMedium,
                    onPressed: () => Navigator.of(context).pop(null),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 14,
                ),
                decoration: BoxDecoration(
                  color: const Color(0xFFF0FDF4),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: AppConstants.posGreen,
                    width: 1.5,
                  ),
                ),
                child: Row(
                  children: [
                    Text(
                      '₹',
                      style: GoogleFonts.inter(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posGreenDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        displayText,
                        key: const Key('split_amount_keypad_display'),
                        textAlign: TextAlign.end,
                        style: GoogleFonts.inter(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          color: _rawValue.isEmpty
                              ? const Color(0xFF94A3B8)
                              : AppConstants.posTextDark,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (widget.remainingToFill != null &&
                      widget.remainingToFill! > 0.005)
                    _QuickAmountChip(
                      label: 'Fill ${formatCurrency(widget.remainingToFill!)}',
                      onTap: () => _setAmount(widget.remainingToFill!),
                    ),
                  if (widget.totalPayable != null &&
                      widget.totalPayable! > 0.005 &&
                      (widget.remainingToFill == null ||
                          (widget.totalPayable! - widget.remainingToFill!)
                                  .abs() >
                              0.01))
                    _QuickAmountChip(
                      label: 'Bill ${formatCurrency(widget.totalPayable!)}',
                      onTap: () => _setAmount(widget.totalPayable!),
                    ),
                  _QuickAmountChip(
                    label: 'Clear',
                    onTap: _onClear,
                    isDestructive: true,
                  ),
                ],
              ),
              const SizedBox(height: 14),
              CustomNumericKeypad(
                allowDecimal: true,
                onKeyPress: _onKey,
                onBackspace: _onBackspace,
                onClear: _onClear,
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.of(context).pop(null),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppConstants.posTextMedium,
                        side: const BorderSide(color: Color(0xFFD1D5DB)),
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                      ),
                      child: Text(
                        'Cancel',
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.w600,
                          fontSize: 13.5,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: ElevatedButton.icon(
                      key: const Key('split_amount_keypad_apply'),
                      onPressed: _apply,
                      icon: const Icon(Icons.check_rounded, size: 18),
                      label: Text(
                        'Apply Amount',
                        style: GoogleFonts.inter(
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppConstants.posGreen,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(11),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _QuickAmountChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final bool isDestructive;

  const _QuickAmountChip({
    required this.label,
    required this.onTap,
    this.isDestructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final bg = isDestructive
        ? const Color(0xFFFFF1F2)
        : AppConstants.posGreenLight;
    final border = isDestructive
        ? const Color(0xFFFECDD3)
        : AppConstants.posGreenBorder;
    final fg = isDestructive
        ? AppConstants.posRed
        : AppConstants.posGreenDark;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: border),
          ),
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: fg,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      ),
    );
  }
}
