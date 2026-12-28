import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import '../constants/app_constants.dart';
import '../data/order_sqlite.dart';
import '../models/cash_shift_model.dart';
import '../utils/api_error_helper.dart';
import 'app_mode_controller.dart';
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
  Future<void>? _pendingShiftPersist;

  void _initSocketListeners() {
    _socketSub = SocketService.instance.onCashFloatEvent.listen((event) {
      if (AppModeController.instance.isOfflineMode) return;
      final evType = event['event']?.toString();
      if (evType == 'opened' || evType == 'transaction') {
        _scheduleShiftRefresh(persistShiftId: true);
      } else if (evType == 'closed') {
        _shiftRefreshDebounce?.cancel();
        _shiftRefreshQueued = false;
        final closedShiftId = currentShift.value?.id;
        currentShift.value = null;
        isOpen.value = false;
        SettingsService.instance.setLocalShiftId(null);
        unawaited(() async {
          final bizId = await _resolveBusinessId();
          final locId = await AuthService.instance.getLocationId();
          await OrderSqlite.instance.closeLocalCashShift(
            serverShiftId: closedShiftId,
            businessId: bizId,
            locationId: locId,
          );
        }());
      }
    });

    // Only order events that settle payment or reverse drawer totals (Completed,
    // Refunded, Cancelled) can change cash drawer totals — skip KitchenIn/Pending.
    _orderSub = SocketService.instance.onOrderChanged.listen((event) {
      if (AppModeController.instance.isOfflineMode) return;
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

  /// Cancels any pending debounced shift refresh timer without detaching listeners.
  @visibleForTesting
  void cancelPendingRefreshForTest() {
    _shiftRefreshDebounce?.cancel();
    _shiftRefreshDebounce = null;
    _shiftRefreshQueued = false;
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
    if (AppModeController.instance.isOfflineMode) {
      return _checkOfflineStatus(
        terminalId: terminalId,
        locationId: locationId,
      );
    }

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
          final resolvedLocId = locationId ?? await AuthService.instance.getLocationId() ?? 0;
          final persist = OrderSqlite.instance.saveLocalCashShift({
            ...status.activeShift!.toJson(),
            if (bizId.isNotEmpty) 'business_id': bizId,
            'location_id': resolvedLocId,
            'sync_status': 'synced',
          });
          _pendingShiftPersist = persist;
          unawaited(persist);
        } else if (!status.isOpen) {
          unawaited(SettingsService.instance.setLocalShiftId(null));
          unawaited(
            OrderSqlite.instance.closeLocalCashShift(
              businessId: bizId,
              locationId: locationId,
            ),
          );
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
      final err = ApiErrorHelper.fromException(e);
      return CashRegisterStatusModel(
        isOpen: false,
        requestSucceeded: false,
        errorMessage:
            err['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
      );
    } finally {
      isLoading.value = false;
    }
  }

  /// Fetches enriched active shift with dynamically calculated live figures,
  /// reporting whether the request succeeded and distinguishing network/offline errors.
  Future<CurrentShiftResult> fetchCurrentShiftWithStatus() async {
    if (AppModeController.instance.isOfflineMode) {
      return _fetchOfflineCurrentShift();
    }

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
        final persist = OrderSqlite.instance.saveLocalCashShift({
          ...shift.toJson(),
          if (bizId.isNotEmpty) 'business_id': bizId,
          'location_id': locId ?? 0,
          'sync_status': 'synced',
        });
        _pendingShiftPersist = persist;
        unawaited(persist);
        return CurrentShiftResult(
          requestSucceeded: true,
          isOpen: true,
          shift: shift,
        );
      }

      if (decoded['isOpen'] == false) {
        final closedShiftId = currentShift.value?.id;
        currentShift.value = null;
        isOpen.value = false;
        unawaited(
          OrderSqlite.instance.closeLocalCashShift(
            serverShiftId: closedShiftId,
            businessId: bizId,
            locationId: locId,
          ),
        );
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
      final err = ApiErrorHelper.fromException(e);
      return CurrentShiftResult(
        requestSucceeded: false,
        isOffline: err['offline'] == true,
        isOpen: isOpen.value,
        shift: currentShift.value,
        errorMessage:
            err['message']?.toString() ?? ApiErrorHelper.standardErrorMessage,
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
    if (AppModeController.instance.isOfflineMode) {
      return _openOfflineShift(
        terminalId: terminalId,
        openingFloat: openingFloat,
        notes: notes,
        denominations: denominations,
      );
    }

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
    if (AppModeController.instance.isOfflineMode) {
      return _addOfflineTransaction(
        type: type,
        amount: amount,
        reason: reason,
        notes: notes,
        printSlip: printSlip,
      );
    }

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
    if (AppModeController.instance.isOfflineMode) {
      return _fetchOfflineUncompletedOrders();
    }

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
    if (AppModeController.instance.isOfflineMode) {
      return _closeOfflineShift(
        actualCash: actualCash,
        denominations: denominations,
        closingNotes: closingNotes,
        printZReport: printZReport,
      );
    }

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

        final closedShiftId = active?.id ?? AppConstants.parseInt(data['shift']?['id']);
        currentShift.value = null;
        isOpen.value = false;
        try {
          await SettingsService.instance.setLocalShiftId(null);
        } catch (_) {}
        unawaited(
          OrderSqlite.instance.closeLocalCashShift(
            serverShiftId: closedShiftId > 0 ? closedShiftId : null,
            businessId: bizId,
            locationId: locId,
          ),
        );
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
    if (AppModeController.instance.isOfflineMode || shiftId < 0) {
      final bizId = await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId();
      final local = await OrderSqlite.instance.getActiveLocalCashShift(
        businessId: bizId,
        locationId: locId,
      );
      final active = currentShift.value;
      if (active != null && (shiftId < 0 || active.id == shiftId)) {
        return active.toJson();
      }
      return local;
    }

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
    if (AppModeController.instance.isOfflineMode || shiftId < 0) {
      final summary = await fetchShiftSummary(shiftId, terminalId: terminalId);
      if (summary == null) return null;
      return {
        'success': true,
        'offline': true,
        'shift': summary,
        'transactions': const <dynamic>[],
        'orders': const <dynamic>[],
      };
    }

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
    if (AppModeController.instance.isOfflineMode) {
      final summary = await fetchShiftSummary(-1, terminalId: terminalId);
      final shifts = summary != null
          ? [CashShiftModel.fromJson(summary)]
          : <CashShiftModel>[];
      return {
        'success': true,
        'offline': true,
        'total': shifts.length,
        'page': page,
        'limit': limit,
        'shifts': shifts,
      };
    }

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
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Daily server consolidated reports are unavailable in Offline Mode.',
      };
    }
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
    if (AppModeController.instance.isOfflineMode) {
      return {
        'success': false,
        'offline_mode': true,
        'message': 'Terminal server shift reports are unavailable in Offline Mode.',
      };
    }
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

  // ── Offline Mode Cash Register Helpers ─────────────────────────────────

  /// Persists the active online cash register shift into local SQLite before
  /// switching from Online Mode to Offline Mode so Dine-In and Quick Sale keep
  /// operating seamlessly without triggering a spurious Cash Register popup.
  Future<void> persistActiveShiftForOffline() async {
    final pending = _pendingShiftPersist;
    if (pending != null) {
      try {
        await pending.timeout(const Duration(seconds: 2));
      } catch (_) {}
    }
    if (!isOpen.value) return;
    final bizId = await _resolveBusinessId();
    final locId = await AuthService.instance.getLocationId() ?? 0;
    final active = currentShift.value;
    if (active != null && active.isOpen) {
      await OrderSqlite.instance.saveLocalCashShift({
        ...active.toJson(),
        if (bizId.isNotEmpty) 'business_id': bizId,
        'location_id': locId,
        'sync_status': 'synced',
      });
      return;
    }

    final existing = await OrderSqlite.instance.getActiveLocalCashShift(
      businessId: bizId,
      locationId: locId > 0 ? locId : null,
    );
    if (existing != null) return;

    final shiftId = await SettingsService.instance.getLastSyncedShiftId();
    if (shiftId != null && shiftId > 0) {
      final term = TerminalService.instance.current;
      final user = await AuthService.instance.getStoredUser();
      await OrderSqlite.instance.saveLocalCashShift({
        'id': shiftId,
        'shift_number': 'SHIFT-$shiftId',
        'business_id': bizId,
        'location_id': locId,
        'terminal_id': term?.id ?? 0,
        'terminal_name': term?.terminalName ?? 'Primary POS',
        'terminal_type': term?.terminalType ?? 'Primary',
        'opened_by_user_id': user?.id ?? 0,
        'opened_by_username': user?.username ?? 'Staff',
        'status': 'Open',
        'opened_at': DateTime.now().toUtc().toIso8601String(),
        'opening_float': 0.0,
        'expected_cash': 0.0,
        'sync_status': 'synced',
      });
    }
  }

  /// Checks Cash Register Open/Closed status directly from local SQLite
  /// (`cash_shifts_local`) without making any API call. Updates [isOpen] and
  /// [currentShift] to match the persisted local state.
  Future<bool> validateOfflineCashRegisterFromSqlite() async {
    final status = await _checkOfflineStatus();
    return status.isOpen;
  }

  Future<CashRegisterStatusModel> _checkOfflineStatus({
    int? terminalId,
    int? locationId,
  }) async {
    isLoading.value = true;
    try {
      final bizId = await _resolveBusinessId();
      final locId = locationId ?? await AuthService.instance.getLocationId();
      final local = await OrderSqlite.instance.getActiveLocalCashShift(
        businessId: bizId,
        locationId: locId,
      );
      if (local != null) {
        final shift = CashShiftModel.fromJson(local);
        isOpen.value = true;
        currentShift.value = shift;
        return CashRegisterStatusModel(
          isOpen: true,
          activeShift: shift,
          requestSucceeded: true,
        );
      }

      // When real SQLite is active, trust SQLite strictly: never resurrect a
      // closed or missing shift from stale in-memory state.
      if (OrderSqlite.instance.isPersistent) {
        final latest = await OrderSqlite.instance.getLatestLocalCashShift(
          businessId: bizId,
          locationId: locId,
        );
        if (latest == null && TerminalService.instance.current?.isSub == true) {
          isOpen.value = true;
          return const CashRegisterStatusModel(
            isOpen: true,
            requestSucceeded: true,
          );
        }
        isOpen.value = false;
        currentShift.value = null;
        return const CashRegisterStatusModel(
          isOpen: false,
          requestSucceeded: true,
        );
      }

      // Non-persistent fallback (Web or widget tests with skipDbOpenForTest).
      final active = currentShift.value;
      if (isOpen.value && active != null && active.isOpen) {
        return CashRegisterStatusModel(
          isOpen: true,
          activeShift: active,
          requestSucceeded: true,
        );
      }

      // In Sub-Terminal Offline Mode, Quick Sale runs locally on the device
      // without needing Primary's live online register status.
      if (TerminalService.instance.current?.isSub == true) {
        isOpen.value = true;
        return const CashRegisterStatusModel(
          isOpen: true,
          requestSucceeded: true,
        );
      }

      if (isOpen.value) {
        return const CashRegisterStatusModel(
          isOpen: true,
          requestSucceeded: true,
        );
      }

      isOpen.value = false;
      currentShift.value = null;
      return const CashRegisterStatusModel(
        isOpen: false,
        requestSucceeded: true,
      );
    } finally {
      isLoading.value = false;
    }
  }

  Future<CurrentShiftResult> _fetchOfflineCurrentShift() async {
    final bizId = await _resolveBusinessId();
    final locId = await AuthService.instance.getLocationId();
    final local = await OrderSqlite.instance.getActiveLocalCashShift(
      businessId: bizId,
      locationId: locId,
    );
    if (local != null) {
      final shift = CashShiftModel.fromJson(local);
      currentShift.value = shift;
      isOpen.value = true;
      return CurrentShiftResult(
        requestSucceeded: true,
        isOffline: true,
        isOpen: true,
        shift: shift,
      );
    }
    return CurrentShiftResult(
      requestSucceeded: true,
      isOffline: true,
      isOpen: isOpen.value,
      shift: currentShift.value,
    );
  }

  Future<Map<String, dynamic>> _openOfflineShift({
    required int terminalId,
    required double openingFloat,
    String? notes,
    Map<String, int>? denominations,
  }) async {
    isLoading.value = true;
    try {
      final bizId = await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId() ?? 0;
      final user = await AuthService.instance.getStoredUser();
      final terminal = TerminalService.instance.current;
      final now = DateTime.now();
      final nowIso = now.toUtc().toIso8601String();
      final clientShiftUuid = AppModeController.generateUuidV4();
      final localId = -((now.millisecondsSinceEpoch % 100000000) + 1);
      final shiftNumber =
          'OFF-SH-${now.millisecondsSinceEpoch.toString().substring(7)}';

      final shiftJson = <String, dynamic>{
        'id': localId,
        'client_shift_uuid': clientShiftUuid,
        'shift_number': shiftNumber,
        'business_id': bizId,
        'location_id': locId,
        'terminal_id': terminalId,
        'terminal_name': terminal?.terminalName ?? 'Primary POS',
        'terminal_type': terminal?.terminalType ?? 'Primary',
        'opened_by_user_id': user?.id ?? 0,
        'opened_by_username': user?.username ?? 'Staff',
        'status': 'Open',
        'opened_at': nowIso,
        'opening_float': openingFloat,
        'total_cash_in': 0.0,
        'total_cash_out': 0.0,
        'total_cash_sales': 0.0,
        'total_cash_refunds': 0.0,
        'total_card_sales': 0.0,
        'total_upi_sales': 0.0,
        'total_credits_sales': 0.0,
        'total_points_sales': 0.0,
        'total_other_sales': 0.0,
        'expected_cash': openingFloat,
        'denominations': denominations,
        'opening_notes': notes,
        'sync_status': 'pending',
      };

      await OrderSqlite.instance.saveLocalCashShift(shiftJson);
      await OrderSqlite.instance.addLocalCashFloatTx({
        'client_tx_uuid': AppModeController.generateUuidV4(),
        'client_shift_uuid': clientShiftUuid,
        'shift_id': localId,
        'business_id': bizId,
        'location_id': locId,
        'terminal_id': terminalId,
        'transaction_type': 'Opening Float',
        'amount': openingFloat,
        'reason': 'Opening Float (Offline)',
        'notes': notes,
        'user_id': user?.id ?? 0,
        'username': user?.username ?? 'Staff',
        'sync_status': 'pending',
        'created_at': nowIso,
      });

      final shift = CashShiftModel.fromJson(shiftJson);
      isOpen.value = true;
      currentShift.value = shift;
      try {
        await ReceiptService.openCashDrawer();
      } catch (_) {}
      unawaited(OrderSqlite.instance.refreshAppModeQueueCounts());
      return {'success': true, 'shift_number': shiftNumber, 'offline': true};
    } finally {
      isLoading.value = false;
    }
  }

  Future<Map<String, dynamic>> _addOfflineTransaction({
    required String type,
    required double amount,
    required String reason,
    String? notes,
    bool printSlip = true,
  }) async {
    final bizId = await _resolveBusinessId();
    final locId = await AuthService.instance.getLocationId() ?? 0;
    final user = await AuthService.instance.getStoredUser();
    var local = await OrderSqlite.instance.getActiveLocalCashShift(
      businessId: bizId,
      locationId: locId,
    );
    local ??= currentShift.value?.toJson();
    if (local == null) {
      return {
        'success': false,
        'message': 'No active open cash register shift in Offline Mode.',
      };
    }

    final termId =
        TerminalService.instance.current?.id ?? AppConstants.parseInt(local['terminal_id'], 1);
    final clientShiftUuid = (local['client_shift_uuid']?.toString().trim().isNotEmpty ?? false)
        ? local['client_shift_uuid'].toString().trim()
        : 'server_${local['id'] ?? AppModeController.generateUuidV4()}';
    local['client_shift_uuid'] = clientShiftUuid;

    final nowIso = DateTime.now().toUtc().toIso8601String();
    await OrderSqlite.instance.addLocalCashFloatTx({
      'client_tx_uuid': AppModeController.generateUuidV4(),
      'client_shift_uuid': clientShiftUuid,
      'shift_id': local['id'],
      'business_id': bizId,
      'location_id': locId,
      'terminal_id': termId,
      'transaction_type': type,
      'amount': amount,
      'reason': reason,
      'notes': notes,
      'user_id': user?.id ?? 0,
      'username': user?.username ?? 'Staff',
      'sync_status': 'pending',
      'created_at': nowIso,
    });

    var cashIn = AppConstants.parseDouble(local['total_cash_in']);
    var cashOut = AppConstants.parseDouble(local['total_cash_out']);
    if (type == 'Cash In') {
      cashIn += amount;
    } else if (type == 'Cash Out' || type == 'Safe Drop') {
      cashOut += amount;
    }
    local['total_cash_in'] = cashIn;
    local['total_cash_out'] = cashOut;
    final opening = AppConstants.parseDouble(local['opening_float']);
    final cashSales = AppConstants.parseDouble(local['total_cash_sales']);
    final cashRefunds = AppConstants.parseDouble(local['total_cash_refunds']);
    local['expected_cash'] = opening + cashIn + cashSales - cashOut - cashRefunds;
    local['location_id'] = locId;
    local['sync_status'] = 'pending';

    await OrderSqlite.instance.saveLocalCashShift(local);
    currentShift.value = CashShiftModel.fromJson(local);

    try {
      await ReceiptService.openCashDrawer();
      if (printSlip && type != 'No Sale') {
        await ReceiptService.printCashMovementSlip(
          slipType: type.toUpperCase(),
          shiftNumber: local['shift_number']?.toString() ?? 'OFFLINE',
          terminalName: local['terminal_name']?.toString() ?? 'Primary POS',
          cashierName: user?.username ?? 'Cashier',
          amount: amount,
          reason: reason,
          notes: notes,
        );
      }
    } catch (_) {}

    unawaited(OrderSqlite.instance.refreshAppModeQueueCounts());
    return {
      'success': true,
      'message': 'Offline $type recorded.',
      'offline': true,
    };
  }

  Future<UncompletedOrdersSummary?> _fetchOfflineUncompletedOrders() async {
    final bizId = await _resolveBusinessId();
    final locId = await AuthService.instance.getLocationId();
    final pendingRes = await OrderSqlite.instance.queryLocalOrders(
      businessId: bizId,
      locationId: locId,
      orderStatus: 'Pending',
      page: 1,
      limit: 500,
    );
    final kitchenRes = await OrderSqlite.instance.queryLocalOrders(
      businessId: bizId,
      locationId: locId,
      orderStatus: 'KitchenIn',
      page: 1,
      limit: 500,
    );
    final all = <Map<String, dynamic>>[
      ...(pendingRes['orders'] as List<Map<String, dynamic>>? ?? const []),
      ...(kitchenRes['orders'] as List<Map<String, dynamic>>? ?? const []),
    ];

    int dinePending = 0, dineKitchen = 0;
    int takePending = 0, takeKitchen = 0;
    for (final o in all) {
      final t = (o['order_type'] ?? '').toString();
      final s = (o['order_status'] ?? '').toString();
      if (t == 'Dine-In') {
        if (s == 'Pending') dinePending++;
        if (s == 'KitchenIn') dineKitchen++;
      } else {
        if (s == 'Pending') takePending++;
        if (s == 'KitchenIn') takeKitchen++;
      }
    }
    return UncompletedOrdersSummary.fromJson({
      'dine_in_total': dinePending + dineKitchen,
      'dine_in_pending': dinePending,
      'dine_in_kitchen_in': dineKitchen,
      'takeaway_total': takePending + takeKitchen,
      'takeaway_pending': takePending,
      'takeaway_kitchen_in': takeKitchen,
      'total': all.length,
    });
  }

  Future<Map<String, dynamic>> _closeOfflineShift({
    required double actualCash,
    Map<String, dynamic>? denominations,
    String? closingNotes,
    bool printZReport = true,
  }) async {
    isLoading.value = true;
    try {
      final uncompleted = await _fetchOfflineUncompletedOrders();
      if (uncompleted != null && uncompleted.hasUncompletedOrders) {
        return {
          'success': false,
          'message':
              'Please complete active offline Pending/KitchenIn orders before closing the register.',
          'has_uncompleted_orders': true,
          'uncompleted_orders': uncompleted,
        };
      }

      final bizId = await _resolveBusinessId();
      final locId = await AuthService.instance.getLocationId() ?? 0;
      final user = await AuthService.instance.getStoredUser();
      var local = await OrderSqlite.instance.getActiveLocalCashShift(
        businessId: bizId,
        locationId: locId,
      );
      local ??= currentShift.value?.toJson();
      if (local == null) {
        return {'success': false, 'message': 'No active offline cash shift found.'};
      }

      final nowIso = DateTime.now().toUtc().toIso8601String();
      final expectedCash = AppConstants.parseDouble(local['expected_cash']);
      final discrepancy = double.parse((actualCash - expectedCash).toStringAsFixed(2));
      final clientShiftUuid = (local['client_shift_uuid']?.toString().trim().isNotEmpty ?? false)
          ? local['client_shift_uuid'].toString().trim()
          : 'server_${local['id'] ?? AppModeController.generateUuidV4()}';
      local['client_shift_uuid'] = clientShiftUuid;
      local['status'] = 'Closed';
      local['closed_at'] = nowIso;
      local['closed_by_user_id'] = user?.id;
      local['closed_by_username'] = user?.username ?? 'Staff';
      local['actual_cash'] = actualCash;
      local['discrepancy'] = discrepancy;
      if (denominations != null && denominations.isNotEmpty) {
        local['denominations'] = denominations;
      }
      if (closingNotes != null && closingNotes.isNotEmpty) {
        local['closing_notes'] = closingNotes;
      }
      local['location_id'] = locId;
      local['sync_status'] = 'pending';

      await OrderSqlite.instance.saveLocalCashShift(local);
      await OrderSqlite.instance.addLocalCashFloatTx({
        'client_tx_uuid': AppModeController.generateUuidV4(),
        'client_shift_uuid': clientShiftUuid,
        'shift_id': local['id'],
        'business_id': bizId,
        'location_id': locId,
        'terminal_id': local['terminal_id'] ?? TerminalService.instance.current?.id ?? 1,
        'transaction_type': 'Closing Count',
        'amount': actualCash,
        'reason': 'Offline Register Close',
        'notes': closingNotes,
        'user_id': user?.id ?? 0,
        'username': user?.username ?? 'Staff',
        'sync_status': 'pending',
        'created_at': nowIso,
      });

      try {
        await ReceiptService.openCashDrawer();
        if (printZReport) {
          await ReceiptService.printShiftZReport(
            summary: local,
            includeDetailedRevenue: true,
          );
        }
      } catch (_) {}

      currentShift.value = null;
      isOpen.value = false;
      try {
        await SettingsService.instance.setLocalShiftId(null);
      } catch (_) {}
      unawaited(OrderSqlite.instance.refreshAppModeQueueCounts());
      return {
        'success': true,
        'message': 'Offline shift closed locally.',
        'shift': local,
        'offline': true,
      };
    } finally {
      isLoading.value = false;
    }
  }

  /// Updates local cash shift live figures immediately when a Completed order
  /// is settled offline.
  Future<void> recordOfflineOrderSale(Map<String, dynamic> order) async {
    try {
      final status = (order['order_status'] ?? '').toString();
      if (status != 'Completed') return;
      final bizId = order['business_id']?.toString() ?? await _resolveBusinessId();
      final locId = AppConstants.parseInt(
        order['location_id'],
        await AuthService.instance.getLocationId() ?? 0,
      );
      final local = await OrderSqlite.instance.getActiveLocalCashShift(
        businessId: bizId,
        locationId: locId > 0 ? locId : null,
      );
      if (local == null) return;

      final payments = (order['payments'] is List)
          ? (order['payments'] as List).whereType<Map>()
          : const <Map>[];
      final fallbackMethod = (order['payment_method'] ?? 'Cash').toString().toLowerCase();
      final totalAmount = AppConstants.parseDouble(order['total_amount']);

      double cashAdd = 0, cardAdd = 0, upiAdd = 0, creditsAdd = 0, pointsAdd = 0, otherAdd = 0;
      if (payments.isNotEmpty) {
        for (final p in payments) {
          final m = (p['payment_method'] ?? p['method'] ?? '').toString().toLowerCase();
          final amt = AppConstants.parseDouble(p['amount']);
          if (m.contains('cash')) {
            cashAdd += amt;
          } else if (m.contains('card') || m.contains('debit') || m.contains('credit card')) {
            cardAdd += amt;
          } else if (m.contains('upi') || m.contains('paynow') || m.contains('qr')) {
            upiAdd += amt;
          } else if (m.contains('credit')) {
            creditsAdd += amt;
          } else if (m.contains('point')) {
            pointsAdd += amt;
          } else {
            otherAdd += amt;
          }
        }
      } else {
        if (fallbackMethod.contains('cash')) {
          cashAdd = totalAmount;
        } else if (fallbackMethod.contains('card')) {
          cardAdd = totalAmount;
        } else if (fallbackMethod.contains('upi')) {
          upiAdd = totalAmount;
        } else if (fallbackMethod.contains('credit')) {
          creditsAdd = totalAmount;
        } else if (fallbackMethod.contains('point')) {
          pointsAdd = totalAmount;
        } else {
          otherAdd = totalAmount;
        }
      }

      local['total_cash_sales'] = AppConstants.parseDouble(local['total_cash_sales']) + cashAdd;
      local['total_card_sales'] = AppConstants.parseDouble(local['total_card_sales']) + cardAdd;
      local['total_upi_sales'] = AppConstants.parseDouble(local['total_upi_sales']) + upiAdd;
      local['total_credits_sales'] = AppConstants.parseDouble(local['total_credits_sales']) + creditsAdd;
      local['total_points_sales'] = AppConstants.parseDouble(local['total_points_sales']) + pointsAdd;
      local['total_other_sales'] = AppConstants.parseDouble(local['total_other_sales']) + otherAdd;
      if (cashAdd > 0) {
        local['live_cash_order_count'] = AppConstants.parseInt(local['live_cash_order_count']) + 1;
      }

      final opening = AppConstants.parseDouble(local['opening_float']);
      final cashIn = AppConstants.parseDouble(local['total_cash_in']);
      final cashOut = AppConstants.parseDouble(local['total_cash_out']);
      final cashSales = AppConstants.parseDouble(local['total_cash_sales']);
      final cashRefunds = AppConstants.parseDouble(local['total_cash_refunds']);
      local['expected_cash'] = opening + cashIn + cashSales - cashOut - cashRefunds;
      local['total_collection'] = AppConstants.parseDouble(local['total_collection']) + totalAmount;
      local['total_shift_revenue'] = AppConstants.parseDouble(local['total_shift_revenue']) +
          AppConstants.parseDouble(order['subtotal']);

      await OrderSqlite.instance.saveLocalCashShift(local);
      currentShift.value = CashShiftModel.fromJson(local);
    } catch (e) {
      debugPrint('[CashFloatService] recordOfflineOrderSale error: $e');
    }
  }
}
