import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_mode_controller.dart';
import 'notification_sound.dart';
import 'socket_service.dart';
import 'terminal_service.dart';

// ══════════════════════════════════════════════════════
//  NOTIFICATION CENTRE
//
//  Orders arriving from the floor, collected in the header instead of thrown
//  across the screen.
//
//  The previous behaviour stacked a card per order over whatever the cashier
//  was doing. During a rush that is four cards covering the cart they are
//  ringing, each one gone twelve seconds later whether or not anybody read it —
//  so the interruption was guaranteed and the information was not.
//
//  This keeps the interruption to a badge and the information for as long as
//  anyone wants it: the last ten orders, newest first, waiting behind a bell.
//  The sound stays, because a pass that is not looking at the screen still has
//  to know a ticket landed.
// ══════════════════════════════════════════════════════

/// One order that arrived from another terminal.
///
/// Only the two things the counter acts on: which order it is, and which
/// station rang it. Everything else about the order lives on the boards, and
/// duplicating it here would be a second copy to go stale.
class OrderNotification {
  final int orderId;
  final String orderNumber;
  final String terminalName;
  final DateTime receivedAt;

  const OrderNotification({
    required this.orderId,
    required this.orderNumber,
    required this.terminalName,
    required this.receivedAt,
  });

  Map<String, dynamic> toJson() => {
        'order_id': orderId,
        'order_number': orderNumber,
        'terminal_name': terminalName,
        'received_at': receivedAt.toIso8601String(),
      };

  factory OrderNotification.fromJson(Map<String, dynamic> json) {
    return OrderNotification(
      orderId: json['order_id'] is int
          ? json['order_id'] as int
          : int.tryParse('${json['order_id']}') ?? 0,
      orderNumber: json['order_number']?.toString() ?? '',
      terminalName: json['terminal_name']?.toString() ?? 'Unknown terminal',
      receivedAt:
          DateTime.tryParse(json['received_at']?.toString() ?? '') ??
              DateTime.now(),
    );
  }
}

class NotificationCenter extends ChangeNotifier {
  NotificationCenter._();
  static final NotificationCenter instance = NotificationCenter._();

  /// Maximum recent notifications kept behind the header bell.
  ///
  /// Sized to hold heavy multi-device bursts (e.g. 15+ simultaneous orders)
  /// without truncating active arrivals. Order boards read directly from the
  /// order APIs & Socket.IO streams and never depend on this list.
  static const int maxItems = 50;

  static const String _prefsKey = 'header_order_notifications';

  final List<OrderNotification> _items = [];
  int _unread = 0;
  bool _isPersisting = false;
  bool _persistDirty = false;

  StreamSubscription<OrderEvent>? _sub;

  /// Newest first.
  List<OrderNotification> get items => List.unmodifiable(_items);

  int get unreadCount => _unread;
  bool get hasUnread => _unread > 0;

  /// Begins collecting. Safe to call more than once.
  ///
  /// Restores the stored list first so a restart mid-service does not open on
  /// an empty bell — the orders it is about are still on the boards.
  Future<void> start() async {
    if (_sub != null) return;

    await _restore();

    // Only the Primary terminal collects these. A Sub terminal has no counter
    // and no kitchen, so telling its user that a different waiter sent an order
    // is noise they cannot act on.
    if (!(TerminalService.instance.current?.isPrimary ?? false)) return;

    _sub = SocketService.instance.onOrderCreated.listen(_handle);
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
  }

  void _handle(OrderEvent event) {
    if (AppModeController.instance.isOfflineMode) return;
    // Orders rung at the counter are not news to the counter. `onOrderCreated`
    // already drops this terminal's own; this drops a second Primary's too, so
    // the list stays focused on Sub-Terminal and Smart Ordering arrivals.
    if (!event.isFromSubTerminal && !event.isSmartOrdering) return;
    if (event.orderStatus.trim().toLowerCase() == 'cancelled') return;

    // Play notification sound on arrival of Sub-Terminal or Smart Ordering order/update.
    NotificationSound.instance.playNewOrder();

    final resolvedStation = (event.isSmartOrdering &&
            (event.terminalName.trim().isEmpty ||
                event.terminalName == 'Unknown terminal'))
        ? 'Smart Ordering'
        : event.terminalName;

    // Remove older entry for the same order if present so the update moves to the top
    _items.removeWhere((n) => n.orderId == event.orderId);

    _items.insert(
      0,
      OrderNotification(
        orderId: event.orderId,
        orderNumber: event.orderNumber,
        terminalName: resolvedStation,
        receivedAt: event.receivedAt,
      ),
    );
    while (_items.length > maxItems) {
      _items.removeLast();
    }

    _unread = (_unread + 1).clamp(0, maxItems);

    notifyListeners();
    unawaited(_persist());
  }

  /// Clears the badge without clearing the list — called when the dropdown is
  /// opened. The orders stay readable; only the "you have not seen these" part
  /// is answered.
  void markAllRead() {
    if (_unread == 0) return;
    _unread = 0;
    notifyListeners();
    unawaited(_persist());
  }

  /// Empties the list, for the "Clear" action in the dropdown.
  void clear() {
    if (_items.isEmpty && _unread == 0) return;
    _items.clear();
    _unread = 0;
    notifyListeners();
    unawaited(_persist());
  }

  Future<void> _persist() async {
    if (_isPersisting) {
      _persistDirty = true;
      return;
    }
    _isPersisting = true;
    try {
      do {
        _persistDirty = false;
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setString(
            _prefsKey,
            jsonEncode({
              'unread': _unread,
              'items': _items.map((n) => n.toJson()).toList(),
            }),
          );
        } catch (_) {
          // Non-fatal: in-memory notification state remains accurate.
        }
      } while (_persistDirty);
    } finally {
      _isPersisting = false;
    }
  }

  Future<void> _restore() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;

      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;

      final storedItems = decoded['items'];
      if (storedItems is List) {
        _items
          ..clear()
          ..addAll(storedItems.whereType<Map>().map(
              (e) => OrderNotification.fromJson(Map<String, dynamic>.from(e))));
        while (_items.length > maxItems) {
          _items.removeLast();
        }
      }

      final storedUnread = decoded['unread'];
      _unread = (storedUnread is int ? storedUnread : 0).clamp(0, _items.length);

      notifyListeners();
    } catch (_) {
      // Corrupt storage is not worth failing a launch over. Starting empty is
      // the same state a fresh install would be in.
    }
  }
}
