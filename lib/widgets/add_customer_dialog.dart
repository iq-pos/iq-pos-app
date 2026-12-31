import 'dart:async';
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../services/business_module_service.dart';
import '../services/customer_service.dart';
import '../services/settings_service.dart';
import '../utils/api_error_helper.dart';
import 'api_error_toaster.dart';
import 'smart_order_qr_dialog.dart';

/// Available tabs in the customer dialog
enum CustomerPopupTab { search, add }

/// Result returned from [showAddCustomerDialog].
class CustomerDialogResult {
  final int? id;
  final String? name;
  final String? phone;
  final double? credits;
  final int? points;
  final bool isRemoved;

  const CustomerDialogResult({
    this.id,
    this.name,
    this.phone,
    this.credits,
    this.points,
    this.isRemoved = false,
  });
}

/// Opens the Add / Search Customer popup.
Future<CustomerDialogResult?> showAddCustomerDialog(
  BuildContext context, {
  String? currentName,
  String? currentPhone,
}) {
  return showDialog<CustomerDialogResult>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => AddCustomerDialog(
      currentName: currentName,
      currentPhone: currentPhone,
    ),
  );
}

class AddCustomerDialog extends StatefulWidget {
  final String? currentName;
  final String? currentPhone;

  const AddCustomerDialog({
    super.key,
    this.currentName,
    this.currentPhone,
  });

  @override
  State<AddCustomerDialog> createState() => _AddCustomerDialogState();
}

class _AddCustomerDialogState extends State<AddCustomerDialog> {
  CustomerPopupTab _activeTab = CustomerPopupTab.search;

  // Search tab controllers
  final TextEditingController _searchPhoneController = TextEditingController();
  final TextEditingController _searchFoundNameController = TextEditingController();
  final FocusNode _searchPhoneFocusNode = FocusNode();
  final FocusNode _searchFoundNameFocusNode = FocusNode();

  // Add Customer tab controllers
  final TextEditingController _addNameController = TextEditingController();
  final TextEditingController _addPhoneController = TextEditingController();
  final FocusNode _addNameFocusNode = FocusNode();
  final FocusNode _addPhoneFocusNode = FocusNode();

  // Search state
  bool _isSearching = false;
  bool _hasSearched = false;
  bool _customerFound = false;
  Map<String, dynamic>? _foundCustomer;

  // Add Customer state
  bool _isSaving = false;
  bool _showSuccessMessage = false;
  String? _savedCustomerName;
  String? _savedCustomerPhone;
  Timer? _autoCloseTimer;

  // General error state
  String? _errorMessage;

  // Print QR icon visibility from Settings -> Smart Ordering (defaults to true)
  bool _showPrintQr = true;

  @override
  void initState() {
    super.initState();

    final phone = widget.currentPhone?.trim() ?? '';
    final name = widget.currentName?.trim() ?? '';

    if (phone.isNotEmpty) {
      _searchPhoneController.text = phone;
      _addPhoneController.text = phone;
    }
    if (name.isNotEmpty && name.toLowerCase() != 'walk-in') {
      _addNameController.text = name;
      _searchFoundNameController.text = name;
    }

    _loadPrintQrSetting();
  }

  Future<void> _loadPrintQrSetting() async {
    try {
      final show = await SettingsService.instance.getShowPrintQrInCart();
      if (mounted) {
        setState(() => _showPrintQr = show);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _showPrintQr = true);
      }
    }
  }

  @override
  void dispose() {
    _autoCloseTimer?.cancel();
    _searchPhoneController.dispose();
    _searchFoundNameController.dispose();
    _searchPhoneFocusNode.dispose();
    _searchFoundNameFocusNode.dispose();
    _addNameController.dispose();
    _addPhoneController.dispose();
    _addNameFocusNode.dispose();
    _addPhoneFocusNode.dispose();
    super.dispose();
  }

  void _switchTab(CustomerPopupTab tab) {
    if (_activeTab == tab) return;
    setState(() {
      _activeTab = tab;
      _errorMessage = null;

      // Sync phone number between tabs if one has it and other is empty
      if (tab == CustomerPopupTab.add) {
        if (_searchPhoneController.text.isNotEmpty && _addPhoneController.text.isEmpty) {
          _addPhoneController.text = _searchPhoneController.text;
        }
      } else {
        if (_addPhoneController.text.isNotEmpty && _searchPhoneController.text.isEmpty) {
          _searchPhoneController.text = _addPhoneController.text;
        }
      }
    });
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 1. SEARCH CUSTOMER LOGIC
  // ═════════════════════════════════════════════════════════════════════════

  Future<void> _handleSearchCustomer() async {
    final phone = _searchPhoneController.text.trim();
    if (phone.isEmpty) {
      setState(() {
        _errorMessage = 'Please enter a customer phone number to search.';
      });
      return;
    }

    setState(() {
      _isSearching = true;
      _errorMessage = null;
      _hasSearched = false;
      _customerFound = false;
      _foundCustomer = null;
    });

    try {
      final res = await CustomerService.instance.lookupCustomer(phone);
      if (!mounted) return;

      if (res['success'] == true && res['found'] == true && res['customer'] != null) {
        final cust = res['customer'] as Map<String, dynamic>;
        setState(() {
          _isSearching = false;
          _hasSearched = true;
          _customerFound = true;
          _foundCustomer = cust;
          _searchFoundNameController.text = cust['name']?.toString() ?? 'Customer';
        });
      } else if (res['success'] != true) {
        final isStd = ApiErrorToaster.showIfStandardFailure(context, result: res);
        setState(() {
          _isSearching = false;
          _hasSearched = false;
          _customerFound = false;
          _foundCustomer = null;
          _errorMessage = isStd
              ? null
              : ApiErrorHelper.sanitizeFailureMessage(res['message']?.toString());
        });
      } else {
        setState(() {
          _isSearching = false;
          _hasSearched = true;
          _customerFound = false;
          _foundCustomer = null;
        });
      }
    } catch (e) {
      if (!mounted) return;
      final err = ApiErrorHelper.fromException(e);
      ApiErrorToaster.showIfStandardFailure(context, result: err);
      setState(() {
        _isSearching = false;
        _errorMessage = err['message']?.toString();
      });
    }
  }

  void _applyFoundCustomer() {
    if (_foundCustomer == null) return;
    final rawId = _foundCustomer!['id'];
    final parsedId = AppConstants.parseInt(rawId);
    final name = _searchFoundNameController.text.trim().isNotEmpty
        ? _searchFoundNameController.text.trim()
        : (_foundCustomer!['name']?.toString() ?? 'Customer');
    final phone = _foundCustomer!['phone']?.toString() ?? _searchPhoneController.text.trim();

    final credits = AppConstants.parseDouble(_foundCustomer!['credits']);
    final points = AppConstants.parseInt(_foundCustomer!['points']);

    Navigator.of(context).pop(
      CustomerDialogResult(
        id: parsedId > 0 ? parsedId : null,
        name: name,
        phone: phone,
        credits: credits,
        points: points,
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 2. ADD CUSTOMER LOGIC
  // ═════════════════════════════════════════════════════════════════════════

  Future<void> _handleSaveNewCustomer() async {
    final name = _addNameController.text.trim();
    final phone = _addPhoneController.text.trim();

    if (name.isEmpty) {
      setState(() => _errorMessage = 'Please enter customer name.');
      return;
    }
    if (phone.isEmpty) {
      setState(() => _errorMessage = 'Please enter phone number.');
      return;
    }

    setState(() {
      _isSaving = true;
      _errorMessage = null;
      _showSuccessMessage = false;
    });

    try {
      final res = await CustomerService.instance.addCustomer(
        name: name,
        phone: phone,
      );

      if (!mounted) return;

      if (res['success'] == true) {
        final cust = res['customer'] as Map<String, dynamic>?;
        final rawId = cust?['id'];
        final parsedId = AppConstants.parseInt(rawId);
        final savedName = cust?['name']?.toString() ?? name;
        final savedPhone = cust?['phone']?.toString() ?? phone;

        setState(() {
          _isSaving = false;
          _showSuccessMessage = true;
          _savedCustomerName = savedName;
          _savedCustomerPhone = savedPhone;
        });

        // Keep success message visible for 1.5 - 2 seconds, then automatically
        // retrieve the newly created customer and attach to the cart
        _autoCloseTimer?.cancel();
        _autoCloseTimer = Timer(const Duration(milliseconds: 2000), () {
          if (!mounted) return;
          Navigator.of(context).pop(
            CustomerDialogResult(
              id: parsedId > 0 ? parsedId : null,
              name: savedName,
              phone: savedPhone,
              credits: 0.0,
              points: 0,
            ),
          );
        });
      } else {
        final isStd = ApiErrorToaster.showIfStandardFailure(context, result: res);
        setState(() {
          _isSaving = false;
          _errorMessage = isStd
              ? null
              : ApiErrorHelper.sanitizeFailureMessage(
                  res['message']?.toString().isNotEmpty == true
                      ? res['message'].toString()
                      : 'Failed to save customer.',
                );
        });
      }
    } catch (e) {
      if (!mounted) return;
      final err = ApiErrorHelper.fromException(e);
      ApiErrorToaster.showIfStandardFailure(context, result: err);
      setState(() {
        _isSaving = false;
        _errorMessage = null;
      });
    }
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 3. PRINT QR ACTION (Smart Ordering Customer Sign-Up QR)
  // ═════════════════════════════════════════════════════════════════════════

  void _handlePrintQr() async {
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
      infoText: 'Customers can scan this QR code with their mobile device to register for Smart Ordering.',
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 4. KEYPAD ACTIONS
  // ═════════════════════════════════════════════════════════════════════════

  TextEditingController get _activePhoneController =>
      _activeTab == CustomerPopupTab.search ? _searchPhoneController : _addPhoneController;

  void _insertKeypadDigit(String digit) {
    final controller = _activePhoneController;
    final current = controller.text;
    final sel = controller.selection;
    int start = sel.start;
    int end = sel.end;
    if (start < 0 || end < 0 || start > current.length || end > current.length) {
      start = current.length;
      end = current.length;
    }
    final nextText = current.replaceRange(start, end, digit);
    controller.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: start + digit.length),
    );
    setState(() {
      _hasSearched = false;
      _errorMessage = null;
    });
  }

  void _deleteKeypadDigit() {
    final controller = _activePhoneController;
    final current = controller.text;
    final sel = controller.selection;
    int start = sel.start;
    int end = sel.end;
    if (start < 0 || end < 0 || start > current.length || end > current.length) {
      start = current.length;
      end = current.length;
    }
    if (start == end) {
      if (start == 0) return;
      final nextText = current.replaceRange(start - 1, start, '');
      controller.value = TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(offset: start - 1),
      );
    } else {
      final nextText = current.replaceRange(start, end, '');
      controller.value = TextEditingValue(
        text: nextText,
        selection: TextSelection.collapsed(offset: start),
      );
    }
    setState(() {
      _hasSearched = false;
      _errorMessage = null;
    });
  }

  void _clearKeypad() {
    _activePhoneController.clear();
    setState(() {
      _hasSearched = false;
      _customerFound = false;
      _foundCustomer = null;
      _errorMessage = null;
    });
  }

  // ═════════════════════════════════════════════════════════════════════════
  // 5. BUILD UI
  // ═════════════════════════════════════════════════════════════════════════

  @override
  Widget build(BuildContext context) {
    final bool hasExistingCustomer =
        widget.currentPhone != null && widget.currentPhone!.trim().isNotEmpty;

    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
      child: Theme(
        data: Theme.of(context).copyWith(
          inputDecorationTheme: InputDecorationTheme(
            filled: true,
            fillColor: Colors.white,
            hintStyle: GoogleFonts.inter(
              fontSize: 13.5,
              fontWeight: FontWeight.w400,
              color: AppConstants.posTextLight,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFFD1D5DB)),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFFD1D5DB)),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: AppConstants.posGreen, width: 2),
            ),
          ),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 490),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // ── 1. Header (Title, Subtitle, Print QR Icon, Close Button) ──
                Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: AppConstants.posGreenLight,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(
                        Icons.person_rounded,
                        color: AppConstants.posGreen,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Add Customer',
                            style: GoogleFonts.inter(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          AnimatedSwitcher(
                            duration: const Duration(milliseconds: 200),
                            transitionBuilder: (child, animation) =>
                                FadeTransition(opacity: animation, child: child),
                            child: Text(
                              _activeTab == CustomerPopupTab.search
                                  ? 'Search existing customer by phone number'
                                  : 'Add a new customer to save & attach to cart',
                              key: ValueKey(_activeTab),
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ),
                        ],
                      ),
                    ),

                    // Print QR icon (controlled by Settings -> Smart Ordering toggle and module enabled)
                    if (_showPrintQr && BusinessModuleService.instance.isSmartOrderingEnabled()) ...[
                      Tooltip(
                        message: 'Print Customer Signup QR Code',
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            borderRadius: BorderRadius.circular(8),
                            onTap: _handlePrintQr,
                            child: Container(
                              padding: const EdgeInsets.all(7),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF1F5F9),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: const Color(0xFFE2E8F0)),
                              ),
                              child: const Icon(
                                Icons.qr_code_2_rounded,
                                color: AppConstants.posTextDark,
                                size: 20,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                    ],

                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded, color: AppConstants.posTextLight, size: 22),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // ── 2. Full-Width Toggle: Search Customer (Left) | Add Customer (Right) ──
                Container(
                  height: 44,
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  padding: const EdgeInsets.all(3),
                  child: Stack(
                    children: [
                      // Smooth animated sliding indicator pill
                      AnimatedAlign(
                        duration: const Duration(milliseconds: 240),
                        curve: Curves.easeInOutCubic,
                        alignment: _activeTab == CustomerPopupTab.search
                            ? Alignment.centerLeft
                            : Alignment.centerRight,
                        child: FractionallySizedBox(
                          widthFactor: 0.5,
                          heightFactor: 1.0,
                          child: Container(
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(9),
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.06),
                                  blurRadius: 4,
                                  offset: const Offset(0, 1),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      // Clickable tab items
                      Row(
                        children: [
                          // Left: Search Customer
                          Expanded(
                            child: GestureDetector(
                              key: const ValueKey('tab_search_customer'),
                              onTap: () => _switchTab(CustomerPopupTab.search),
                              behavior: HitTestBehavior.opaque,
                              child: Center(
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.search_rounded,
                                      size: 17,
                                      color: _activeTab == CustomerPopupTab.search
                                          ? AppConstants.posGreenDark
                                          : AppConstants.posTextMedium,
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        'Search Customer',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.inter(
                                          fontSize: 13,
                                          fontWeight: _activeTab == CustomerPopupTab.search
                                              ? FontWeight.w700
                                              : FontWeight.w600,
                                          color: _activeTab == CustomerPopupTab.search
                                              ? AppConstants.posGreenDark
                                              : AppConstants.posTextMedium,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                          // Right: Add Customer
                          Expanded(
                            child: GestureDetector(
                              key: const ValueKey('tab_add_customer'),
                              onTap: () => _switchTab(CustomerPopupTab.add),
                              behavior: HitTestBehavior.opaque,
                              child: Center(
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Icon(
                                      Icons.person_add_alt_1_rounded,
                                      size: 17,
                                      color: _activeTab == CustomerPopupTab.add
                                          ? AppConstants.posGreenDark
                                          : AppConstants.posTextMedium,
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        'Add Customer',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.inter(
                                          fontSize: 13,
                                          fontWeight: _activeTab == CustomerPopupTab.add
                                              ? FontWeight.w700
                                              : FontWeight.w600,
                                          color: _activeTab == CustomerPopupTab.add
                                              ? AppConstants.posGreenDark
                                              : AppConstants.posTextMedium,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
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
                const SizedBox(height: 16),

                // ── 3. Currently Attached Customer Banner (if already attached to order) ──
                if (hasExistingCustomer && !_hasSearched && !_showSuccessMessage) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF0FDF4),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFFBBF7D0)),
                    ),
                    child: Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(7),
                          decoration: const BoxDecoration(
                            color: Colors.white,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.check_circle_rounded, color: AppConstants.posGreen, size: 18),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.currentName?.isNotEmpty == true
                                    ? widget.currentName!
                                    : 'Attached Customer',
                                style: GoogleFonts.inter(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: AppConstants.posGreenDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                              Text(
                                widget.currentPhone ?? '',
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: AppConstants.posTextMedium,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ],
                          ),
                        ),
                        // Detach / Remove button
                        TextButton.icon(
                          onPressed: () {
                            Navigator.of(context).pop(const CustomerDialogResult(isRemoved: true));
                          },
                          icon: const Icon(Icons.close_rounded, size: 14, color: Color(0xFFDC2626)),
                          label: Text(
                            'Remove',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: const Color(0xFFDC2626),
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                ],

                // ── 4. Main Body: Smooth Cross-Fade Switch between Search Customer & Add Customer ──
                AnimatedCrossFade(
                  firstChild: _buildSearchCustomerSection(),
                  secondChild: _buildAddCustomerSection(),
                  crossFadeState: _activeTab == CustomerPopupTab.search
                      ? CrossFadeState.showFirst
                      : CrossFadeState.showSecond,
                  duration: const Duration(milliseconds: 240),
                  firstCurve: Curves.easeOutCubic,
                  secondCurve: Curves.easeInCubic,
                  sizeCurve: Curves.easeInOutCubic,
                ),

                // Error message
                if (_errorMessage != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF2F2),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFFECACA)),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.error_outline_rounded, color: Color(0xFFDC2626), size: 16),
                        const SizedBox(width: 8),
                        Expanded(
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
                    ),
                  ),
                ],

                const SizedBox(height: 16),

                // ── 5. Touchscreen Numeric Keypad (for fast tablet entry) ──
                _buildNumericKeypad(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // SECTION: SEARCH CUSTOMER
  // ═════════════════════════════════════════════════════════════════════════

  Widget _buildSearchCustomerSection() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Customer Phone Number',
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchPhoneController,
                focusNode: _searchPhoneFocusNode,
                keyboardType: TextInputType.phone,
                cursorColor: AppConstants.posGreen,
                onSubmitted: (_) => _handleSearchCustomer(),
                style: GoogleFonts.inter(
                  fontSize: 15,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                  letterSpacing: 0.8,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                decoration: InputDecoration(
                  hintText: 'Enter customer phone number',
                  prefixIcon: const Icon(Icons.phone_rounded, color: AppConstants.posGreen, size: 20),
                  suffixIcon: _searchPhoneController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear_rounded, size: 18),
                          onPressed: () {
                            _searchPhoneController.clear();
                            setState(() {
                              _hasSearched = false;
                              _customerFound = false;
                              _foundCustomer = null;
                              _errorMessage = null;
                            });
                          },
                        )
                      : null,
                ),
              ),
            ),
            const SizedBox(width: 8),
            ElevatedButton(
              onPressed: _isSearching ? null : _handleSearchCustomer,
              style: ElevatedButton.styleFrom(
                backgroundColor: AppConstants.posGreen,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: _isSearching
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                    )
                  : Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.search_rounded, size: 18),
                        const SizedBox(width: 4),
                        Text(
                          'Search',
                          style: GoogleFonts.inter(fontSize: 13.5, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
            ),
          ],
        ),

        // Search Results
        if (_hasSearched) ...[
          const SizedBox(height: 14),
          if (_customerFound && _foundCustomer != null)
            _buildCustomerFoundCard()
          else
            _buildCustomerNotFoundCard(),
        ],
      ],
    );
  }

  Widget _buildCustomerFoundCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF0FDF4),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF86EFAC)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(5),
                decoration: const BoxDecoration(
                  color: AppConstants.posGreen,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.check, color: Colors.white, size: 15),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Customer Found',
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posGreenDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: const Color(0xFFBBF7D0)),
                ),
                child: Text(
                  'Existing Customer',
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: AppConstants.posGreenDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'Customer Name',
            style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w600, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 4),
          TextField(
            controller: _searchFoundNameController,
            focusNode: _searchFoundNameFocusNode,
            style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            decoration: InputDecoration(
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              filled: true,
              fillColor: Colors.white,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: const BorderSide(color: Color(0xFFD1D5DB)),
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              const Icon(Icons.phone_outlined, size: 14, color: AppConstants.posTextMedium),
              const SizedBox(width: 6),
              Text(
                _foundCustomer!['phone']?.toString() ?? _searchPhoneController.text,
                style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _applyFoundCustomer,
              icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
              label: Text(
                'Add to Order',
                style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppConstants.posGreen,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCustomerNotFoundCard() {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF9FAFB),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE5E7EB)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.info_outline_rounded, color: Color(0xFFF59E0B), size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'No matching customer found',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'No existing record matches phone number: ${_searchPhoneController.text.trim()}. You can quickly register them under Add Customer.',
            style: GoogleFonts.inter(
              fontSize: 12,
              color: AppConstants.posTextMedium,
              height: 1.4,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _switchTab(CustomerPopupTab.add),
              icon: const Icon(Icons.person_add_alt_1_rounded, size: 16, color: AppConstants.posGreenDark),
              label: Text(
                'Switch to Add Customer',
                style: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700, color: AppConstants.posGreenDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: AppConstants.posGreenBorder),
                backgroundColor: AppConstants.posGreenLight,
                padding: const EdgeInsets.symmetric(vertical: 10),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ═════════════════════════════════════════════════════════════════════════
  // SECTION: ADD CUSTOMER
  // ═════════════════════════════════════════════════════════════════════════

  Widget _buildAddCustomerSection() {
    final isLocked = _isSaving || _showSuccessMessage;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Customer Name Field
        Text(
          'Customer Name *',
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _addNameController,
          focusNode: _addNameFocusNode,
          enabled: !isLocked,
          cursorColor: AppConstants.posGreen,
          style: GoogleFonts.inter(
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          decoration: InputDecoration(
            hintText: 'Enter customer name (e.g. John Doe)',
            prefixIcon: const Icon(Icons.person_outline_rounded, color: AppConstants.posGreen, size: 20),
            suffixIcon: _addNameController.text.isNotEmpty && !isLocked
                ? IconButton(
                    icon: const Icon(Icons.clear_rounded, size: 18),
                    onPressed: () => _addNameController.clear(),
                  )
                : null,
          ),
        ),
        const SizedBox(height: 12),

        // 2. Phone Number Field
        Text(
          'Phone Number *',
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 6),
        TextField(
          controller: _addPhoneController,
          focusNode: _addPhoneFocusNode,
          keyboardType: TextInputType.phone,
          enabled: !isLocked,
          cursorColor: AppConstants.posGreen,
          onSubmitted: (_) => _handleSaveNewCustomer(),
          style: GoogleFonts.inter(
            fontSize: 15,
            fontWeight: FontWeight.w700,
            color: AppConstants.posTextDark,
            letterSpacing: 0.8,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          decoration: InputDecoration(
            hintText: 'Enter customer phone number',
            prefixIcon: const Icon(Icons.phone_outlined, color: AppConstants.posGreen, size: 20),
            suffixIcon: _addPhoneController.text.isNotEmpty && !isLocked
                ? IconButton(
                    icon: const Icon(Icons.clear_rounded, size: 18),
                    onPressed: () => _addPhoneController.clear(),
                  )
                : null,
          ),
        ),
        const SizedBox(height: 16),

        // 3. Add Customer Action Button
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: isLocked ? null : _handleSaveNewCustomer,
            style: ElevatedButton.styleFrom(
              backgroundColor: AppConstants.posGreen,
              foregroundColor: Colors.white,
              disabledBackgroundColor: _showSuccessMessage
                  ? AppConstants.posGreenDark
                  : AppConstants.posGreen.withValues(alpha: 0.6),
              disabledForegroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            child: _isSaving
                ? Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        'Saving Customer...',
                        style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  )
                : _showSuccessMessage
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.check_circle_rounded, color: Colors.white, size: 18),
                          const SizedBox(width: 8),
                          Text(
                            'Customer Saved!',
                            style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      )
                    : Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          const Icon(Icons.person_add_rounded, size: 18),
                          const SizedBox(width: 8),
                          Text(
                            'Add Customer',
                            style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
          ),
        ),

        // 4. Success Message Banner (Visible for 1.5 - 2s before auto-attaching)
        if (_showSuccessMessage) ...[
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFDCFCE7),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF86EFAC)),
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: const BoxDecoration(
                    color: AppConstants.posGreen,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.check_rounded, color: Colors.white, size: 16),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Customer Saved Successfully',
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posGreenDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _savedCustomerPhone != null && _savedCustomerPhone!.isNotEmpty
                            ? 'Attaching ${_savedCustomerName ?? "customer"} ($_savedCustomerPhone) to cart...'
                            : 'Attaching ${_savedCustomerName ?? "customer"} to cart...',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: AppConstants.posTextMedium,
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

  // ═════════════════════════════════════════════════════════════════════════
  // SECTION: NUMERIC KEYPAD
  // ═════════════════════════════════════════════════════════════════════════

  Widget _buildNumericKeypad() {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF9FAFB),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFF3F4F6)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              _buildKeypadButton('1'),
              const SizedBox(width: 8),
              _buildKeypadButton('2'),
              const SizedBox(width: 8),
              _buildKeypadButton('3'),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _buildKeypadButton('4'),
              const SizedBox(width: 8),
              _buildKeypadButton('5'),
              const SizedBox(width: 8),
              _buildKeypadButton('6'),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _buildKeypadButton('7'),
              const SizedBox(width: 8),
              _buildKeypadButton('8'),
              const SizedBox(width: 8),
              _buildKeypadButton('9'),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              _buildKeypadAction('Clear', _clearKeypad),
              const SizedBox(width: 8),
              _buildKeypadButton('0'),
              const SizedBox(width: 8),
              _buildKeypadAction('⌫', _deleteKeypadDigit),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildKeypadButton(String digit) {
    return Expanded(
      child: Material(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        elevation: 0.5,
        child: InkWell(
          onTap: () => _insertKeypadDigit(digit),
          borderRadius: BorderRadius.circular(8),
          child: Container(
            height: 50,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFFE5E7EB)),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              digit,
              style: GoogleFonts.inter(
                fontSize: 17,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildKeypadAction(String label, VoidCallback onTap) {
    return Expanded(
      child: Material(
        color: const Color(0xFFF3F4F6),
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            height: 50,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border.all(color: const Color(0xFFE5E7EB)),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ),
      ),
    );
  }
}
