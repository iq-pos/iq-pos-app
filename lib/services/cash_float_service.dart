import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../constants/app_constants.dart';
import '../models/cash_shift_model.dart';
import '../utils/api_error_helper.dart';
import 'auth_service.dart';
import 'receipt_service.dart';
import 'settings_service.dart';
import 'socket_service.dart';
import 'terminal_service.dart';

/// Result of fetching active shift distinguishing network/offline status from register state.
class CurrentShiftResult {
  final bool requestSucceeded;
  final bool isOffline;
  final bool isOpen;
  final CashShiftModel? shift;
  final String? errorMessage;

  const CurrentShiftResult({
    required this.requestSucceeded,
    this.isOffline = false,
    required this.isOpen,
    this.shift,
    this.errorMessage,
  });
}

/// State and API coordinator for physical cash drawer & cash register shifts.
class CashFloatService {
  CashFloatService._() {
    _initSocketListeners();
  }
  static final CashFloatService instance = CashFloatService._();

  /// Overridable HTTP client so widget and unit tests can drive API checks
  /// without a live server.
  @visibleForTesting
  http.Client client = http.Client();

  /// Current active cash shift in memory.
  final ValueNotifier<CashShiftModel?> currentShift = ValueNotifier(null);

  /// True when a register shift is currently open.
  final ValueNotifier<bool> isOpen = ValueNotifier(false);

  /// True when a status or shift network request is pending.
  final ValueNotifier<bool> isLoading = ValueNotifier(false);

  StreamSubscription? _socketSub;
  StreamSubscription? _orderSub;
  Timer? _shiftRefreshDebounce;
  bool _isShiftRefreshRunning = false;
  bool _shiftRefreshQueued = false;

  void _initSocketListeners() {
    _socketSub = SocketService.instance.onCashFloatEvent.listen((event) {
      final evType = event['event']?.toString();
      if (evType == 'opened' || evType == 'transaction') {
        _scheduleShiftRefresh(persistShiftId: true);
      } else if (evType == 'closed') {
        _shiftRefreshDebounce?.cancel();
        _shiftRefreshQueued = false;
        currentShift.value = null;
        isOpen.value = false;
        SettingsService.instance.setLocalShiftId(null);
      }
    });

    // Only order events that settle payment or reverse drawer totals (Completed,
    // Refunded, Cancelled) can change cash drawer totals — skip KitchenIn/Pending.
    _orderSub = SocketService.instance.onOrderChanged.listen((event) {
      if (!isOpen.value) return;
      final affectsDrawer = event.isCompleted ||
          event.isRefunded ||
          event.orderStatus == 'Cancelled';
      if (!affectsDrawer) return;
      _scheduleShiftRefresh();
    });
  }

  void _scheduleShiftRefresh({bool persistShiftId = false}) {
    _shiftRefreshDebounce?.cancel();
    _shiftRefreshDebounce = Timer(const Duration(milliseconds: 350), () {
      _runCoalescedShiftRefresh(persistShiftId: persistShiftId);
    });
  }

  Future<void> _runCoalescedShiftRefresh({bool persistShiftId = false}) async {
    if (_isShiftRefreshRunning) {
      _shiftRefreshQueued = true;
      return;
    }
    _isShiftRefreshRunning = true;
    try {
      do {
        _shiftRefreshQueued = false;
        final shift = await fetchCurrentShift();
        if (persistShiftId && shift != null && shift.id > 0) {
          await SettingsService.instance.setLocalShiftId(shift.id);
        }
      } while (_shiftRefreshQueued);
    } finally {
      _isShiftRefreshRunning = false;
    }
  }

  /// Clean up subscriptions if needed
  void dispose() {
    _shiftRefreshDebounce?.cancel();
    _shiftRefreshDebounce = null;
    _socketSub?.cancel();
    _orderSub?.cancel();
  }

  /// Updates in-memory register open/closed state and active shift ID based on
  /// the unified /api/products/sync-status response.
  void updateRegisterStatusFromSync(Map<String, dynamic> cashRegisterData) {
    final isRegOpen = cashRegisterData['isOpen'] == true ||
        cashRegisterData['status']?.toString().toLowerCase() == 'open';
    final shiftId = AppConstants.parseInt(cashRegisterData['shiftId'], 0);

    isOpen.value = isRegOpen;
    if (isRegOpen) {
      if (shiftId > 0) {
        unawaited(SettingsService.instance.setLocalShiftId(shiftId));
      }
    } else {
      currentShift.value = null;
      unawaited(SettingsService.instance.setLocalShiftId(null));
    }
  }

  Future<Map<String, String>> _headers({bool json = false}) async {
    return await AuthService.instance.getAuthHeaders(isJson: json);
  }

  Future<String> _resolveBusinessId() async {
    return await AuthService.instance.getBusinessId() ?? '';
  }

  /// Fast status check called at login / terminal selection.
  Future<CashRegisterStatusModel> checkStatus({
    int? terminalId,
    int? locationId,
  }) async {
    try {
      isLoading.value = true;
      final headers = await AuthService.instance.getAuthHeaders(
        locationIdOverride: locationId,
      );
      final bizId = await _resolveBusinessId();
      final qParams = <String>[];
      if (bizId.isNotEmpty) qParams.add('business_id=${Uri.encodeComponent(bizId)}');
      if (terminalId != null) qParams.add('terminal_id=$terminalId');
      if (locationId != null && locationId > 0) qParams.add('location_id=$locationId');
      final termQuery = qParams.isNotEmpty ? '?${qParams.join('&')}' : '';
      final uri = Uri.parse('${AppConstants.baseUrl}/api/cash-float/status$termQuery');

      final res = await client.get(uri, headers: headers).timeout(const Duration(seconds: 10));
      final data = ApiErrorHelper.fromHttpResponse(res);

      if (res.statusCode >= 200 && res.statusCode < 300 && data['success'] == true) {
        final status = CashRegisterStatusModel.fromJson(data);
        isOpen.value = status.isOpen;
        currentShift.value = status.activeShift;
        if (status.isOpen && status.activeShift?.id != null && status.activeShift!.id > 0) {
          unawaited(SettingsService.instance.setLocalShiftId(status.activeShift!.id));
        } else if (!status.isOpen) {
          unawaited(SettingsService.instance.setLocalShiftId(null));
        }
        return status;
      }

      isOpen.value = false;
      currentShift.value = null;
      unawaited(SettingsService.instance.setLocalShiftId(null));
      return CashRegisterStatusModel(
        isOpen: false,
        requestSucceeded: false,
        errorMessage: data['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
      );
    } catch (e) {
      debugPrint('[CashFloatService] checkStatus error: $e');
      return const CashRegisterStatusModel(
        isOpen: false,
        requestSucceeded: false,
        errorMessage: ApiErrorHelper.standardErrorMessage,
      );
    } finally {
      isLoading.value = false;
    }
  }

  /// Fetches enriched active shift with dynamically calculated live figures,
  /// reporting whether the request succeeded and distinguishing network/offline errors.
  Future<CurrentShiftResult> fetchCurrentShiftWithStatus() async {
    try {
      final headers = await _headers();
      final bizId = await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final qParams = <String>[
        if (bizId.isNotEmpty) 'business_id=${Uri.encodeComponent(bizId)}',
        if (locId != null && locId > 0) 'location_id=$locId',
      ];
      final q = qParams.isNotEmpty ? '?${qParams.join('&')}' : '';
      final uri = Uri.parse('${AppConstants.baseUrl}/api/cash-float/current$q');

      final res = await client.get(uri, headers: headers).timeout(const Duration(seconds: 10));
      final decoded = ApiErrorHelper.fromHttpResponse(res);
      if (res.statusCode < 200 || res.statusCode >= 300 || decoded['success'] != true) {
        return CurrentShiftResult(
          requestSucceeded: false,
          isOffline: false,
          isOpen: isOpen.value,
          shift: currentShift.value,
          errorMessage: decoded['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
        );
      }

      if (decoded['isOpen'] == true && decoded['shift'] != null) {
        final shift = CashShiftModel.fromJson(Map<String, dynamic>.from(decoded['shift'] as Map));
        currentShift.value = shift;
        isOpen.value = true;
        return CurrentShiftResult(
          requestSucceeded: true,
          isOpen: true,
          shift: shift,
        );
      }

      if (decoded['isOpen'] == false) {
        currentShift.value = null;
        isOpen.value = false;
        return const CurrentShiftResult(
          requestSucceeded: true,
          isOpen: false,
          shift: null,
        );
      }

      return CurrentShiftResult(
        requestSucceeded: true,
        isOpen: isOpen.value,
        shift: currentShift.value,
      );
    } catch (e) {
      debugPrint('[CashFloatService] fetchCurrentShift error: $e');
      final isOffline = ApiErrorHelper.isOfflineException(e);
      return CurrentShiftResult(
        requestSucceeded: false,
        isOffline: isOffline,
        isOpen: isOpen.value,
        shift: currentShift.value,
        errorMessage: ApiErrorHelper.standardErrorMessage,
      );
    }
  }

  /// Fetches enriched active shift with dynamically calculated live figures.
  Future<CashShiftModel?> fetchCurrentShift() async {
    final res = await fetchCurrentShiftWithStatus();
    return res.shift;
  }

  /// Opens a new cash register shift on the Primary Terminal.
  Future<Map<String, dynamic>> openShift({
    required int terminalId,
    required double openingFloat,
    String? notes,
    Map<String, int>? denominations,
  }) async {
    try {
      isLoading.value = true;
      final headers = await _headers(json: true);
      final uri = Uri.parse('${AppConstants.baseUrl}/api/cash-float/open');

      final bizId = await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final body = jsonEncode({
        if (bizId.isNotEmpty) 'business_id': bizId,
        if (locId != null && locId > 0) 'location_id': locId,
        'terminal_id': terminalId,
        'opening_float': openingFloat,
        if (notes != null && notes.isNotEmpty) 'opening_notes': notes,
        if (denominations != null && denominations.isNotEmpty) 'denominations': denominations,
      });

      final res = await client.post(uri, headers: headers, body: body).timeout(const Duration(seconds: 15));
      final data = ApiErrorHelper.fromHttpResponse(res);

      if (data['success'] == true) {
        // Refresh state immediately so isOpen and currentShift reflect the new shift
        isOpen.value = true;
        await fetchCurrentShift();

        // Sync Tables, Taxes, Floors, and Payment Types into SharedPreferences
        // once when the Cash Register is opened (non-fatal on transient errors).
        try {
          final openedShiftId = AppConstants.parseInt(
            data['shift_id'] ?? currentShift.value?.id,
          );
          if (openedShiftId > 0) {
            await SettingsService.instance.setLocalShiftId(openedShiftId);
          }
          await SettingsService.instance.syncSettings(
            shiftId: openedShiftId > 0 ? openedShiftId : null,
          );
        } catch (e) {
          debugPrint('[CashFloatService] post-open syncSettings error: $e');
        }

        // Kick drawer open on Primary Terminal (non-fatal if no printer is paired yet)
        try {
          await ReceiptService.openCashDrawer();
        } catch (e) {
          debugPrint('[CashFloatService] openCashDrawer error: $e');
        }

        return {'success': true, 'shift_number': data['shift_number']};
      }

      return data;
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    } finally {
      isLoading.value = false;
    }
  }

  /// Records mid-shift cash movements: 'Cash In', 'Cash Out', 'Safe Drop', 'No Sale'.
  Future<Map<String, dynamic>> addTransaction({
    required String type, // 'Cash In', 'Cash Out', 'Safe Drop', 'No Sale'
    required double amount,
    required String reason,
    String? notes,
    bool printSlip = true,
  }) async {
    try {
      final headers = await _headers(json: true);
      final uri = Uri.parse('${AppConstants.baseUrl}/api/cash-float/transaction');

      final active = currentShift.value;
      final termId = TerminalService.instance.current?.id ?? active?.terminalId ?? 1;

      final bizId = await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final body = jsonEncode({
        if (bizId.isNotEmpty) 'business_id': bizId,
        if (locId != null && locId > 0) 'location_id': locId,
        'shift_id': active?.id,
        'terminal_id': termId,
        'transaction_type': type,
        'amount': amount,
        'reason': reason,
        if (notes != null && notes.isNotEmpty) 'notes': notes,
      });

      final res = await client.post(uri, headers: headers, body: body).timeout(const Duration(seconds: 15));
      final data = ApiErrorHelper.fromHttpResponse(res);

      if (data['success'] == true) {
        // Always pop cash drawer for physical cash additions or removals
        await ReceiptService.openCashDrawer();

        // Print authorization voucher slip if requested (skip for No Sale)
        if (printSlip && type != 'No Sale') {
          final user = await AuthService.instance.getStoredUser();
          await ReceiptService.printCashMovementSlip(
            slipType: type.toUpperCase(),
            shiftNumber: active?.shiftNumber ?? 'SHIFT',
            terminalName: active?.terminalName ?? 'Primary Terminal',
            cashierName: user?.username ?? 'Cashier',
            amount: amount,
            reason: reason,
            notes: notes,
          );
        }

        // Refresh shift figures
        await fetchCurrentShift();
        return {'success': true, 'message': data['message']};
      }

      return data;
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Checks for uncompleted ('Pending' and 'KitchenIn') orders grouped by
  /// Dine-In and Takeaway (Quick Sale) before closing the cash register shift.
  Future<UncompletedOrdersSummary?> fetchUncompletedOrders() async {
    try {
      final headers = await _headers();
      final bizId = await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final qParams = <String>[
        if (bizId.isNotEmpty) 'business_id=${Uri.encodeComponent(bizId)}',
        if (locId != null && locId > 0) 'location_id=$locId',
      ];
      final q = qParams.isNotEmpty ? '?${qParams.join('&')}' : '';
      final uri = Uri.parse('${AppConstants.baseUrl}/api/cash-float/uncompleted-orders$q');
      final res = await client.get(uri, headers: headers).timeout(const Duration(seconds: 10));
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return null;
      }

      final data = jsonDecode(res.body);
      if (data is! Map<String, dynamic>) {
        return null;
      }

      if (data['success'] == true && data['uncompleted_orders'] is Map) {
        return UncompletedOrdersSummary.fromJson(
          Map<String, dynamic>.from(data['uncompleted_orders'] as Map),
        );
      }
      return null;
    } catch (e) {
      debugPrint('[CashFloatService] fetchUncompletedOrders error: $e');
      return null;
    }
  }

  /// Reconciles and closes the active shift, kicks the drawer, and prints the Z-Report.
  Future<Map<String, dynamic>> closeShift({
    required double actualCash,
    Map<String, dynamic>? denominations,
    String? closingNotes,
    bool printZReport = true,
  }) async {
    try {
      isLoading.value = true;
      final headers = await _headers(json: true);
      final uri = Uri.parse('${AppConstants.baseUrl}/api/cash-float/close');

      final active = currentShift.value;
      final termId = TerminalService.instance.current?.id ?? active?.terminalId;

      final bizId = await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final body = jsonEncode({
        if (bizId.isNotEmpty) 'business_id': bizId,
        if (locId != null && locId > 0) 'location_id': locId,
        'shift_id': active?.id,
        'terminal_id': termId,
        'actual_cash': actualCash,
        if (denominations != null && denominations.isNotEmpty) 'denominations_json': denominations,
        if (closingNotes != null && closingNotes.isNotEmpty) 'closing_notes': closingNotes,
      });

      final res = await client.post(uri, headers: headers, body: body).timeout(const Duration(seconds: 20));
      final data = ApiErrorHelper.fromHttpResponse(res);

      if (data['success'] == true) {
        // Kick cash drawer open for final counting and banking
        await ReceiptService.openCashDrawer();

        final shiftId = active?.id ?? data['shift']?['id'];

        // Print Z-Report
        if (printZReport && shiftId != null) {
          final summaryData = await fetchShiftSummary(shiftId);
          if (summaryData != null) {
            await ReceiptService.printShiftZReport(
              summary: summaryData,
              includeDetailedRevenue: true,
            );
          }
        }

        currentShift.value = null;
        isOpen.value = false;
        try {
          await SettingsService.instance.setLocalShiftId(null);
        } catch (_) {}
        return {
          'success': true,
          'message': data['message'],
          'shift': data['shift'],
        };
      }

      UncompletedOrdersSummary? uncompletedOrders;
      if (data['uncompleted_orders'] is Map) {
        uncompletedOrders = UncompletedOrdersSummary.fromJson(
          Map<String, dynamic>.from(data['uncompleted_orders'] as Map),
        );
      }
      final hasUncompleted = data['has_uncompleted_orders'] == true ||
          (uncompletedOrders?.hasUncompletedOrders ?? false);

      return {
        ...data,
        'success': false,
        'message': data['message'] ?? ApiErrorHelper.standardErrorMessage,
        if (hasUncompleted) 'has_uncompleted_orders': true,
        'uncompleted_orders': ?uncompletedOrders,
      };
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    } finally {
      isLoading.value = false;
    }
  }

  /// Fetches structured summary ready for Z-Report printing.
  Future<Map<String, dynamic>?> fetchShiftSummary(int shiftId, {int? terminalId}) async {
    try {
      final headers = await _headers();
      final bizId = await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final qParams = <String, String>{
        if (terminalId != null) 'terminalId': terminalId.toString(),
        if (bizId.isNotEmpty) 'business_id': bizId,
        if (locId != null && locId > 0) 'location_id': '$locId',
      };
      final uri = Uri.parse('${AppConstants.baseUrl}/api/cash-float/summary/$shiftId')
          .replace(queryParameters: qParams.isNotEmpty ? qParams : null);

      final res = await client.get(uri, headers: headers).timeout(const Duration(seconds: 10));
      final data = jsonDecode(res.body) as Map<String, dynamic>;

      if (data['success'] == true && data['summary'] != null) {
        return Map<String, dynamic>.from(data['summary']);
      }
      return null;
    } catch (e) {
      debugPrint('[CashFloatService] fetchShiftSummary error: $e');
      return null;
    }
  }

  /// Fetches full breakdown for a single shift: transactions, orders, refunds.
  Future<Map<String, dynamic>?> fetchShiftDetails(int shiftId, {int? terminalId}) async {
    try {
      final headers = await _headers();
      final bizId = await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final qParams = <String, String>{
        if (terminalId != null) 'terminalId': terminalId.toString(),
        if (bizId.isNotEmpty) 'business_id': bizId,
        if (locId != null && locId > 0) 'location_id': '$locId',
      };
      final uri = Uri.parse('${AppConstants.baseUrl}/api/cash-float/shifts/$shiftId')
          .replace(queryParameters: qParams.isNotEmpty ? qParams : null);

      final res = await client.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      final data = jsonDecode(res.body) as Map<String, dynamic>;

      if (data['success'] == true) {
        return data;
      }
      return null;
    } catch (e) {
      debugPrint('[CashFloatService] fetchShiftDetails error: $e');
      return null;
    }
  }

  /// Fetches historical shifts list with filters.
  Future<Map<String, dynamic>> fetchShifts({
    String? startDate,
    String? endDate,
    String? status,
    int? terminalId,
    int page = 1,
    int limit = 20,
    bool includeActive = true,
  }) async {
    try {
      final headers = await _headers();
      final bizId = await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final queryParams = <String, String>{
        if (bizId.isNotEmpty) 'business_id': bizId,
        if (locId != null && locId > 0) 'location_id': '$locId',
        'page': page.toString(),
        'limit': limit.toString(),
        if (startDate != null && startDate.isNotEmpty) 'startDate': startDate,
        if (endDate != null && endDate.isNotEmpty) 'endDate': endDate,
        if (status != null && status.isNotEmpty && status != 'All') 'status': status,
        if (terminalId != null) 'terminalId': terminalId.toString(),
        if (includeActive) 'include_active': 'true',
      };

      final uri = Uri.parse('${AppConstants.baseUrl}/api/cash-float/shifts')
          .replace(queryParameters: queryParams);

      final res = await client.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      final data = ApiErrorHelper.fromHttpResponse(res);

      if (data['success'] == true) {
        final list = (data['shifts'] as List<dynamic>? ?? [])
            .map((e) => CashShiftModel.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        return {
          'success': true,
          'total': data['total'] ?? list.length,
          'page': data['page'] ?? page,
          'limit': data['limit'] ?? limit,
          'shifts': list,
        };
      }
      return {
        ...data,
        'success': false,
        'shifts': <CashShiftModel>[],
      };
    } catch (e) {
      return ApiErrorHelper.fromException(
        e,
        extra: {'shifts': <CashShiftModel>[]},
      );
    }
  }

  /// Fetches daily consolidated financial totals across all shifts for [date]
  /// or [startDate]..[endDate].
  Future<Map<String, dynamic>> fetchDailyConsolidated({
    String? date,
    String? startDate,
    String? endDate,
  }) async {
    try {
      final headers = await _headers();
      final now = DateTime.now();
      final localDate =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

      final bizId = await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final queryParams = <String, String>{
        if (bizId.isNotEmpty) 'business_id': bizId,
        if (locId != null && locId > 0) 'location_id': '$locId',
        if (date != null && date.isNotEmpty) 'date': date,
        if (startDate != null && startDate.isNotEmpty) 'startDate': startDate,
        if (endDate != null && endDate.isNotEmpty) 'endDate': endDate,
        if (date == null && startDate == null && endDate == null)
          'date': localDate,
      };

      final uri = Uri.parse('${AppConstants.baseUrl}/api/cash-float/daily-consolidated')
          .replace(queryParameters: queryParams);

      final res = await client.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      return ApiErrorHelper.fromHttpResponse(res, requireSuccessFlag: false);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }

  /// Fetches terminal-wise shift reports for all Primary and Subterminals, and
  /// when [terminalId] is specified, the filtered transactions/orders/refunds
  /// belonging strictly to that terminal.
  Future<Map<String, dynamic>> fetchTerminalShiftReport({
    String? date,
    String? startDate,
    String? endDate,
    int? terminalId,
  }) async {
    try {
      final headers = await _headers();
      final now = DateTime.now();
      final localDate =
          '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';

      final bizId = await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final queryParams = <String, String>{
        if (bizId.isNotEmpty) 'business_id': bizId,
        if (locId != null && locId > 0) 'location_id': '$locId',
        if (date != null && date.isNotEmpty) 'date': date,
        if (startDate != null && startDate.isNotEmpty) 'startDate': startDate,
        if (endDate != null && endDate.isNotEmpty) 'endDate': endDate,
        if (date == null && startDate == null && endDate == null) 'date': localDate,
        if (terminalId != null) 'terminalId': terminalId.toString(),
      };

      final uri = Uri.parse('${AppConstants.baseUrl}/api/cash-float/terminal-report')
          .replace(queryParameters: queryParams);

      final res = await client.get(uri, headers: headers).timeout(const Duration(seconds: 15));
      return ApiErrorHelper.fromHttpResponse(res, requireSuccessFlag: false);
    } catch (e) {
      return ApiErrorHelper.fromException(e);
    }
  }
}
