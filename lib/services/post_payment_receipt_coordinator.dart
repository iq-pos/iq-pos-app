import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../constants/app_constants.dart';
import '../data/order_sqlite.dart';
import '../models/printer_settings_model.dart';
import '../models/receipt_model.dart';
import '../models/tax_model.dart';
import '../printing/esc_pos.dart';
import '../services/app_mode_controller.dart';
import '../services/auth_service.dart';
import '../services/business_module_service.dart';
import '../services/location_service.dart';
import '../services/order_service.dart';
import '../services/print_gate.dart';
import '../services/printer_service.dart';
import '../services/receipt_service.dart';
import '../services/settings_service.dart';
import '../services/terminal_service.dart';

enum PostPaymentPrintState { printing, ok, noPrinter, error }

/// Public descriptor of an unfinished durable print job requiring cashier
/// attention (either crashed mid-send `'in_progress'` or exhausted `'failed'`).
@immutable
class PendingPrintJobEntry {
  final int id;
  final String jobKey;
  final int orderId;
  final String orderNumber;
  final String orderType;
  final String jobType; // 'customer_receipt' | 'kitchen_ticket' | 'kitchen_delta'
  final String status; // 'pending' | 'in_progress' | 'failed'
  final int? batchId;
  final int retryCount;
  final int maxRetries;
  final String? lastError;
  final bool isOfflineOrder;
  final String? businessName;
  final Map<String, dynamic> payload;
  final DateTime createdAt;

  const PendingPrintJobEntry({
    required this.id,
    required this.jobKey,
    required this.orderId,
    required this.orderNumber,
    required this.orderType,
    required this.jobType,
    required this.status,
    this.batchId,
    required this.retryCount,
    required this.maxRetries,
    this.lastError,
    required this.isOfflineOrder,
    this.businessName,
    required this.payload,
    required this.createdAt,
  });

  bool get isAmbiguous => status == 'in_progress';

  String get displayLabel => switch (jobType) {
        'kitchen_ticket' => 'Kitchen Ticket',
        'kitchen_delta' => 'Kitchen Amendment',
        _ => 'Customer Receipt',
      };

  static PendingPrintJobEntry fromRow(Map<String, dynamic> row) {
    Map<String, dynamic> parsedPayload = const {};
    final rawPayload = row['payload_json'];
    if (rawPayload is String && rawPayload.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawPayload);
        if (decoded is Map) {
          parsedPayload = Map<String, dynamic>.from(decoded);
        }
      } catch (_) {}
    }
    return PendingPrintJobEntry(
      id: AppConstants.parseInt(row['id']),
      jobKey: row['job_key']?.toString() ?? '',
      orderId: AppConstants.parseInt(row['order_id']),
      orderNumber: row['order_number']?.toString() ?? 'ORD',
      orderType: row['order_type']?.toString() ?? 'QuickSale',
      jobType: row['job_type']?.toString() ?? 'customer_receipt',
      status: row['status']?.toString() ?? 'failed',
      batchId: row['batch_id'] != null ? AppConstants.parseInt(row['batch_id']) : null,
      retryCount: AppConstants.parseInt(row['retry_count']),
      maxRetries: AppConstants.parseInt(row['max_retries'], 3),
      lastError: row['last_error']?.toString(),
      isOfflineOrder: AppConstants.parseInt(row['is_offline_order']) == 1,
      businessName: row['business_name']?.toString(),
      payload: parsedPayload,
      createdAt:
          DateTime.tryParse(row['created_at']?.toString() ?? '') ?? DateTime.now(),
    );
  }
}

@immutable
class ReceiptPreviewLiveState {
  final PostPaymentPrintState printState;
  final String? statusPrinterName;
  final String? statusMessage;
  final PrinterSettings? defaultPrinter;
  final Uint8List? logoBytes;
  final OrderReceiptDisplaySettings receiptDisplay;
  final String? loggedInUserName;
  final String? loggedInUserRole;
  final String? businessName;
  final int? pointsEarned;
  final int? pointsRedeemed;

  const ReceiptPreviewLiveState({
    this.printState = PostPaymentPrintState.printing,
    this.statusPrinterName,
    this.statusMessage,
    this.defaultPrinter,
    this.logoBytes,
    this.receiptDisplay = const OrderReceiptDisplaySettings(),
    this.loggedInUserName,
    this.loggedInUserRole,
    this.businessName,
    this.pointsEarned,
    this.pointsRedeemed,
  });

  ReceiptPreviewLiveState copyWith({
    PostPaymentPrintState? printState,
    String? statusPrinterName,
    String? statusMessage,
    PrinterSettings? defaultPrinter,
    Uint8List? logoBytes,
    OrderReceiptDisplaySettings? receiptDisplay,
    String? loggedInUserName,
    String? loggedInUserRole,
    String? businessName,
    int? pointsEarned,
    int? pointsRedeemed,
  }) {
    return ReceiptPreviewLiveState(
      printState: printState ?? this.printState,
      statusPrinterName: statusPrinterName ?? this.statusPrinterName,
      statusMessage: statusMessage ?? this.statusMessage,
      defaultPrinter: defaultPrinter ?? this.defaultPrinter,
      logoBytes: logoBytes ?? this.logoBytes,
      receiptDisplay: receiptDisplay ?? this.receiptDisplay,
      loggedInUserName: loggedInUserName ?? this.loggedInUserName,
      loggedInUserRole: loggedInUserRole ?? this.loggedInUserRole,
      businessName: businessName ?? this.businessName,
      pointsEarned: pointsEarned ?? this.pointsEarned,
      pointsRedeemed: pointsRedeemed ?? this.pointsRedeemed,
    );
  }
}

/// Immutable snapshot used to refresh Dine-In loyalty points asynchronously
/// after the Customer Receipt Preview is already visible.
@immutable
class DineInPointsPreviewInputs {
  final int? customerId;
  final double qualifyingAmount;
  final String paymentMethod;
  final List<Map<String, dynamic>>? splitPayments;
  final int? explicitPointsUsed;

  const DineInPointsPreviewInputs({
    required this.customerId,
    required this.qualifyingAmount,
    required this.paymentMethod,
    this.splitPayments,
    this.explicitPointsUsed,
  });

  Map<String, dynamic> toJson() => {
        'customer_id': customerId,
        'qualifying_amount': qualifyingAmount,
        'payment_method': paymentMethod,
        if (splitPayments != null) 'split_payments': splitPayments,
        'explicit_points_used': explicitPointsUsed,
      };

  static DineInPointsPreviewInputs? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final m = Map<String, dynamic>.from(raw);
    final rawSplits = m['split_payments'];
    return DineInPointsPreviewInputs(
      customerId: m['customer_id'] != null ? AppConstants.parseInt(m['customer_id']) : null,
      qualifyingAmount: AppConstants.parseDouble(m['qualifying_amount']),
      paymentMethod: m['payment_method']?.toString() ?? 'Cash',
      splitPayments: rawSplits is List
          ? rawSplits
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList(growable: false)
          : null,
      explicitPointsUsed: m['explicit_points_used'] != null
          ? AppConstants.parseInt(m['explicit_points_used'])
          : null,
    );
  }
}

class PostPaymentReceiptJob {
  final ValueNotifier<ReceiptPreviewLiveState> liveState;
  final Future<void> customerDone;
  final Future<void>? kitchenDone;

  PostPaymentReceiptJob({
    required this.liveState,
    required this.customerDone,
    this.kitchenDone,
  });

  Future<void> get allDone async {
    await Future.wait([
      customerDone,
      ?kitchenDone,
    ]);
  }
}

/// Runs all post-payment tasks (kitchen ticket + two-phase claim/settle +
/// detail fetch, display metadata, logo reading, loyalty points refresh,
/// printer init/connect, customer thermal receipt printing, and USB labels)
/// independently of [ReceiptPreviewDialog]'s `State` and `mounted` lifecycle,
/// backed by the durable SQLite `print_jobs` queue in [OrderSqlite].
///
/// Closing the preview or navigating away NEVER cancels any in-flight job.
class PostPaymentReceiptCoordinator {
  PostPaymentReceiptCoordinator._();
  static final PostPaymentReceiptCoordinator instance =
      PostPaymentReceiptCoordinator._();

  static const Duration kKitchenRecoveryWindow = Duration(minutes: 15);
  static const Duration kCustomerRecoveryWindow = Duration(minutes: 30);

  final Set<Future<void>> _activeJobs = <Future<void>>{};
  final Map<int, Timer> _retryTimers = <int, Timer>{};

  /// Unfinished durable jobs that require cashier attention (either crashed
  /// mid-send `'in_progress'` or exhausted `'failed'`). Empty in normal flow.
  final ValueNotifier<List<PendingPrintJobEntry>> attentionJobs =
      ValueNotifier<List<PendingPrintJobEntry>>(const []);

  /// Synchronous in-memory business name fallback so the initial receipt
  /// preview renders on the very first frame after `placeOrder()` succeeds.
  static String? resolveCachedBusinessName() {
    final fromModule = BusinessModuleService.instance.currentConfig.companyName;
    if (fromModule.trim().isNotEmpty) {
      return fromModule.trim();
    }
    final fromUser = AuthService.instance.activeUserNotifier.value?.companyName;
    if (fromUser != null && fromUser.trim().isNotEmpty) {
      return fromUser.trim();
    }
    return null;
  }

  Future<({String businessId, int locationId, int terminalId})>
      _resolveActiveScope() async {
    final biz = AuthService.instance.activeUserNotifier.value?.businessId
            .trim() ??
        (await AuthService.instance.getBusinessId()) ??
        '';
    final loc = LocationService.instance.currentLocationId ??
        (await AuthService.instance.getLocationId()) ??
        0;
    final term = TerminalService.instance.current?.id ?? 0;
    return (businessId: biz, locationId: loc, terminalId: term);
  }

  Future<void> _track(Future<void> task) {
    _activeJobs.add(task);
    return task.whenComplete(() => _activeJobs.remove(task));
  }

  @visibleForTesting
  Future<void> waitForIdle() async {
    while (_activeJobs.isNotEmpty) {
      final snapshot = List<Future<void>>.from(_activeJobs);
      await Future.wait(snapshot.map((f) => f.catchError((_) {})));
    }
  }

  @visibleForTesting
  void resetForTests() {
    for (final timer in _retryTimers.values) {
      timer.cancel();
    }
    _retryTimers.clear();
    attentionJobs.value = const [];
  }

  /// Refreshes [attentionJobs] from SQLite for the active business/location/terminal.
  Future<void> refreshAttentionJobs() async {
    final scope = await _resolveActiveScope();
    if (scope.businessId.isEmpty) {
      attentionJobs.value = const [];
      return;
    }
    final rows = await OrderSqlite.instance.getUnfinishedPrintJobs(
      businessId: scope.businessId,
      locationId: scope.locationId,
      terminalId: scope.terminalId,
    );
    final entries = <PendingPrintJobEntry>[];
    for (final row in rows) {
      final entry = PendingPrintJobEntry.fromRow(row);
      if (entry.status == 'in_progress') {
        entries.add(entry);
      } else if (entry.status == 'failed' &&
          !_retryTimers.containsKey(entry.id) &&
          (row['next_retry_at'] == null ||
              entry.retryCount >= entry.maxRetries)) {
        entries.add(entry);
      }
    }
    attentionJobs.value = List<PendingPrintJobEntry>.unmodifiable(entries);
  }

  /// Called from `startActiveTerminalServices()` on launch (online & offline)
  /// to recover unfinished durable print jobs for the active terminal.
  Future<void> recoverPendingJobs() async {
    await OrderSqlite.instance.purgeOldPrintJobs(olderThanDays: 7);
    if (!PrintGate.allowed ||
        !TerminalService.instance.isCurrentTerminalReceiptPrintEnabled()) {
      attentionJobs.value = const [];
      return;
    }

    final scope = await _resolveActiveScope();
    if (scope.businessId.isEmpty) {
      attentionJobs.value = const [];
      return;
    }

    final rows = await OrderSqlite.instance.getUnfinishedPrintJobs(
      businessId: scope.businessId,
      locationId: scope.locationId,
      terminalId: scope.terminalId,
    );
    final now = DateTime.now();

    for (final row in rows) {
      final entry = PendingPrintJobEntry.fromRow(row);
      if (entry.status == 'pending') {
        final maxAge = entry.jobType == 'customer_receipt'
            ? kCustomerRecoveryWindow
            : kKitchenRecoveryWindow;
        if (now.difference(entry.createdAt) <= maxAge) {
          unawaited(_track(_executePersistedJob(entry)));
        } else {
          await OrderSqlite.instance.markPrintJobFailed(
            entry.id,
            'Expired before printing.',
            retryable: false,
          );
        }
      }
      // `'in_progress'` rows crashed mid-send: NEVER auto-print blindly to
      // avoid duplicate kitchen cooking; they surface in [attentionJobs].
    }

    await refreshAttentionJobs();
  }

  Future<void> retryAttentionJob(PendingPrintJobEntry entry) async {
    _retryTimers.remove(entry.id)?.cancel();
    await _track(_executePersistedJob(entry, isManualRetry: true));
    await refreshAttentionJobs();
  }

  Future<void> dismissAttentionJob(
    PendingPrintJobEntry entry, {
    bool settleAsPrinted = false,
  }) async {
    _retryTimers.remove(entry.id)?.cancel();
    if (settleAsPrinted &&
        entry.batchId != null &&
        entry.batchId! > 0 &&
        !entry.isOfflineOrder &&
        entry.orderId > 0) {
      try {
        await OrderService.instance.settleKitchenBatch(
          entry.orderId,
          entry.batchId!,
          printed: true,
        );
      } catch (_) {}
    }
    await OrderSqlite.instance.markPrintJobDismissed(entry.id);
    await refreshAttentionJobs();
  }

  /// Quick Sale entry point: persists durable `'pending'` rows locally (~1-3 ms)
  /// before returning so the preview displays immediately while both pipelines
  /// run independently in the background.
  PostPaymentReceiptJob startQuickSalePostPayment({
    required ReceiptOrder order,
    required List<ReceiptItem> items,
    required Map<String, dynamic> kitchenOrderSnapshot,
    required bool shouldPrintKitchen,
    String? initialBusinessName,
  }) {
    final safeKitchenOrder = Map<String, dynamic>.from(kitchenOrderSnapshot);
    final orderId = AppConstants.parseInt(safeKitchenOrder['id']);
    final orderNumber = order.orderNumber ??
        safeKitchenOrder['order_number']?.toString() ??
        'ORD';
    final isOffline = AppModeController.instance.isOfflineMode || orderId < 0;

    Future<void>? kitchenFuture;
    if (shouldPrintKitchen) {
      kitchenFuture = _track(
        _enqueueAndRunQuickSaleKitchen(
          orderId: orderId,
          orderNumber: orderNumber,
          kitchenOrderSnapshot: safeKitchenOrder,
          businessName: initialBusinessName,
          isOfflineOrder: isOffline,
        ),
      );
    }

    final liveNotifier = ValueNotifier<ReceiptPreviewLiveState>(
      ReceiptPreviewLiveState(
        businessName: initialBusinessName,
        pointsEarned: order.pointsEarned,
        pointsRedeemed: order.pointsRedeemed,
      ),
    );
    final customerFuture = _track(
      _enqueueAndRunCustomerReceipt(
        orderId: orderId,
        orderNumber: orderNumber,
        orderType: OrderService.typeQuickSale,
        liveNotifier: liveNotifier,
        baseOrder: order,
        items: List<ReceiptItem>.unmodifiable(items),
        initialBusinessName: initialBusinessName,
        isOfflineOrder: isOffline,
        persistJob: true,
      ),
    );

    return PostPaymentReceiptJob(
      liveState: liveNotifier,
      customerDone: customerFuture,
      kitchenDone: kitchenFuture,
    );
  }

  /// Dine-In entry point: persists durable `'pending'` rows locally before
  /// returning so the preview displays immediately while kitchen delta
  /// (claim -> fetchFullOrder -> print -> settle) and customer receipt run.
  PostPaymentReceiptJob startDineInPostPayment({
    required ReceiptOrder order,
    required List<ReceiptItem> items,
    required int orderId,
    required String orderNumber,
    required bool shouldPrintKitchenDelta,
    required DineInPointsPreviewInputs pointsInputs,
    String? initialBusinessName,
  }) {
    final isOffline = AppModeController.instance.isOfflineMode || orderId < 0;

    Future<void>? kitchenFuture;
    if (shouldPrintKitchenDelta && orderId != 0) {
      kitchenFuture = _track(
        _enqueueAndRunDineInKitchenDelta(
          orderId: orderId,
          orderNumber: orderNumber,
          businessName: initialBusinessName,
          isOfflineOrder: isOffline,
        ),
      );
    }

    final liveNotifier = ValueNotifier<ReceiptPreviewLiveState>(
      ReceiptPreviewLiveState(
        businessName: initialBusinessName,
        pointsEarned: order.pointsEarned,
        pointsRedeemed: order.pointsRedeemed,
      ),
    );
    final customerFuture = _track(
      _enqueueAndRunCustomerReceipt(
        orderId: orderId,
        orderNumber: orderNumber,
        orderType: OrderService.typeDineIn,
        liveNotifier: liveNotifier,
        baseOrder: order,
        items: List<ReceiptItem>.unmodifiable(items),
        initialBusinessName: initialBusinessName,
        dineInPointsInputs: pointsInputs,
        isOfflineOrder: isOffline,
        persistJob: true,
      ),
    );

    return PostPaymentReceiptJob(
      liveState: liveNotifier,
      customerDone: customerFuture,
      kitchenDone: kitchenFuture,
    );
  }

  /// Generic customer-receipt background pipeline (used for direct
  /// [ReceiptPreviewDialog] opens / manual reprints — non-persisted so
  /// reprints never collide with the original order's `print_jobs` key).
  PostPaymentReceiptJob startCustomerReceiptJob({
    required ReceiptOrder order,
    required List<ReceiptItem> items,
    String? initialBusinessName,
    DineInPointsPreviewInputs? dineInPointsInputs,
  }) {
    final liveNotifier = ValueNotifier<ReceiptPreviewLiveState>(
      ReceiptPreviewLiveState(
        businessName: initialBusinessName,
        pointsEarned: order.pointsEarned,
        pointsRedeemed: order.pointsRedeemed,
      ),
    );
    final customerFuture = _track(
      _enqueueAndRunCustomerReceipt(
        orderId: 0,
        orderNumber: order.orderNumber ?? 'ORD',
        orderType: order.orderType ?? OrderService.typeQuickSale,
        liveNotifier: liveNotifier,
        baseOrder: order,
        items: List<ReceiptItem>.unmodifiable(items),
        initialBusinessName: initialBusinessName,
        dineInPointsInputs: dineInPointsInputs,
        isOfflineOrder: false,
        persistJob: false,
      ),
    );
    return PostPaymentReceiptJob(
      liveState: liveNotifier,
      customerDone: customerFuture,
    );
  }

  Future<void> _enqueueAndRunQuickSaleKitchen({
    required int orderId,
    required String orderNumber,
    required Map<String, dynamic> kitchenOrderSnapshot,
    required String? businessName,
    required bool isOfflineOrder,
  }) async {
    final scope = await _resolveActiveScope();
    final jobId = await OrderSqlite.instance.enqueuePrintJob(
      jobKey: 'kitchen_qs:${scope.businessId}:${orderId != 0 ? orderId : orderNumber}',
      orderId: orderId,
      orderNumber: orderNumber,
      orderType: OrderService.typeQuickSale,
      jobType: 'kitchen_ticket',
      businessId: scope.businessId,
      locationId: scope.locationId,
      terminalId: scope.terminalId,
      payload: {'kitchen_order': kitchenOrderSnapshot},
      businessName: businessName,
      isOfflineOrder: isOfflineOrder,
    );
    await _runQuickSaleKitchen(
      jobId: jobId,
      orderSnapshot: kitchenOrderSnapshot,
      businessName: businessName,
    );
  }

  Future<void> _enqueueAndRunDineInKitchenDelta({
    required int orderId,
    required String orderNumber,
    required String? businessName,
    required bool isOfflineOrder,
  }) async {
    final scope = await _resolveActiveScope();
    final orderRef = {'id': orderId, 'order_number': orderNumber};
    final jobId = await OrderSqlite.instance.enqueuePrintJob(
      jobKey: 'kitchen_di:${scope.businessId}:$orderId:${DateTime.now().microsecondsSinceEpoch}',
      orderId: orderId,
      orderNumber: orderNumber,
      orderType: OrderService.typeDineIn,
      jobType: 'kitchen_delta',
      businessId: scope.businessId,
      locationId: scope.locationId,
      terminalId: scope.terminalId,
      payload: {'order_ref': orderRef},
      businessName: businessName,
      isOfflineOrder: isOfflineOrder,
    );
    await _runDineInKitchenDelta(
      jobId: jobId,
      orderRef: orderRef,
      businessName: businessName,
    );
  }

  Future<void> _enqueueAndRunCustomerReceipt({
    required int orderId,
    required String orderNumber,
    required String orderType,
    required ValueNotifier<ReceiptPreviewLiveState> liveNotifier,
    required ReceiptOrder baseOrder,
    required List<ReceiptItem> items,
    required String? initialBusinessName,
    required bool isOfflineOrder,
    required bool persistJob,
    DineInPointsPreviewInputs? dineInPointsInputs,
  }) async {
    var jobId = 0;
    if (persistJob) {
      final scope = await _resolveActiveScope();
      jobId = await OrderSqlite.instance.enqueuePrintJob(
        jobKey: 'customer:${scope.businessId}:${orderId != 0 ? orderId : orderNumber}',
        orderId: orderId,
        orderNumber: orderNumber,
        orderType: orderType,
        jobType: 'customer_receipt',
        businessId: scope.businessId,
        locationId: scope.locationId,
        terminalId: scope.terminalId,
        payload: {
          'order': _serializeReceiptOrder(baseOrder),
          'items': [for (final it in items) _serializeReceiptItem(it)],
          if (dineInPointsInputs != null)
            'points_inputs': dineInPointsInputs.toJson(),
        },
        businessName: initialBusinessName,
        isOfflineOrder: isOfflineOrder,
      );
    }

    await _runCustomerReceiptPipeline(
      jobId: jobId,
      liveNotifier: liveNotifier,
      baseOrder: baseOrder,
      items: items,
      initialBusinessName: initialBusinessName,
      dineInPointsInputs: dineInPointsInputs,
    );
  }

  Future<void> _executePersistedJob(
    PendingPrintJobEntry entry, {
    bool isManualRetry = false,
  }) async {
    if (entry.jobType == 'kitchen_ticket') {
      final rawOrder = entry.payload['kitchen_order'];
      final orderMap = rawOrder is Map
          ? Map<String, dynamic>.from(rawOrder)
          : {'id': entry.orderId, 'order_number': entry.orderNumber};
      await _runQuickSaleKitchen(
        jobId: entry.id,
        orderSnapshot: orderMap,
        businessName: entry.businessName,
        isManualRetry: isManualRetry,
      );
      return;
    }

    if (entry.jobType == 'kitchen_delta') {
      final rawRef = entry.payload['order_ref'];
      final orderRef = rawRef is Map
          ? Map<String, dynamic>.from(rawRef)
          : {'id': entry.orderId, 'order_number': entry.orderNumber};
      await _runDineInKitchenDelta(
        jobId: entry.id,
        orderRef: orderRef,
        businessName: entry.businessName,
        isManualRetry: isManualRetry,
      );
      return;
    }

    final rawOrder = entry.payload['order'];
    final rawItems = entry.payload['items'];
    if (rawOrder is! Map || rawItems is! List) {
      await OrderSqlite.instance.markPrintJobFailed(
        entry.id,
        'Saved receipt payload is incomplete.',
        retryable: false,
      );
      return;
    }
    final order = _deserializeReceiptOrder(Map<String, dynamic>.from(rawOrder));
    final items = rawItems
        .whereType<Map>()
        .map((m) => _deserializeReceiptItem(Map<String, dynamic>.from(m)))
        .toList(growable: false);
    final pointsInputs =
        DineInPointsPreviewInputs.fromJson(entry.payload['points_inputs']);
    final liveNotifier = ValueNotifier<ReceiptPreviewLiveState>(
      ReceiptPreviewLiveState(
        businessName: entry.businessName,
        pointsEarned: order.pointsEarned,
        pointsRedeemed: order.pointsRedeemed,
      ),
    );
    await _runCustomerReceiptPipeline(
      jobId: entry.id,
      liveNotifier: liveNotifier,
      baseOrder: order,
      items: items,
      initialBusinessName: entry.businessName,
      dineInPointsInputs: pointsInputs,
      isManualRetry: isManualRetry,
    );
  }

  void _scheduleRetry(int jobId, DateTime nextRetryAt) {
    _retryTimers.remove(jobId)?.cancel();
    final delay = nextRetryAt.difference(DateTime.now());
    final safeDelay = delay.isNegative ? Duration.zero : delay;
    _retryTimers[jobId] = Timer(safeDelay, () async {
      _retryTimers.remove(jobId);
      final scope = await _resolveActiveScope();
      if (scope.businessId.isEmpty) return;
      final rows = await OrderSqlite.instance.getUnfinishedPrintJobs(
        businessId: scope.businessId,
        locationId: scope.locationId,
        terminalId: scope.terminalId,
      );
      final match = rows.where((r) => AppConstants.parseInt(r['id']) == jobId);
      if (match.isEmpty) return;
      final entry = PendingPrintJobEntry.fromRow(match.first);
      if (entry.status != 'failed') return;
      await _track(_executePersistedJob(entry));
    });
  }

  Future<void> _handleJobFailure(
    int jobId,
    String error, {
    bool isManualRetry = false,
  }) async {
    if (jobId <= 0) return;
    final res = await OrderSqlite.instance.markPrintJobFailed(
      jobId,
      error,
      retryable: !isManualRetry,
    );
    if (!isManualRetry && res.nextRetryAt != null) {
      _scheduleRetry(jobId, res.nextRetryAt!);
    } else {
      await refreshAttentionJobs();
    }
  }

  Future<void> _runQuickSaleKitchen({
    required int jobId,
    required Map<String, dynamic> orderSnapshot,
    required String? businessName,
    bool isManualRetry = false,
  }) async {
    if (jobId > 0) {
      await OrderSqlite.instance.markPrintJobInProgress(jobId);
    }
    try {
      final res = await ReceiptService.printKitchenTicket(
        order: orderSnapshot,
        businessName: businessName,
        onBatchClaimed: jobId > 0
            ? (batchId) => OrderSqlite.instance.updatePrintJobBatchId(jobId, batchId)
            : null,
      );
      if (res == null || res.success) {
        if (jobId > 0) {
          await OrderSqlite.instance.markPrintJobCompleted(jobId);
          await refreshAttentionJobs();
        }
      } else {
        await _handleJobFailure(
          jobId,
          res.error ?? 'Kitchen printer failed.',
          isManualRetry: isManualRetry,
        );
      }
    } catch (e, st) {
      debugPrint('[PostPayment] Quick Sale kitchen print failed: $e\n$st');
      await _handleJobFailure(jobId, e.toString(), isManualRetry: isManualRetry);
    }
  }

  Future<void> _runDineInKitchenDelta({
    required int jobId,
    required Map<String, dynamic> orderRef,
    required String? businessName,
    bool isManualRetry = false,
  }) async {
    if (jobId > 0) {
      await OrderSqlite.instance.markPrintJobInProgress(jobId);
    }
    try {
      final res = await ReceiptService.printKitchenDelta(
        order: orderRef,
        businessName: businessName,
        onBatchClaimed: jobId > 0
            ? (batchId) => OrderSqlite.instance.updatePrintJobBatchId(jobId, batchId)
            : null,
      );
      if (!res.hadWork || res.skipped || res.printed) {
        if (jobId > 0) {
          await OrderSqlite.instance.markPrintJobCompleted(jobId);
          await refreshAttentionJobs();
        }
      } else {
        await _handleJobFailure(
          jobId,
          res.error ?? 'Kitchen delta print failed.',
          isManualRetry: isManualRetry,
        );
      }
    } catch (e, st) {
      debugPrint('[PostPayment] Dine-In kitchen delta print failed: $e\n$st');
      await _handleJobFailure(jobId, e.toString(), isManualRetry: isManualRetry);
    }
  }

  Future<void> _runCustomerReceiptPipeline({
    required int jobId,
    required ValueNotifier<ReceiptPreviewLiveState> liveNotifier,
    required ReceiptOrder baseOrder,
    required List<ReceiptItem> items,
    String? initialBusinessName,
    DineInPointsPreviewInputs? dineInPointsInputs,
    bool isManualRetry = false,
  }) async {
    if (jobId > 0) {
      await OrderSqlite.instance.markPrintJobInProgress(jobId);
    }
    try {
      // Execute all local metadata & branding reads in parallel without
      // blocking the initial receipt preview render.
      final displayFuture = SettingsService.instance.getOrderReceiptDisplaySettings();
      final userFuture = AuthService.instance.getStoredUser();
      final bizNameFuture = ReceiptService.resolveBusinessName();
      final printerFuture = PrinterService.instance.getDefaultPrinterInfo();
      final pointsFuture = dineInPointsInputs != null
          ? SettingsService.instance.getPointsSettings()
          : Future<({int pointsValue, double minOrderAmount, double redeemAmount})?>.value(null);

      final displaySettings = await displayFuture;
      final storedUser = await userFuture;
      final resolvedBizName = await bizNameFuture;
      final defaultPrinter = await printerFuture;
      final pointsCfg = await pointsFuture;

      String? userName;
      String? userRole;
      if (displaySettings.showUserName && storedUser != null) {
        userName = storedUser.username.trim().isNotEmpty
            ? storedUser.username.trim()
            : storedUser.ownerName.trim();
        userRole = storedUser.role.trim();
      }

      int nextPointsEarned = baseOrder.pointsEarned;
      int nextPointsRedeemed = baseOrder.pointsRedeemed;
      if (dineInPointsInputs != null && pointsCfg != null) {
        nextPointsEarned = SettingsService.calculateEarnedPoints(
          orderStatus: OrderService.statusCompleted,
          customerId: dineInPointsInputs.customerId,
          qualifyingAmount: dineInPointsInputs.qualifyingAmount,
          paymentMethod: dineInPointsInputs.paymentMethod,
          splitPayments: dineInPointsInputs.splitPayments,
          pointsValue: pointsCfg.pointsValue,
          minOrderAmount: pointsCfg.minOrderAmount,
        );
        nextPointsRedeemed = dineInPointsInputs.explicitPointsUsed ??
            ((dineInPointsInputs.splitPayments ?? const <Map<String, dynamic>>[])
                .fold<int>(
              0,
              (acc, sp) {
                final pm =
                    (sp['payment_method'] ?? sp['method'] ?? '').toString();
                if (!SettingsService.isPointsPaymentMethod(pm)) return acc;
                final explicitPts = AppConstants.parseInt(sp['points_used']);
                return acc +
                    (explicitPts > 0
                        ? explicitPts
                        : SettingsService.computePointsRequiredForCurrency(
                            AppConstants.parseDouble(sp['amount']),
                            redeemAmount: pointsCfg.redeemAmount,
                          ));
              },
            ));
      }

      final printerBizName = defaultPrinter?.businessName.trim();
      final effectiveBizName = (printerBizName != null && printerBizName.isNotEmpty)
          ? printerBizName
          : ((resolvedBizName != null && resolvedBizName.trim().isNotEmpty)
              ? resolvedBizName.trim()
              : initialBusinessName);

      // Publish metadata before reading logo bytes so text/address/points appear quickly.
      liveNotifier.value = liveNotifier.value.copyWith(
        defaultPrinter: defaultPrinter,
        receiptDisplay: displaySettings,
        loggedInUserName: userName,
        loggedInUserRole: userRole,
        businessName: effectiveBizName,
        pointsEarned: nextPointsEarned,
        pointsRedeemed: nextPointsRedeemed,
      );

      final logoBytes = await PrinterService.instance
          .readLogoBytes(defaultPrinter?.storeLogoPath);
      liveNotifier.value = liveNotifier.value.copyWith(logoBytes: logoBytes);

      if (!PrintGate.allowed ||
          !TerminalService.instance.isCurrentTerminalReceiptPrintEnabled()) {
        liveNotifier.value = liveNotifier.value.copyWith(
          printState: PostPaymentPrintState.noPrinter,
          statusMessage: 'The printer is no longer connected.',
        );
        if (jobId > 0) {
          await OrderSqlite.instance.markPrintJobCompleted(jobId);
          await refreshAttentionJobs();
        }
        return;
      }

      final effectiveOrder = (nextPointsEarned != baseOrder.pointsEarned ||
              nextPointsRedeemed != baseOrder.pointsRedeemed)
          ? baseOrder.copyWithPoints(
              pointsEarned: nextPointsEarned,
              pointsRedeemed: nextPointsRedeemed,
            )
          : baseOrder;

      final receipt = ReceiptData(
        businessName: effectiveBizName,
        order: effectiveOrder,
        items: items,
        paperSize: defaultPrinter?.paperSize ?? PaperSize.mm80,
        showUserNameOnReceipt: displaySettings.showUserName,
        showUserRoleOnReceipt: displaySettings.effectiveShowUserRole,
        showCustomerDetailsOnReceipt: displaySettings.showCustomerName,
        receiptUserName: userName,
        receiptUserRole: userRole,
        showProductTaxInSummary: displaySettings.showProductTaxInSummary,
        productWiseTaxPrint: displaySettings.productWiseTaxPrint,
      );

      final result = await PrinterService.instance.printReceipt(receipt);
      if (result.success) {
        liveNotifier.value = liveNotifier.value.copyWith(
          printState: PostPaymentPrintState.ok,
          statusPrinterName: result.printerName,
        );
        if (jobId > 0) {
          await OrderSqlite.instance.markPrintJobCompleted(jobId);
          await refreshAttentionJobs();
        }
      } else {
        liveNotifier.value = liveNotifier.value.copyWith(
          printState: PostPaymentPrintState.error,
          statusMessage: 'The printer is no longer connected.',
        );
        await _handleJobFailure(
          jobId,
          result.error ?? 'The printer is no longer connected.',
          isManualRetry: isManualRetry,
        );
      }
    } catch (e, st) {
      debugPrint('[PostPayment] Customer receipt print failed: $e\n$st');
      liveNotifier.value = liveNotifier.value.copyWith(
        printState: PostPaymentPrintState.error,
        statusMessage: 'The printer is no longer connected.',
      );
      await _handleJobFailure(jobId, e.toString(), isManualRetry: isManualRetry);
    }
  }

  // ── Durable JSON serialization helpers for `customer_receipt` jobs ──

  static Map<String, dynamic> _serializeSubItem(ReceiptSubItem sub) => {
        'id': sub.id,
        'name': sub.name,
        'price': sub.price,
        'quantity': sub.quantity,
        if (sub.modifiers.isNotEmpty)
          'modifiers': [for (final m in sub.modifiers) _serializeSubItem(m)],
      };

  static ReceiptSubItem _deserializeSubItem(Map<String, dynamic> m) {
    final rawMods = m['modifiers'];
    return ReceiptSubItem(
      id: AppConstants.parseInt(m['id']),
      name: m['name']?.toString() ?? '',
      price: AppConstants.parseDouble(m['price']),
      quantity: AppConstants.parseInt(m['quantity'], 1),
      modifiers: rawMods is List
          ? rawMods
              .whereType<Map>()
              .map((e) => _deserializeSubItem(Map<String, dynamic>.from(e)))
              .toList(growable: false)
          : const [],
    );
  }

  static Map<String, dynamic> _serializeReceiptItem(ReceiptItem it) => {
        'cart_item_id': it.cartItemId,
        'product_id': it.productId,
        'category_id': it.categoryId,
        'label_printer_enabled': it.labelPrinterEnabled,
        'name': it.name,
        'quantity': it.quantity,
        'line_total': it.lineTotal,
        'refunded_quantity': it.refundedQuantity,
        'is_refunded': it.isRefunded,
        'combo_items': [for (final c in it.comboItems) _serializeSubItem(c)],
        'selected_modifiers': [
          for (final m in it.selectedModifiers) _serializeSubItem(m),
        ],
        'raw_sub_lines': it.rawSubLines,
        'product_tax_amount': it.productTaxAmount,
        'has_product_based_tax': it.hasProductBasedTax,
      };

  static ReceiptItem _deserializeReceiptItem(Map<String, dynamic> m) {
    final rawCombos = m['combo_items'];
    final rawMods = m['selected_modifiers'];
    final rawLines = m['raw_sub_lines'];
    return ReceiptItem(
      cartItemId: AppConstants.parseInt(m['cart_item_id']),
      productId: m['product_id'] != null ? AppConstants.parseInt(m['product_id']) : null,
      categoryId: m['category_id'] != null ? AppConstants.parseInt(m['category_id']) : null,
      labelPrinterEnabled: m['label_printer_enabled'] as bool?,
      name: m['name']?.toString() ?? '',
      quantity: AppConstants.parseInt(m['quantity'], 1),
      lineTotal: AppConstants.parseDouble(m['line_total']),
      refundedQuantity: AppConstants.parseInt(m['refunded_quantity']),
      isRefunded: m['is_refunded'] == true,
      comboItems: rawCombos is List
          ? rawCombos
              .whereType<Map>()
              .map((e) => _deserializeSubItem(Map<String, dynamic>.from(e)))
              .toList(growable: false)
          : const [],
      selectedModifiers: rawMods is List
          ? rawMods
              .whereType<Map>()
              .map((e) => _deserializeSubItem(Map<String, dynamic>.from(e)))
              .toList(growable: false)
          : const [],
      rawSubLines: rawLines is List
          ? rawLines.map((e) => e.toString()).toList(growable: false)
          : const [],
      productTaxAmount: AppConstants.parseDouble(m['product_tax_amount']),
      hasProductBasedTax: m['has_product_based_tax'] == true,
    );
  }

  static Map<String, dynamic> _serializeCoupon(ReceiptCouponEntry c) => {
        'coupon_id': c.couponId,
        'coupon_name': c.couponName,
        'coupon_code': c.couponCode,
        'coupon_type': c.couponType,
        'deduction_mode': c.deductionMode,
        'quantity': c.quantity,
        'unit_discount_amount': c.unitDiscountAmount,
        'actual_discount_amount': c.actualDiscountAmount,
      };

  static ReceiptCouponEntry _deserializeCoupon(Map<String, dynamic> m) =>
      ReceiptCouponEntry(
        couponId: m['coupon_id'] != null ? AppConstants.parseInt(m['coupon_id']) : null,
        couponName: m['coupon_name']?.toString() ?? '',
        couponCode: m['coupon_code']?.toString(),
        couponType: m['coupon_type']?.toString(),
        deductionMode: m['deduction_mode']?.toString() ?? 'after_gst',
        quantity: AppConstants.parseInt(m['quantity'], 1),
        unitDiscountAmount: AppConstants.parseDouble(m['unit_discount_amount']),
        actualDiscountAmount: AppConstants.parseDouble(m['actual_discount_amount']),
      );

  static Map<String, dynamic> _serializeReceiptOrder(ReceiptOrder o) => {
        'order_number': o.orderNumber,
        'status': o.status,
        'subtotal': o.subtotal,
        'discount': o.discount,
        'tax_amount': o.taxAmount,
        'tax_percentage': o.taxPercentage,
        'total': o.total,
        'original_amount': o.originalAmount,
        'round_off_amount': o.roundOffAmount,
        'payable_amount': o.payableAmount,
        'round_off_type': o.roundOffType,
        'round_off_enabled': o.roundOffEnabled,
        'round_off_value': o.roundOffValue,
        'created_at': o.createdAt?.toIso8601String(),
        'tax_breakdown': [for (final t in o.taxBreakdown) t.toJson()],
        'order_type': o.orderType,
        'table_name': o.tableName,
        'pax': o.pax,
        'customer_name': o.customerName,
        'customer_phone': o.customerPhone,
        'delivery_address': o.deliveryAddress,
        'delivery_partner_name': o.deliveryPartnerName,
        'delivery_partner_phone': o.deliveryPartnerPhone,
        'delivery_fee': o.deliveryFee,
        'terminal_name': o.terminalName,
        'payment_method': o.paymentMethod,
        if (o.splitPayments != null) 'split_payments': o.splitPayments,
        'points_earned': o.pointsEarned,
        'points_redeemed': o.pointsRedeemed,
        'coupon_name': o.couponName,
        'coupon_code': o.couponCode,
        'coupon_type': o.couponType,
        'coupon_discount': o.couponDiscount,
        'coupon_deduction_mode': o.couponDeductionMode,
        'coupon_applied_at': o.couponAppliedAt,
        'coupons': [for (final c in o.coupons) _serializeCoupon(c)],
        'coupon_before_gst_override': o.couponBeforeGstDiscountOverride,
        'coupon_after_gst_override': o.couponAfterGstDiscountOverride,
      };

  static ReceiptOrder _deserializeReceiptOrder(Map<String, dynamic> m) {
    final rawSplits = m['split_payments'];
    final rawCoupons = m['coupons'];
    return ReceiptOrder(
      orderNumber: m['order_number']?.toString(),
      status: m['status']?.toString(),
      subtotal: m['subtotal'] != null ? AppConstants.parseDouble(m['subtotal']) : null,
      discount: m['discount'] != null ? AppConstants.parseDouble(m['discount']) : null,
      taxAmount: m['tax_amount'] != null ? AppConstants.parseDouble(m['tax_amount']) : null,
      taxPercentage: m['tax_percentage'] != null ? AppConstants.parseDouble(m['tax_percentage']) : null,
      total: m['total'] != null ? AppConstants.parseDouble(m['total']) : null,
      originalAmount: m['original_amount'] != null ? AppConstants.parseDouble(m['original_amount']) : null,
      roundOffAmount: m['round_off_amount'] != null ? AppConstants.parseDouble(m['round_off_amount']) : null,
      payableAmount: m['payable_amount'] != null ? AppConstants.parseDouble(m['payable_amount']) : null,
      roundOffType: m['round_off_type']?.toString(),
      roundOffEnabled: m['round_off_enabled'] == true,
      roundOffValue: m['round_off_value'] != null ? AppConstants.parseDouble(m['round_off_value']) : null,
      createdAt: DateTime.tryParse(m['created_at']?.toString() ?? ''),
      taxBreakdown: OrderTaxBreakdownItem.parseList(m['tax_breakdown']),
      orderType: m['order_type']?.toString(),
      tableName: m['table_name']?.toString(),
      pax: m['pax'] != null ? AppConstants.parseInt(m['pax']) : null,
      customerName: m['customer_name']?.toString(),
      customerPhone: m['customer_phone']?.toString(),
      deliveryAddress: m['delivery_address']?.toString(),
      deliveryPartnerName: m['delivery_partner_name']?.toString(),
      deliveryPartnerPhone: m['delivery_partner_phone']?.toString(),
      deliveryFee: AppConstants.parseDouble(m['delivery_fee']),
      terminalName: m['terminal_name']?.toString(),
      paymentMethod: m['payment_method']?.toString(),
      splitPayments: rawSplits is List
          ? rawSplits
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList(growable: false)
          : null,
      pointsEarned: AppConstants.parseInt(m['points_earned']),
      pointsRedeemed: AppConstants.parseInt(m['points_redeemed']),
      couponName: m['coupon_name']?.toString(),
      couponCode: m['coupon_code']?.toString(),
      couponType: m['coupon_type']?.toString(),
      couponDiscount: AppConstants.parseDouble(m['coupon_discount']),
      couponDeductionMode: m['coupon_deduction_mode']?.toString(),
      couponAppliedAt: m['coupon_applied_at']?.toString(),
      coupons: rawCoupons is List
          ? rawCoupons
              .whereType<Map>()
              .map((e) => _deserializeCoupon(Map<String, dynamic>.from(e)))
              .toList(growable: false)
          : const [],
      couponBeforeGstDiscountOverride: m['coupon_before_gst_override'] != null
          ? AppConstants.parseDouble(m['coupon_before_gst_override'])
          : null,
      couponAfterGstDiscountOverride: m['coupon_after_gst_override'] != null
          ? AppConstants.parseDouble(m['coupon_after_gst_override'])
          : null,
    );
  }
}
