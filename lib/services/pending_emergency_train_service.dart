import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../constants/app_constants.dart';
import 'app_mode_controller.dart';
import 'auth_service.dart';
import 'settings_service.dart';

/// Lightweight order summary rendered inside [PendingEmergencyTrainBar].
class PendingTrainOrder {
  final String orderNumber;
  final String orderStatus;
  final String orderType; // 'QuickSale' | 'SmartOrdering' | 'Delivery'

  const PendingTrainOrder({
    required this.orderNumber,
    required this.orderStatus,
    required this.orderType,
  });

  factory PendingTrainOrder.fromJson(Map<String, dynamic> json) {
    return PendingTrainOrder(
      orderNumber: (json['order_number'] ?? '').toString().trim(),
      orderStatus: (json['order_status'] ?? 'Pending').toString().trim(),
      orderType: (json['order_type'] ?? 'QuickSale').toString().trim(),
    );
  }

  bool get isDelivery => orderType == 'Delivery';
  bool get isSmartOrdering =>
      orderType == 'SmartOrdering' || orderType == 'Smart Ordering';

  String get displayTypeLabel {
    if (isDelivery) return 'Delivery';
    if (isSmartOrdering) return 'Smart Ordering';
    return 'Quick Sale';
  }
}

/// Counts grouped by order type for the View button popup.
class PendingTrainCounts {
  final int quickSale;
  final int delivery;
  final int smartOrdering;
  final int total;

  const PendingTrainCounts({
    this.quickSale = 0,
    this.delivery = 0,
    this.smartOrdering = 0,
    this.total = 0,
  });

  factory PendingTrainCounts.fromJson(
    Map<String, dynamic>? json,
    List<PendingTrainOrder> orders,
  ) {
    if (json != null) {
      final qs = int.tryParse('${json['quick_sale']}') ?? 0;
      final dl = int.tryParse('${json['delivery']}') ?? 0;
      final so = int.tryParse('${json['smart_ordering']}') ?? 0;
      final tot = int.tryParse('${json['total']}') ?? (qs + dl + so);
      return PendingTrainCounts(
        quickSale: qs,
        delivery: dl,
        smartOrdering: so,
        total: tot,
      );
    }
    var qs = 0;
    var dl = 0;
    var so = 0;
    for (final o in orders) {
      if (o.isDelivery) {
        dl++;
      } else if (o.isSmartOrdering) {
        so++;
      } else {
        qs++;
      }
    }
    return PendingTrainCounts(
      quickSale: qs,
      delivery: dl,
      smartOrdering: so,
      total: orders.length,
    );
  }
}

/// Coordinates the Pending Emergency Train feature across the app shell:
/// - **Background API polling** runs every 5 minutes strictly while the toggle
///   is ON and the POS is in Online Mode (0 API calls when OFF or Offline).
/// - **Display pass cycle**: opens smoothly, scrolls at the configured `1..100`
///   speed, holds visible for 10 seconds after completing, closes smoothly,
///   then waits for the configured Display Interval before opening again
///   (zero extra API calls).
class PendingEmergencyTrainService {
  PendingEmergencyTrainService._();
  static final PendingEmergencyTrainService instance =
      PendingEmergencyTrainService._();

  @visibleForTesting
  http.Client client = http.Client();

  @visibleForTesting
  Duration apiPollInterval = const Duration(minutes: 5);

  Duration postScrollHoldDuration = const Duration(seconds: 10);

  /// Maps speed `1..100` to horizontal scroll velocity in logical pixels/sec.
  /// `1` -> `6 px/s` (extremely slow), `50` -> `~58.5 px/s`, `100` -> `180 px/s`.
  static double scrollPixelsPerSecond(int speed) {
    final safe = speed.clamp(
      SettingsService.minPendingEmergencyTrainSpeed,
      SettingsService.maxPendingEmergencyTrainSpeed,
    );
    final t = (safe - 1) / 99.0;
    return 6.0 + 174.0 * math.pow(t, 1.7);
  }

  final ValueNotifier<bool> enabledNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<int> speedNotifier =
      ValueNotifier<int>(SettingsService.defaultPendingEmergencyTrainSpeed);
  final ValueNotifier<bool> isVisibleNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<List<PendingTrainOrder>> ordersNotifier =
      ValueNotifier<List<PendingTrainOrder>>(const []);
  final ValueNotifier<PendingTrainCounts> countsNotifier =
      ValueNotifier<PendingTrainCounts>(const PendingTrainCounts());
  final ValueNotifier<int> cycleRevisionNotifier = ValueNotifier<int>(0);

  bool _started = false;
  bool _isFetching = false;
  Timer? _apiPollTimer;
  Timer? _nextPassWaitTimer;
  int _intervalSeconds =
      SettingsService.defaultPendingEmergencyTrainIntervalSeconds;
  int _speed = SettingsService.defaultPendingEmergencyTrainSpeed;

  bool get isEnabled => enabledNotifier.value;
  int get intervalSeconds => _intervalSeconds;
  int get speed => _speed;

  Future<void> start() async {
    if (_started) {
      await _applyCurrentSettings();
      return;
    }
    _started = true;
    SettingsService.instance.pendingTrainEnabledNotifier
        .addListener(_onSettingsChanged);
    SettingsService.instance.pendingTrainIntervalSecondsNotifier
        .addListener(_onSettingsChanged);
    SettingsService.instance.pendingTrainSpeedNotifier
        .addListener(_onSettingsChanged);
    AppModeController.instance.modeNotifier.addListener(_onModeChanged);

    await Future.wait([
      SettingsService.instance.getPendingEmergencyTrainEnabled(),
      SettingsService.instance.getPendingEmergencyTrainIntervalSeconds(),
      SettingsService.instance.getPendingEmergencyTrainSpeed(),
    ]);
    await _applyCurrentSettings();
  }

  void stop() {
    if (!_started) {
      _cancelTimers();
      isVisibleNotifier.value = false;
      return;
    }
    _started = false;
    SettingsService.instance.pendingTrainEnabledNotifier
        .removeListener(_onSettingsChanged);
    SettingsService.instance.pendingTrainIntervalSecondsNotifier
        .removeListener(_onSettingsChanged);
    SettingsService.instance.pendingTrainSpeedNotifier
        .removeListener(_onSettingsChanged);
    AppModeController.instance.modeNotifier.removeListener(_onModeChanged);
    _cancelTimers();
    isVisibleNotifier.value = false;
  }

  void _onSettingsChanged() {
    unawaited(_applyCurrentSettings());
  }

  void _onModeChanged() {
    unawaited(_applyCurrentSettings());
  }

  Future<void> _applyCurrentSettings() async {
    final enabled = SettingsService.instance.pendingTrainEnabledNotifier.value;
    final nextInterval =
        SettingsService.instance.pendingTrainIntervalSecondsNotifier.value.clamp(
      SettingsService.minPendingEmergencyTrainIntervalSeconds,
      SettingsService.maxPendingEmergencyTrainIntervalSeconds,
    );
    final nextSpeed =
        SettingsService.instance.pendingTrainSpeedNotifier.value.clamp(
      SettingsService.minPendingEmergencyTrainSpeed,
      SettingsService.maxPendingEmergencyTrainSpeed,
    );
    final isOffline = AppModeController.instance.isOfflineMode;

    final wasEnabled = enabledNotifier.value;
    final intervalChanged = _intervalSeconds != nextInterval;
    _intervalSeconds = nextInterval;
    _speed = nextSpeed;
    if (speedNotifier.value != nextSpeed) {
      speedNotifier.value = nextSpeed;
    }
    enabledNotifier.value = enabled;

    if (!enabled || isOffline) {
      _cancelTimers();
      isVisibleNotifier.value = false;
      if (!enabled) {
        ordersNotifier.value = const [];
        countsNotifier.value = const PendingTrainCounts();
      }
      return;
    }

    if (!wasEnabled || _apiPollTimer == null) {
      _startApiPollTimer();
      await fetchNow();
    } else if (intervalChanged &&
        !isVisibleNotifier.value &&
        ordersNotifier.value.isNotEmpty) {
      _scheduleNextPassWait();
    }
  }

  void _startApiPollTimer() {
    _apiPollTimer?.cancel();
    _apiPollTimer = Timer.periodic(apiPollInterval, (_) {
      if (!enabledNotifier.value || AppModeController.instance.isOfflineMode) {
        _cancelTimers();
        isVisibleNotifier.value = false;
        return;
      }
      unawaited(fetchNow());
    });
  }

  /// Opens the train bar immediately and notifies listeners to run a new pass.
  void triggerPass() {
    if (!enabledNotifier.value ||
        AppModeController.instance.isOfflineMode ||
        ordersNotifier.value.isEmpty) {
      return;
    }
    _nextPassWaitTimer?.cancel();
    _nextPassWaitTimer = null;
    isVisibleNotifier.value = true;
    cycleRevisionNotifier.value = cycleRevisionNotifier.value + 1;
  }

  /// Called by [PendingEmergencyTrainBar] once its smooth close completes.
  /// Schedules the next pass after the configured display interval.
  void notifyPassClosed() {
    isVisibleNotifier.value = false;
    _scheduleNextPassWait();
  }

  void _scheduleNextPassWait() {
    _nextPassWaitTimer?.cancel();
    _nextPassWaitTimer = null;
    if (!enabledNotifier.value ||
        AppModeController.instance.isOfflineMode ||
        ordersNotifier.value.isEmpty) {
      return;
    }
    _nextPassWaitTimer = Timer(
      Duration(seconds: _intervalSeconds),
      () {
        _nextPassWaitTimer = null;
        triggerPass();
      },
    );
  }

  void _cancelTimers() {
    _apiPollTimer?.cancel();
    _apiPollTimer = null;
    _nextPassWaitTimer?.cancel();
    _nextPassWaitTimer = null;
  }

  /// Fetches pending Quick Sale / Smart Ordering and non-completed Delivery
  /// orders (`GET /api/orders/pending-train`) strictly when enabled & online.
  Future<void> fetchNow() async {
    if (_isFetching) return;
    if (!enabledNotifier.value || AppModeController.instance.isOfflineMode) {
      return;
    }

    _isFetching = true;
    try {
      final headers = await AuthService.instance.getAuthHeaders();
      final uri = Uri.parse('${AppConstants.baseUrl}/api/orders/pending-train');
      final response = await client
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 12));

      if (response.statusCode != 200) return;
      final decoded = jsonDecode(response.body);
      if (decoded is! Map || decoded['success'] != true) return;

      final rawOrders = decoded['orders'];
      final orders = rawOrders is List
          ? rawOrders
              .whereType<Map>()
              .map(
                (m) => PendingTrainOrder.fromJson(
                  Map<String, dynamic>.from(m),
                ),
              )
              .where((o) => o.orderNumber.isNotEmpty)
              .toList(growable: false)
          : const <PendingTrainOrder>[];

      final rawCounts = decoded['counts'] is Map
          ? Map<String, dynamic>.from(decoded['counts'] as Map)
          : null;
      final counts = PendingTrainCounts.fromJson(rawCounts, orders);

      if (!enabledNotifier.value || AppModeController.instance.isOfflineMode) {
        return;
      }

      final wasEmpty = ordersNotifier.value.isEmpty;
      ordersNotifier.value = orders;
      countsNotifier.value = counts;

      if (orders.isEmpty) {
        _nextPassWaitTimer?.cancel();
        _nextPassWaitTimer = null;
        isVisibleNotifier.value = false;
      } else if (wasEmpty ||
          (!isVisibleNotifier.value && _nextPassWaitTimer == null)) {
        triggerPass();
      }
    } catch (e) {
      debugPrint('PendingEmergencyTrainService fetch error: $e');
    } finally {
      _isFetching = false;
    }
  }

  @visibleForTesting
  void resetForTests() {
    stop();
    client = http.Client();
    apiPollInterval = const Duration(minutes: 5);
    postScrollHoldDuration = const Duration(seconds: 10);
    _isFetching = false;
    _intervalSeconds =
        SettingsService.defaultPendingEmergencyTrainIntervalSeconds;
    _speed = SettingsService.defaultPendingEmergencyTrainSpeed;
    enabledNotifier.value = false;
    speedNotifier.value = SettingsService.defaultPendingEmergencyTrainSpeed;
    isVisibleNotifier.value = false;
    ordersNotifier.value = const [];
    countsNotifier.value = const PendingTrainCounts();
    cycleRevisionNotifier.value = 0;
  }
}
