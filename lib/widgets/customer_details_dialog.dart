import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../services/business_module_service.dart';
import '../services/customer_service.dart';
import '../services/settings_service.dart';
import '../utils/api_error_helper.dart';
import '../utils/currency.dart';
import 'add_customer_dialog.dart';
import 'api_error_toaster.dart';
import 'custom_numeric_keypad.dart';
import 'payment_method_dialog.dart';
import 'smart_order_qr_dialog.dart';

/// Opens the Customer Details Popup displaying Customer Name, Phone Number,
/// Available Credits, Available Points, and Add Credit option.
Future<CustomerDialogResult?> showCustomerDetailsDialog(
  BuildContext context, {
  required int customerId,
  required String customerName,
  required String customerPhone,
  double? initialCredits,
  int? initialPoints,
}) {
  return showDialog<CustomerDialogResult>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => CustomerDetailsDialog(
      customerId: customerId,
      customerName: customerName,
      customerPhone: customerPhone,
      initialCredits: initialCredits,
      initialPoints: initialPoints,
    ),
  );
}

class CustomerDetailsDialog extends StatefulWidget {
  final int customerId;
  final String customerName;
  final String customerPhone;
  final double? initialCredits;
  final int? initialPoints;

  const CustomerDetailsDialog({
    super.key,
    required this.customerId,
    required this.customerName,
    required this.customerPhone,
    this.initialCredits,
    this.initialPoints,
  });

  @override
  State<CustomerDetailsDialog> createState() => _CustomerDetailsDialogState();
}

class _CustomerDetailsDialogState extends State<CustomerDetailsDialog> {
  late double _credits;
  late int _points;
  bool _showPrintQr = true;

  @override
  void initState() {
    super.initState();
    _credits = widget.initialCredits ?? 0.0;
    _points = widget.initialPoints ?? 0;
    _loadPrintQrSetting();
    _fetchFreshBalances();
  }

  Future<void> _loadPrintQrSetting() async {
    try {
      final show = await SettingsService.instance.getShowPrintQrInCart();
      if (mounted) setState(() => _showPrintQr = show);
    } catch (_) {
      if (mounted) setState(() => _showPrintQr = true);
    }
  }

  Future<void> _fetchFreshBalances() async {
    try {
      final res = await CustomerService.instance.getCreditTransactions(widget.customerId);
      if (mounted && res['success'] == true && res['customer'] != null) {
        setState(() {
          _credits = AppConstants.parseDouble(res['customer']['credits']);
          _points = AppConstants.parseInt(res['customer']['points']);
        });
      }
    } catch (_) {}
  }

  void _openQrDialog() async {
    final bizId = await SettingsService.resolveCurrentBusinessId();
    final baseUrl = await SettingsService.instance.getSmartOrderingBaseUrl();
    final defaultUrl = SettingsService.buildSmartOrderingUrl(
      baseUrl: baseUrl,
      mode: 'signup',
      businessId: bizId,
    );

    if (!mounted) return;
    SmartOrderQrDialog.show(
      context: context,
      title: 'Customer Signup QR Code',
      subtitle: 'Scan with mobile camera to register for Smart Ordering',
      fetchQr: () => SettingsService.instance.getSmartOrderQR(mode: 'signup', businessId: bizId),
      defaultUrl: defaultUrl,
      placardTitle: 'CUSTOMER SIGN UP',
      placardSubtitle: 'Scan with your phone camera to register',
      placardType: 'SMART ORDERING SIGN UP PLACARD',
      fileNamePrefix: 'customer-signup-qr',
    );
  }

  Future<void> _openAddCredits() async {
    final updatedBalance = await showCreditTopupDialog(
      context,
      customerId: widget.customerId,
      customerName: widget.customerName,
      currentCredits: _credits,
    );

    if (updatedBalance != null && mounted) {
      setState(() {
        _credits = updatedBalance;
      });
    }
  }

  Future<void> _changeCustomer() async {
    final res = await showAddCustomerDialog(
      context,
      currentName: widget.customerName,
      currentPhone: widget.customerPhone,
    );
    if (res != null && mounted) {
      Navigator.of(context).pop(res);
    }
  }

  void _removeCustomer() {
    Navigator.of(context).pop(const CustomerDialogResult(isRemoved: true));
  }

  void _close() {
    Navigator.of(context).pop(
      CustomerDialogResult(
        id: widget.customerId,
        name: widget.customerName,
        phone: widget.customerPhone,
        credits: _credits,
        points: _points,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440, minHeight: 340),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Header Row
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.person_rounded,
                      color: AppConstants.posGreenDark,
                      size: 24,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Customer Details',
                          style: GoogleFonts.inter(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          'Account & Balance Overview',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w400,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                  if (_showPrintQr && BusinessModuleService.instance.isSmartOrderingEnabled())
                    IconButton(
                      icon: const Icon(Icons.qr_code_2_rounded, size: 22, color: AppConstants.posGreenDark),
                      tooltip: 'Customer Signup QR Code',
                      onPressed: _openQrDialog,
                    ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20, color: AppConstants.posTextMedium),
                    onPressed: _close,
                  ),
                ],
              ),
              const SizedBox(height: 18),

              // Customer Info Card
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(
                  color: const Color(0xFFF9FAFB),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE5E7EB)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.customerName,
                            style: GoogleFonts.inter(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 4),
                          Row(
                            children: [
                              const Icon(Icons.phone_rounded, size: 14, color: AppConstants.posTextMedium),
                              const SizedBox(width: 6),
                              Text(
                                widget.customerPhone,
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                  color: AppConstants.posTextMedium,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    TextButton.icon(
                      onPressed: _changeCustomer,
                      icon: const Icon(Icons.swap_horiz_rounded, size: 16, color: AppConstants.posGreenDark),
                      label: Text(
                        'Change',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: AppConstants.posGreenDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),

              // Balances Section: Customer Credits & Customer Points (balances aligned right)
              Container(
                decoration: BoxDecoration(
                  color: const Color(0xFFF9FAFB),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE5E7EB)),
                ),
                child: Column(
                  children: [
                    // Customer Credits row
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      decoration: const BoxDecoration(
                        color: Color(0xFFF0FDF4),
                        borderRadius: BorderRadius.only(
                          topLeft: Radius.circular(11),
                          topRight: Radius.circular(11),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.account_balance_wallet_rounded,
                            size: 18,
                            color: Color(0xFF16A34A),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Available Credits',
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            formatCurrency(_credits),
                            style: GoogleFonts.inter(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: const Color(0xFF15803D),
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1, thickness: 1, color: Color(0xFFE5E7EB)),
                    // Customer Points row
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      decoration: const BoxDecoration(
                        color: Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.only(
                          bottomLeft: Radius.circular(11),
                          bottomRight: Radius.circular(11),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.stars_rounded,
                            size: 18,
                            color: Color(0xFF2563EB),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Available Points',
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Text(
                            '$_points pts',
                            style: GoogleFonts.inter(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: const Color(0xFF1D4ED8),
                              fontFeatures: const [FontFeature.tabularFigures()],
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),

              // Add Credit Action Button
              ElevatedButton.icon(
                onPressed: _openAddCredits,
                icon: const Icon(Icons.add_circle_outline_rounded, size: 18, color: Colors.white),
                label: Text(
                  'Add Credit',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Colors.white,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppConstants.posGreen,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                ),
              ),
              const SizedBox(height: 12),

              // Footer: Remove Customer from cart or Close
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  TextButton.icon(
                    onPressed: _removeCustomer,
                    icon: const Icon(Icons.close_rounded, size: 15, color: Color(0xFFDC2626)),
                    label: Text(
                      'Remove from Cart',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFFDC2626),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  OutlinedButton(
                    onPressed: _close,
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
                      side: const BorderSide(color: Color(0xFFD1D5DB)),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                    ),
                    child: Text(
                      'Done',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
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

/// Opens the Add Credit / Top-Up dialog with a right-side Custom Numeric Keypad.
/// Returns the updated credit balance on success, or null if cancelled.
Future<double?> showCreditTopupDialog(
  BuildContext context, {
  required int customerId,
  required String customerName,
  required double currentCredits,
}) {
  return showDialog<double>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => CreditTopupDialog(
      customerId: customerId,
      customerName: customerName,
      currentCredits: currentCredits,
    ),
  );
}

class CreditTopupDialog extends StatefulWidget {
  final int customerId;
  final String customerName;
  final double currentCredits;

  const CreditTopupDialog({
    super.key,
    required this.customerId,
    required this.customerName,
    required this.currentCredits,
  });

  @override
  State<CreditTopupDialog> createState() => _CreditTopupDialogState();
}

class _CreditTopupDialogState extends State<CreditTopupDialog> {
  final TextEditingController _amountController = TextEditingController();
  final FocusNode _dialogFocusNode = FocusNode();

  bool _isLoading = false;
  bool _isLoadingMethods = true;
  bool _isFirstInput = false;
  String? _errorMessage;
  List<Map<String, dynamic>> _paymentMethods = const [];
  String _selectedPaymentMethod = 'Cash';

  static const List<String> _presetLabels = ['₹100', '₹200', '₹500', '₹1000', '₹2000'];

  double get _enteredAmount => double.tryParse(_amountController.text.trim()) ?? 0.0;

  @override
  void initState() {
    super.initState();
    _loadPaymentMethods();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      // Ensure Android soft keyboard is hidden when opening this dialog
      SystemChannels.textInput.invokeMethod('TextInput.hide');
    });
  }

  @override
  void dispose() {
    _amountController.dispose();
    _dialogFocusNode.dispose();
    super.dispose();
  }

  Future<void> _loadPaymentMethods() async {
    setState(() => _isLoadingMethods = true);
    try {
      var list = await SettingsService.instance.getLocalPaymentMethods(
        enabledOnly: true,
        channel: 'pos',
      );
      if (list.isEmpty) {
        final res = await SettingsService.instance.fetchPaymentMethodsWithStatus(
          enabledOnly: true,
          channel: 'pos',
        );
        if (res['success'] == true) {
          list = List<Map<String, dynamic>>.from(res['payment_methods'] ?? []);
        }
      }

      // Filter out 'Credits' itself since credit top-up must be paid with another tender
      final filtered = list.where((m) {
        final code = m['code']?.toString().toLowerCase() ?? '';
        final name = m['name']?.toString().toLowerCase() ?? '';
        return code != 'credits' && name != 'credits';
      }).toList();

      if (filtered.isEmpty) {
        filtered.add({'id': 1, 'name': 'Cash', 'code': 'cash'});
      }

      if (mounted) {
        setState(() {
          _paymentMethods = filtered;
          _isLoadingMethods = false;
          _selectedPaymentMethod = filtered.first['name']?.toString() ?? 'Cash';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _paymentMethods = [
            {'id': 1, 'name': 'Cash', 'code': 'cash'},
            {'id': 2, 'name': 'Credit / Debit Card', 'code': 'card'},
            {'id': 3, 'name': 'UPI / QR Pay', 'code': 'upi'},
          ];
          _isLoadingMethods = false;
          _selectedPaymentMethod = 'Cash';
        });
      }
    }
  }

  void _onKeyPress(String key) {
    if (_isLoading) return;
    setState(() {
      _amountController.text = CustomNumericKeypad.appendKey(
        _amountController.text,
        key,
        isFirstInput: _isFirstInput,
        maxDecimalPlaces: 2,
      );
      _amountController.selection = TextSelection.collapsed(
        offset: _amountController.text.length,
      );
      _isFirstInput = false;
      _errorMessage = null;
    });
  }

  void _onBackspace() {
    if (_isLoading) return;
    setState(() {
      _amountController.text = CustomNumericKeypad.handleBackspace(_amountController.text);
      _amountController.selection = TextSelection.collapsed(
        offset: _amountController.text.length,
      );
      _isFirstInput = false;
      _errorMessage = null;
    });
  }

  void _onClear() {
    if (_isLoading) return;
    setState(() {
      _amountController.clear();
      _isFirstInput = false;
      _errorMessage = null;
    });
  }

  void _onPresetSelected(String preset) {
    if (_isLoading) return;
    final numeric = preset.replaceAll(RegExp(r'[^0-9.]'), '');
    setState(() {
      _amountController.text = numeric;
      _amountController.selection = TextSelection.collapsed(
        offset: _amountController.text.length,
      );
      _isFirstInput = false;
      _errorMessage = null;
    });
  }

  KeyEventResult _handleHardwareKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent || _isLoading) return KeyEventResult.ignored;

    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.backspace) {
      _onBackspace();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape) {
      Navigator.of(context).pop(null);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) {
      _handleTopup();
      return KeyEventResult.handled;
    }
    final char = event.character;
    if (char != null && RegExp(r'^[0-9.]$').hasMatch(char)) {
      _onKeyPress(char);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _handleTopup() async {
    if (_isLoading) return;

    final rawText = _amountController.text.trim();
    final amt = double.tryParse(rawText);

    if (amt == null || amt <= 0) {
      setState(() => _errorMessage = 'Please enter a valid credit amount.');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      final res = await CustomerService.instance.topupCredits(
        customerId: widget.customerId,
        amount: amt,
        paymentMethod: _selectedPaymentMethod,
      );

      if (!mounted) return;

      if (res['success'] == true) {
        final newCredits = AppConstants.parseDouble(
          res['customer']?['credits'] ?? (widget.currentCredits + amt),
        );
        Navigator.of(context).pop(newCredits);
      } else {
        final isStd = ApiErrorToaster.showIfStandardFailure(context, result: res);
        setState(() {
          _isLoading = false;
          _errorMessage = isStd
              ? null
              : ApiErrorHelper.sanitizeFailureMessage(
                  res['message']?.toString().isNotEmpty == true
                      ? res['message'].toString()
                      : 'Failed to complete top-up.',
                );
        });
      }
    } catch (e) {
      if (!mounted) return;
      final err = ApiErrorHelper.fromException(e);
      ApiErrorToaster.showIfStandardFailure(context, result: err);
      setState(() {
        _isLoading = false;
        _errorMessage = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final screenHeight = MediaQuery.of(context).size.height;
    final dialogWidth = screenWidth < 740 ? (screenWidth - 32).clamp(320.0, 680.0) : 680.0;
    final newBalance = widget.currentCredits + _enteredAmount;

    return Focus(
      focusNode: _dialogFocusNode,
      autofocus: true,
      onKeyEvent: _handleHardwareKeyEvent,
      child: Dialog(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
        child: Theme(
          data: Theme.of(context).copyWith(
            inputDecorationTheme: InputDecorationTheme(
              filled: true,
              fillColor: const Color(0xFFF9FAFB),
              hintStyle: GoogleFonts.inter(
                fontSize: 20,
                fontWeight: FontWeight.w500,
                color: const Color(0xFF9CA3AF),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: AppConstants.posGreen, width: 1.8),
              ),
            ),
          ),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: dialogWidth,
              maxHeight: (screenHeight - 40).clamp(420.0, 560.0),
            ),
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // ── Header ──
                  Row(
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: AppConstants.posGreenLight,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(
                          Icons.account_balance_wallet_rounded,
                          color: AppConstants.posGreenDark,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Add Credit',
                              style: GoogleFonts.inter(
                                fontSize: 17,
                                fontWeight: FontWeight.w800,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            Text(
                              '${widget.customerName}  •  Current Balance: ${formatCurrency(widget.currentCredits)}',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close_rounded, size: 22, color: AppConstants.posTextMedium),
                        onPressed: _isLoading ? null : () => Navigator.of(context).pop(null),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  const Divider(height: 1, color: Color(0xFFE5E7EB)),
                  const SizedBox(height: 16),

                  // ── Split Body: Left (Value Given, Summary, Payment Method, Actions) | Right (Number Pad) ──
                  Flexible(
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // ── LEFT SIDE ──
                          Expanded(
                            flex: 11,
                            child: SingleChildScrollView(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  // Value Given Input Field (readOnly + keyboardType.none so Android soft keyboard NEVER opens)
                                  Text(
                                    'Value Given (₹)',
                                    style: GoogleFonts.inter(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppConstants.posTextDark,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                  const SizedBox(height: 6),
                                  TextField(
                                    key: const Key('add_credit_value_input'),
                                    controller: _amountController,
                                    readOnly: true,
                                    showCursor: true,
                                    keyboardType: TextInputType.none,
                                    onTap: () {
                                      SystemChannels.textInput.invokeMethod('TextInput.hide');
                                    },
                                    style: GoogleFonts.inter(
                                      fontSize: 22,
                                      fontWeight: FontWeight.w800,
                                      color: AppConstants.posTextDark,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                    decoration: InputDecoration(
                                      filled: true,
                                      fillColor: const Color(0xFFF9FAFB),
                                      prefixText: '₹ ',
                                      prefixStyle: GoogleFonts.inter(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w800,
                                        color: AppConstants.posGreenDark,
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      hintText: '0.00',
                                      hintStyle: GoogleFonts.inter(
                                        fontSize: 22,
                                        fontWeight: FontWeight.w500,
                                        color: const Color(0xFF9CA3AF),
                                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      suffixIcon: _amountController.text.isNotEmpty
                                          ? IconButton(
                                              icon: const Icon(
                                                Icons.cancel_rounded,
                                                size: 18,
                                                color: AppConstants.posTextLight,
                                              ),
                                              onPressed: _onClear,
                                            )
                                          : null,
                                      contentPadding: const EdgeInsets.symmetric(
                                        horizontal: 14,
                                        vertical: 14,
                                      ),
                                      border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
                                      ),
                                      enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: const BorderSide(color: Color(0xFFE5E7EB)),
                                      ),
                                      focusedBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(12),
                                        borderSide: const BorderSide(
                                          color: AppConstants.posGreen,
                                          width: 1.8,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 12),

                                  // Live Balance Preview Card
                                  Container(
                                    padding: const EdgeInsets.all(12),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF9FAFB),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: const Color(0xFFE5E7EB)),
                                    ),
                                    child: Column(
                                      children: [
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          children: [
                                            Expanded(
                                              child: Text(
                                                'Current Credits:',
                                                overflow: TextOverflow.ellipsis,
                                                style: GoogleFonts.inter(
                                                  fontSize: 12,
                                                  color: AppConstants.posTextMedium,
                                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Flexible(
                                              child: FittedBox(
                                                fit: BoxFit.scaleDown,
                                                child: Text(
                                                  formatCurrency(widget.currentCredits),
                                                  style: GoogleFonts.inter(
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w600,
                                                    color: AppConstants.posTextDark,
                                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 5),
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          children: [
                                            Expanded(
                                              child: Text(
                                                'Value Given:',
                                                overflow: TextOverflow.ellipsis,
                                                style: GoogleFonts.inter(
                                                  fontSize: 12,
                                                  color: AppConstants.posTextMedium,
                                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Flexible(
                                              child: FittedBox(
                                                fit: BoxFit.scaleDown,
                                                child: Text(
                                                  '+ ${formatCurrency(_enteredAmount)}',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 12.5,
                                                    fontWeight: FontWeight.w700,
                                                    color: AppConstants.posGreenDark,
                                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        const Divider(height: 1, color: Color(0xFFE5E7EB)),
                                        const SizedBox(height: 6),
                                        Row(
                                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                          children: [
                                            Expanded(
                                              child: Text(
                                                'New Credit Balance:',
                                                overflow: TextOverflow.ellipsis,
                                                style: GoogleFonts.inter(
                                                  fontSize: 13,
                                                  fontWeight: FontWeight.w700,
                                                  color: AppConstants.posTextDark,
                                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Flexible(
                                              child: FittedBox(
                                                fit: BoxFit.scaleDown,
                                                child: Text(
                                                  formatCurrency(newBalance),
                                                  style: GoogleFonts.inter(
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.w800,
                                                    color: AppConstants.posGreen,
                                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 14),

                                  // Payment Method Selection
                                  Text(
                                    'Payment Method',
                                    style: GoogleFonts.inter(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w700,
                                      color: AppConstants.posTextDark,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                  const SizedBox(height: 8),
                                  if (_isLoadingMethods)
                                    const Center(
                                      child: Padding(
                                        padding: EdgeInsets.symmetric(vertical: 12),
                                        child: SizedBox(
                                          width: 22,
                                          height: 22,
                                          child: CircularProgressIndicator(strokeWidth: 2),
                                        ),
                                      ),
                                    )
                                  else
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 8,
                                      children: _paymentMethods.map((m) {
                                        final name = m['name']?.toString() ?? 'Cash';
                                        final isSelected = _selectedPaymentMethod == name;
                                        return InkWell(
                                          onTap: () => setState(() => _selectedPaymentMethod = name),
                                          borderRadius: BorderRadius.circular(10),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                                            decoration: BoxDecoration(
                                              color: isSelected
                                                  ? AppConstants.posGreenLight
                                                  : const Color(0xFFF9FAFB),
                                              borderRadius: BorderRadius.circular(10),
                                              border: Border.all(
                                                color: isSelected
                                                    ? AppConstants.posGreenBorder
                                                    : const Color(0xFFE5E7EB),
                                                width: isSelected ? 1.5 : 1.0,
                                              ),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  iconForPaymentMethod(
                                                    code: m['code']?.toString(),
                                                    name: name,
                                                  ),
                                                  size: 15,
                                                  color: isSelected
                                                      ? AppConstants.posGreenDark
                                                      : AppConstants.posTextMedium,
                                                ),
                                                const SizedBox(width: 6),
                                                Text(
                                                  name,
                                                  style: GoogleFonts.inter(
                                                    fontSize: 12,
                                                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                                                    color: isSelected
                                                        ? AppConstants.posGreenDark
                                                        : AppConstants.posTextDark,
                                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      }).toList(),
                                    ),

                                  // Error display
                                  if (_errorMessage != null) ...[
                                    const SizedBox(height: 10),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFFEF2F2),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: const Color(0xFFFECACA)),
                                      ),
                                      child: Text(
                                        _errorMessage!,
                                        style: GoogleFonts.inter(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: const Color(0xFFDC2626),
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 18),

                                  // Action buttons
                                  Row(
                                    children: [
                                      Expanded(
                                        child: OutlinedButton(
                                          onPressed: _isLoading ? null : () => Navigator.of(context).pop(null),
                                          style: OutlinedButton.styleFrom(
                                            padding: const EdgeInsets.symmetric(vertical: 13),
                                            side: const BorderSide(color: Color(0xFFD1D5DB)),
                                            shape: RoundedRectangleBorder(
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                          ),
                                          child: Text(
                                            'Cancel',
                                            style: GoogleFonts.inter(
                                              fontSize: 13,
                                              fontWeight: FontWeight.w600,
                                              color: AppConstants.posTextMedium,
                                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        flex: 2,
                                        child: ElevatedButton(
                                          key: const ValueKey('complete_topup_button'),
                                          onPressed: _isLoading ? null : _handleTopup,
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor: AppConstants.posGreen,
                                            foregroundColor: Colors.white,
                                            disabledBackgroundColor: AppConstants.posGreen.withValues(alpha: 0.85),
                                            disabledForegroundColor: Colors.white,
                                            elevation: 0,
                                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 13),
                                            shape: RoundedRectangleBorder(
                                              borderRadius: BorderRadius.circular(10),
                                            ),
                                          ),
                                          child: FittedBox(
                                            fit: BoxFit.scaleDown,
                                            child: Row(
                                              mainAxisAlignment: MainAxisAlignment.center,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (_isLoading) ...[
                                                  const SizedBox(
                                                    key: ValueKey('topup_loading_indicator'),
                                                    width: 16,
                                                    height: 16,
                                                    child: CircularProgressIndicator(
                                                      strokeWidth: 2.2,
                                                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                                                    ),
                                                  ),
                                                  const SizedBox(width: 8),
                                                ],
                                                Text(
                                                  'Complete Top-Up',
                                                  style: GoogleFonts.inter(
                                                    fontSize: 13,
                                                    fontWeight: FontWeight.w700,
                                                    color: Colors.white,
                                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                                ),
                                              ],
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

                          const SizedBox(width: 18),
                          const VerticalDivider(width: 1, color: Color(0xFFE5E7EB)),
                          const SizedBox(width: 18),

                          // ── RIGHT SIDE (CUSTOM NUMERIC KEYPAD) ──
                          Expanded(
                            flex: 10,
                            child: SingleChildScrollView(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Quick Select / Number Pad',
                                    style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: AppConstants.posTextMedium,
                                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  ),
                                  const SizedBox(height: 10),
                                  CustomNumericKeypad(
                                    key: const Key('add_credit_numeric_keypad'),
                                    onKeyPress: _onKeyPress,
                                    onBackspace: _onBackspace,
                                    onClear: _onClear,
                                    presets: _presetLabels,
                                    onPresetSelected: _onPresetSelected,
                                    allowDecimal: true,
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
