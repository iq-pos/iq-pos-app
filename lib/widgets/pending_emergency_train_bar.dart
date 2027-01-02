import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../constants/pos_sections.dart';
import '../services/app_mode_controller.dart';
import '../services/pending_emergency_train_service.dart';
import '../services/settings_service.dart';

/// Global horizontal "train" overlay rendered once directly below [AppHeader]
/// inside [MainScreen]. Never inserted into individual POS screens.
///
/// Pass lifecycle:
/// 1. Smoothly opens when a pass starts.
/// 2. Scrolls orders horizontally at the configured `1..100` speed.
/// 3. Once the train finishes scrolling, holds visible for 10 seconds.
/// 4. Smoothly collapses closed, then notifies [PendingEmergencyTrainService]
///    to wait for the configured Display Interval before opening again.
class PendingEmergencyTrainBar extends StatefulWidget {
  final ValueChanged<PosSection> onNavigateSection;

  const PendingEmergencyTrainBar({
    super.key,
    required this.onNavigateSection,
  });

  @override
  State<PendingEmergencyTrainBar> createState() =>
      _PendingEmergencyTrainBarState();
}

class _PendingEmergencyTrainBarState extends State<PendingEmergencyTrainBar> {
  static const Duration _kToggleAnimDuration = Duration(milliseconds: 320);
  static const Duration _kStartDelay = Duration(milliseconds: 350);

  final ScrollController _scrollCtrl = ScrollController();
  Timer? _startDelayTimer;
  Timer? _holdTimer;
  Timer? _closeTimer;
  int _scrollToken = 0;
  bool _barOpen = false;
  bool _hovered = false;
  bool _isAnimatingPass = false;
  bool _inHoldPhase = false;
  bool _holdExpiredWhileHovered = false;
  bool _needsScrollResumeOnExit = false;

  @override
  void initState() {
    super.initState();
    final svc = PendingEmergencyTrainService.instance;
    svc.cycleRevisionNotifier.addListener(_onPassTriggered);
    svc.enabledNotifier.addListener(_onGuardStateChanged);
    svc.ordersNotifier.addListener(_onGuardStateChanged);
    svc.speedNotifier.addListener(_onSpeedChanged);
    AppModeController.instance.modeNotifier.addListener(_onGuardStateChanged);
    unawaited(svc.start());
  }

  @override
  void dispose() {
    final svc = PendingEmergencyTrainService.instance;
    svc.cycleRevisionNotifier.removeListener(_onPassTriggered);
    svc.enabledNotifier.removeListener(_onGuardStateChanged);
    svc.ordersNotifier.removeListener(_onGuardStateChanged);
    svc.speedNotifier.removeListener(_onSpeedChanged);
    AppModeController.instance.modeNotifier
        .removeListener(_onGuardStateChanged);
    _cancelPassTimers();
    _scrollCtrl.dispose();
    svc.stop();
    super.dispose();
  }

  void _cancelPassTimers() {
    _scrollToken++;
    _startDelayTimer?.cancel();
    _startDelayTimer = null;
    _holdTimer?.cancel();
    _holdTimer = null;
    _closeTimer?.cancel();
    _closeTimer = null;
    _isAnimatingPass = false;
    _inHoldPhase = false;
    _holdExpiredWhileHovered = false;
    _needsScrollResumeOnExit = false;
  }

  bool get _canShowNow {
    final svc = PendingEmergencyTrainService.instance;
    return svc.enabledNotifier.value &&
        !AppModeController.instance.isOfflineMode &&
        svc.ordersNotifier.value.isNotEmpty;
  }

  void _onGuardStateChanged() {
    if (!_canShowNow && (_barOpen || _startDelayTimer != null || _holdTimer != null || _closeTimer != null)) {
      _cancelPassTimers();
      if (mounted && _barOpen) {
        setState(() => _barOpen = false);
      }
    }
  }

  void _onSpeedChanged() {
    if (!mounted || !_barOpen || !_isAnimatingPass || _hovered) return;
    if (_scrollCtrl.hasClients) {
      _startScrollFromCurrentOffset();
    }
  }

  void _onPassTriggered() {
    if (!mounted || !_canShowNow) return;
    _cancelPassTimers();
    setState(() => _barOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_barOpen || !_canShowNow) return;
      if (_scrollCtrl.hasClients) {
        _scrollCtrl.jumpTo(0);
      }
      _startDelayTimer = Timer(_kStartDelay, () {
        _startDelayTimer = null;
        if (!mounted || !_barOpen || !_canShowNow) return;
        if (_hovered) {
          _needsScrollResumeOnExit = true;
          return;
        }
        _startScrollFromCurrentOffset(retryPostFrame: true);
      });
    });
  }

  void _startScrollFromCurrentOffset({bool retryPostFrame = false}) {
    if (!mounted || !_barOpen || !_canShowNow) return;
    if (!_scrollCtrl.hasClients) {
      if (retryPostFrame) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _barOpen && _canShowNow && !_hovered) {
            _startScrollFromCurrentOffset(retryPostFrame: false);
          }
        });
      } else {
        _enterPostScrollHold();
      }
      return;
    }

    final maxExtent = _scrollCtrl.position.maxScrollExtent;
    final current = _scrollCtrl.offset.clamp(0.0, maxExtent);
    final remaining = maxExtent - current;
    if (remaining <= 1.0) {
      _isAnimatingPass = false;
      _enterPostScrollHold();
      return;
    }

    final pxPerSecond = PendingEmergencyTrainService.scrollPixelsPerSecond(
      PendingEmergencyTrainService.instance.speedNotifier.value,
    );
    // No artificial max cap so speed = 1 genuinely creeps extremely slowly.
    final ms = math.max(400, ((remaining / pxPerSecond) * 1000).round());
    final myToken = ++_scrollToken;
    _isAnimatingPass = true;
    _needsScrollResumeOnExit = false;

    _scrollCtrl
        .animateTo(
          maxExtent,
          duration: Duration(milliseconds: ms),
          curve: Curves.linear,
        )
        .whenComplete(() {
      if (!mounted || myToken != _scrollToken) return;
      _isAnimatingPass = false;
      if (!_barOpen || !_canShowNow) return;
      if (_hovered) {
        _needsScrollResumeOnExit = true;
        return;
      }
      if (_scrollCtrl.hasClients &&
          (_scrollCtrl.position.maxScrollExtent - _scrollCtrl.offset) <= 1.0) {
        _enterPostScrollHold();
      }
    });
  }

  void _enterPostScrollHold() {
    if (!mounted || !_barOpen || !_canShowNow || _inHoldPhase) return;
    _inHoldPhase = true;
    _holdExpiredWhileHovered = false;
    _holdTimer?.cancel();
    _holdTimer = Timer(
      PendingEmergencyTrainService.instance.postScrollHoldDuration,
      () {
        _holdTimer = null;
        if (!mounted || !_barOpen || !_canShowNow) return;
        if (_hovered) {
          _holdExpiredWhileHovered = true;
          return;
        }
        _beginSmoothClose();
      },
    );
  }

  void _beginSmoothClose() {
    if (!mounted) return;
    _scrollToken++;
    _startDelayTimer?.cancel();
    _startDelayTimer = null;
    _holdTimer?.cancel();
    _holdTimer = null;
    _isAnimatingPass = false;
    _inHoldPhase = false;
    _holdExpiredWhileHovered = false;
    _needsScrollResumeOnExit = false;

    setState(() => _barOpen = false);

    _closeTimer?.cancel();
    _closeTimer = Timer(_kToggleAnimDuration, () {
      _closeTimer = null;
      if (!mounted) return;
      PendingEmergencyTrainService.instance.notifyPassClosed();
    });
  }

  void _handleMouseEnter() {
    _hovered = true;
    if (_isAnimatingPass && _scrollCtrl.hasClients) {
      _scrollToken++;
      _isAnimatingPass = false;
      _needsScrollResumeOnExit = true;
      _scrollCtrl.jumpTo(_scrollCtrl.offset);
    }
  }

  void _handleMouseExit() {
    _hovered = false;
    if (!mounted || !_barOpen || !_canShowNow) return;
    if (_holdExpiredWhileHovered) {
      _beginSmoothClose();
    } else if (_needsScrollResumeOnExit) {
      _needsScrollResumeOnExit = false;
      _startScrollFromCurrentOffset();
    }
  }

  void _navigateForOrderType(String orderType) {
    final isCommonView = SettingsService.instance.cachedViewOrdersMode ==
        SettingsService.kViewOrdersModeCommon;
    switch (orderType) {
      case 'Delivery':
        widget.onNavigateSection(PosSection.delivery);
        break;
      case 'SmartOrdering':
        widget.onNavigateSection(
          isCommonView ? PosSection.viewOrders : PosSection.smartOrdering,
        );
        break;
      default:
        widget.onNavigateSection(
          isCommonView ? PosSection.viewOrders : PosSection.kitchenInT,
        );
        break;
    }
  }

  Future<void> _showCountsPopup(
    BuildContext buttonCtx,
    PendingTrainCounts counts,
  ) async {
    final box = buttonCtx.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.maybeOf(buttonCtx)?.context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;

    final topLeft = box.localToGlobal(
      Offset(0, box.size.height + 6),
      ancestor: overlay,
    );
    final bottomRight = box.localToGlobal(
      Offset(box.size.width, box.size.height + 6),
      ancestor: overlay,
    );

    final selectedType = await showMenu<String>(
      context: buttonCtx,
      position: RelativeRect.fromRect(
        Rect.fromPoints(topLeft, bottomRight),
        Offset.zero & overlay.size,
      ),
      color: Colors.white,
      elevation: 10,
      shadowColor: Colors.black.withValues(alpha: 0.16),
      constraints: const BoxConstraints(minWidth: 248, maxWidth: 280),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppConstants.posBorderMedium),
      ),
      items: [
        PopupMenuItem<String>(
          enabled: false,
          padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
          height: 36,
          child: Text(
            'Pending Orders by Type',
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: AppConstants.posTextMedium,
              letterSpacing: 0.3,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
        const PopupMenuDivider(height: 1),
        _buildTypeMenuItem(
          value: 'QuickSale',
          icon: Icons.point_of_sale_rounded,
          label: 'Quick Sale',
          count: counts.quickSale,
          accent: AppConstants.posGreenDark,
          bg: AppConstants.posGreenLight,
        ),
        _buildTypeMenuItem(
          value: 'Delivery',
          icon: Icons.delivery_dining_rounded,
          label: 'Delivery',
          count: counts.delivery,
          accent: const Color(0xFF1D4ED8),
          bg: const Color(0xFFEFF6FF),
        ),
        _buildTypeMenuItem(
          value: 'SmartOrdering',
          icon: Icons.smartphone_rounded,
          label: 'Smart Ordering',
          count: counts.smartOrdering,
          accent: const Color(0xFFB45309),
          bg: const Color(0xFFFFFBEB),
        ),
      ],
    );

    if (selectedType != null && mounted) {
      _navigateForOrderType(selectedType);
    }
  }

  PopupMenuItem<String> _buildTypeMenuItem({
    required String value,
    required IconData icon,
    required String label,
    required int count,
    required Color accent,
    required Color bg,
  }) {
    return PopupMenuItem<String>(
      value: value,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      height: 48,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: count > 0 ? bg : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: count > 0
                ? accent.withValues(alpha: 0.25)
                : const Color(0xFFE2E8F0),
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 17,
              color: count > 0 ? accent : const Color(0xFF94A3B8),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: count > 0 ? accent : const Color(0xFFCBD5E1),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '$count',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              Icons.chevron_right_rounded,
              size: 16,
              color: count > 0 ? accent : const Color(0xFF94A3B8),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final svc = PendingEmergencyTrainService.instance;
    return ListenableBuilder(
      listenable: Listenable.merge([
        svc.enabledNotifier,
        svc.ordersNotifier,
        svc.countsNotifier,
        AppModeController.instance.modeNotifier,
      ]),
      builder: (context, _) {
        final enabled = svc.enabledNotifier.value;
        final isOffline = AppModeController.instance.isOfflineMode;
        final orders = svc.ordersNotifier.value;
        final counts = svc.countsNotifier.value;
        final shouldShow = _barOpen && enabled && !isOffline && orders.isNotEmpty;

        return ClipRect(
          child: AnimatedSize(
            duration: _kToggleAnimDuration,
            curve: Curves.easeInOutCubic,
            alignment: Alignment.topCenter,
            child: AnimatedOpacity(
              duration: const Duration(milliseconds: 240),
              curve: Curves.easeInOut,
              opacity: shouldShow ? 1.0 : 0.0,
              child: !shouldShow
                  ? const SizedBox(width: double.infinity, height: 0)
                  : Container(
                      key: const Key('pending_emergency_train_bar'),
                      height: 42,
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: const BoxDecoration(
                        color: Color(0xFFFFFBEB),
                        border: Border(
                          bottom: BorderSide(
                            color: Color(0xFFFDE68A),
                            width: 1.2,
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          // Train engine label
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 9,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF59E0B),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.train_rounded,
                                  size: 14,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 5),
                                Text(
                                  'PENDING',
                                  style: GoogleFonts.inter(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.4,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          // Horizontally scrolling train of order pills
                          Expanded(
                            child: MouseRegion(
                              onEnter: (_) => _handleMouseEnter(),
                              onExit: (_) => _handleMouseExit(),
                              child: SingleChildScrollView(
                                controller: _scrollCtrl,
                                scrollDirection: Axis.horizontal,
                                physics: const BouncingScrollPhysics(),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    for (var i = 0; i < orders.length; i++) ...[
                                      _TrainOrderCar(order: orders[i]),
                                      if (i < orders.length - 1)
                                        Container(
                                          width: 14,
                                          height: 2,
                                          color: const Color(0xFFFCD34D),
                                        ),
                                    ],
                                  ],
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          // Right-side View button opening type counts popup
                          Builder(
                            builder: (btnCtx) => InkWell(
                              key: const Key('pending_train_view_btn'),
                              onTap: () => _showCountsPopup(btnCtx, counts),
                              borderRadius: BorderRadius.circular(8),
                              child: Container(
                                height: 30,
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 11),
                                decoration: BoxDecoration(
                                  color: Colors.white,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: const Color(0xFFF59E0B),
                                    width: 1.1,
                                  ),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.visibility_outlined,
                                      size: 14,
                                      color: Color(0xFFB45309),
                                    ),
                                    const SizedBox(width: 5),
                                    Text(
                                      'View (${counts.total})',
                                      style: GoogleFonts.inter(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800,
                                        color: const Color(0xFFB45309),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
          ),
        );
      },
    );
  }
}

class _TrainOrderCar extends StatelessWidget {
  final PendingTrainOrder order;

  const _TrainOrderCar({required this.order});

  @override
  Widget build(BuildContext context) {
    final Color bg;
    final Color border;
    final Color accent;
    final IconData icon;

    if (order.isDelivery) {
      bg = const Color(0xFFEFF6FF);
      border = const Color(0xFFBFDBFE);
      accent = const Color(0xFF1D4ED8);
      icon = Icons.delivery_dining_rounded;
    } else if (order.isSmartOrdering) {
      bg = const Color(0xFFFFF7ED);
      border = const Color(0xFFFED7AA);
      accent = const Color(0xFFC2410C);
      icon = Icons.smartphone_rounded;
    } else {
      bg = const Color(0xFFECFDF5);
      border = const Color(0xFFA7F3D0);
      accent = AppConstants.posGreenDark;
      icon = Icons.point_of_sale_rounded;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13.5, color: accent),
          const SizedBox(width: 5),
          Text(
            order.displayTypeLabel,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: accent,
            ),
          ),
          const SizedBox(width: 6),
          Text(
            '#${order.orderNumber}',
            style: GoogleFonts.inter(
              fontSize: 11.5,
              fontWeight: FontWeight.w800,
              color: AppConstants.posTextDark,
            ),
          ),
          const SizedBox(width: 6),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: border),
            ),
            child: Text(
              order.orderStatus,
              style: GoogleFonts.inter(
                fontSize: 10,
                fontWeight: FontWeight.w700,
                color: accent,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
