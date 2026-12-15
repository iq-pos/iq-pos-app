import 'dart:async';

import 'package:flutter/foundation.dart';

import 'order_service.dart';
import 'app_mode_controller.dart';
import 'print_gate.dart';
import 'printer_service.dart';
import 'receipt_service.dart';
import 'socket_service.dart';
import 'terminal_service.dart';

/// Dedicated auto-print service for Dine-In kitchen tickets.
///
/// Only the **Primary Terminal** auto-prints kitchen tickets when an incoming
/// Dine-In order/item arrives from another station (Sub-terminal or Smart Ordering).
/// Sub-terminals stay silent.
///
/// Uses [ReceiptService.printKitchenDelta] to send unsent items round-by-round
/// via `claimKitchenBatch`.
class DineInKitchenAutoPrint {
  DineInKitchenAutoPrint._();
  static final DineInKitchenAutoPrint instance = DineInKitchenAutoPrint._();

  StreamSubscription<OrderEvent>? _sub;
  StreamSubscription<DateTime?>? _reconnectedSub;
  final Set<int> _inFlight = {};
  final Set<int> _pendingRecheck = {};
  bool _isSyncingReconnect = false;

  bool get isRunning => _sub != null;

  void start() {
    if (_sub != null) return;
    _sub = SocketService.instance.onOrderChanged.listen(_handle);
    _reconnectedSub =
        SocketService.instance.onReconnected.listen((_) => syncPendingOrders());
  }

  Future<void> stop() async {
    await _sub?.cancel();
    await _reconnectedSub?.cancel();
    _sub = null;
    _reconnectedSub = null;
    _inFlight.clear();
    _pendingRecheck.clear();
    _isSyncingReconnect = false;
  }

  /// Recovers any Dine-In kitchen batches missed while the socket was down.
  ///
  /// Uses server-side `claimKitchenBatch` inside [ReceiptService.printKitchenDelta],
  /// so already-printed batches return nothing pending with zero duplicate tickets.
  Future<void> syncPendingOrders() async {
    if (AppModeController.instance.isOfflineMode) return;
    if (_isSyncingReconnect) return;
    final currentTerminal = TerminalService.instance.current;
    if (currentTerminal == null || !currentTerminal.isPrimary) return;
    if (!PrintGate.allowed) return;
    if (!await PrinterService.instance.hasKitchenPrinter() &&
        !await PrinterService.instance.hasActiveUsbLabelPrinter()) {
      return;
    }

    _isSyncingReconnect = true;
    try {
      final res = await OrderService.instance.getKitchenInOrders();
      if (res['success'] != true) return;
      final orders = res['orders'] as List<dynamic>? ?? const [];
      for (final raw in orders) {
        if (_sub == null) break;
        if (raw is! Map) continue;
        final map = Map<String, dynamic>.from(raw);
        final rawId = map['id'] ?? map['order_id'];
        final orderId =
            rawId is int ? rawId : (int.tryParse('${rawId ?? ''}') ?? 0);
        if (orderId <= 0) continue;
        await _processOrder(orderId, prefetchedOrder: map);
      }
    } catch (err) {
      debugPrint('Dine-In kitchen reconnect sync failed: $err');
    } finally {
      _isSyncingReconnect = false;
    }
  }

  Future<void> _handle(OrderEvent event) async {
    if (AppModeController.instance.isOfflineMode) return;
    final currentTerminal = TerminalService.instance.current;
    if (currentTerminal == null || !currentTerminal.isPrimary) return;
    if (!PrintGate.allowed) return;

    // Dedicated filter: Only act on Dine-In orders
    if (!event.isDineIn) return;

    // Dine-In completed orders MUST NEVER trigger a kitchen print
    // (kitchen tickets are sent round-by-round during Kitchen In).
    if (event.isCompleted || event.orderStatus == OrderService.statusCancelled) {
      return;
    }

    if (!await PrinterService.instance.hasKitchenPrinter() &&
        !await PrinterService.instance.hasActiveUsbLabelPrinter()) {
      return;
    }

    final orderId = event.orderId;
    if (orderId <= 0) return;

    await _processOrder(orderId);
  }

  Future<void> _processOrder(
    int orderId, {
    Map<String, dynamic>? prefetchedOrder,
  }) async {
    if (!_inFlight.add(orderId)) {
      // Queue a follow-up check so concurrent additions to the same orderId
      // are never dropped when arriving while the first batch is printing.
      _pendingRecheck.add(orderId);
      return;
    }

    var nextPrefetched = prefetchedOrder;
    try {
      do {
        _pendingRecheck.remove(orderId);
        try {
          Map<String, dynamic>? order = nextPrefetched;
          nextPrefetched = null;

          if (order == null) {
            final res = await OrderService.instance.getOrderById(orderId);
            if (res['success'] == true && res['order'] is Map) {
              order = Map<String, dynamic>.from(res['order'] as Map);
            }
          }
          if (order == null) continue;

          final status = order['order_status']?.toString() ?? '';
          if (status == OrderService.statusCompleted ||
              status == OrderService.statusCancelled) {
            continue;
          }

          await ReceiptService.printKitchenDelta(order: order);
        } catch (err) {
          debugPrint('Dine-In kitchen auto-print failed for order $orderId: $err');
        }
      } while (_pendingRecheck.contains(orderId) && _sub != null);
    } finally {
      _pendingRecheck.remove(orderId);
      _inFlight.remove(orderId);
    }
  }
}
