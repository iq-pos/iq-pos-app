import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../constants/app_constants.dart';

/// Coordinates the target [GlobalKey] and arrival pulse between the
/// minimize-to-header fly animation and the [AppHeader] Sync Icon.
class SyncOverlayController {
  SyncOverlayController._();

  /// Persistent key attached to the Sync Icon container inside `AppHeader`.
  /// Always mounted inside `MainScreen` so fly animations resolve valid bounds.
  static final GlobalKey headerSyncIconKey = GlobalKey(
    debugLabel: 'header_sync_icon_target',
  );

  /// Incremented every time the flying sync badge lands on the header icon so
  /// the header button triggers a subtle arrival scale pulse.
  static final ValueNotifier<int> arrivalPulseRevision = ValueNotifier<int>(0);

  /// True when the `AppHeader` Sync Icon is currently mounted and laid out.
  static bool get isHeaderTargetMounted {
    final ctx = headerSyncIconKey.currentContext;
    if (ctx == null) return false;
    final box = ctx.findRenderObject();
    return box is RenderBox && box.hasSize && box.attached;
  }

  /// Global screen-space rectangle of the header Sync Icon, or `null` when
  /// unavailable (e.g., pre-shell screens or unlaid-out test harnesses).
  static Rect? getHeaderTargetRect() {
    final ctx = headerSyncIconKey.currentContext;
    if (ctx == null) return null;
    final renderObject = ctx.findRenderObject();
    if (renderObject is! RenderBox ||
        !renderObject.attached ||
        !renderObject.hasSize) {
      return null;
    }
    final offset = renderObject.localToGlobal(Offset.zero);
    return offset & renderObject.size;
  }

  /// Global screen-space rectangle for any widget [key], or `null` if unavailable.
  static Rect? getRectForKey(GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx == null) return null;
    final renderObject = ctx.findRenderObject();
    if (renderObject is! RenderBox ||
        !renderObject.attached ||
        !renderObject.hasSize) {
      return null;
    }
    final offset = renderObject.localToGlobal(Offset.zero);
    return offset & renderObject.size;
  }

  static void notifyArrival() {
    arrivalPulseRevision.value++;
  }
}

/// Launches a smooth 700ms curved fly-to-header animation shrinking the sync
/// progress card along a quadratic Bézier arc into the header Sync Icon.
///
/// Safely no-ops (calling [onArrived] immediately) when the overlay or either
/// bounding rectangle is unavailable.
void playFlyToSyncIcon({
  required BuildContext context,
  required Rect? sourceRect,
  required Rect? targetRect,
  VoidCallback? onArrived,
}) {
  if (sourceRect == null || targetRect == null) {
    SyncOverlayController.notifyArrival();
    onArrived?.call();
    return;
  }

  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) {
    SyncOverlayController.notifyArrival();
    onArrived?.call();
    return;
  }

  late OverlayEntry entry;
  entry = OverlayEntry(
    builder: (_) => _SyncFlyArcWidget(
      sourceRect: sourceRect,
      targetRect: targetRect,
      onComplete: () {
        if (entry.mounted) {
          entry.remove();
        }
        SyncOverlayController.notifyArrival();
        onArrived?.call();
      },
    ),
  );

  overlay.insert(entry);
}

class _SyncFlyArcWidget extends StatefulWidget {
  final Rect sourceRect;
  final Rect targetRect;
  final VoidCallback onComplete;

  const _SyncFlyArcWidget({
    required this.sourceRect,
    required this.targetRect,
    required this.onComplete,
  });

  @override
  State<_SyncFlyArcWidget> createState() => _SyncFlyArcWidgetState();
}

class _SyncFlyArcWidgetState extends State<_SyncFlyArcWidget>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _curved;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 700),
    );
    _curved = CurvedAnimation(parent: _ctrl, curve: Curves.easeInOutCubic);
    _ctrl.addStatusListener((status) {
      if (status == AnimationStatus.completed) {
        widget.onComplete();
      }
    });
    _ctrl.forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Offset _quadBezier(Offset p0, Offset p1, Offset p2, double t) {
    final u = 1.0 - t;
    return Offset(
      u * u * p0.dx + 2 * u * t * p1.dx + t * t * p2.dx,
      u * u * p0.dy + 2 * u * t * p1.dy + t * t * p2.dy,
    );
  }

  @override
  Widget build(BuildContext context) {
    final startCenter = widget.sourceRect.center;
    final endCenter = widget.targetRect.center;
    final midX = (startCenter.dx + endCenter.dx) / 2;
    final midY = (startCenter.dy + endCenter.dy) / 2;
    final control = Offset(
      midX,
      (midY < endCenter.dy ? midY : endCenter.dy) - 48,
    );

    return IgnorePointer(
      child: AnimatedBuilder(
        animation: _curved,
        builder: (context, _) {
          final t = _curved.value;
          final center = _quadBezier(startCenter, control, endCenter, t);
          final width = ui.lerpDouble(
            widget.sourceRect.width.clamp(44.0, 440.0),
            widget.targetRect.width,
            t,
          )!;
          final height = ui.lerpDouble(
            widget.sourceRect.height.clamp(44.0, 220.0),
            widget.targetRect.height,
            t,
          )!;
          final radius = ui.lerpDouble(18.0, 12.0, t)!;
          final opacity = t < 0.80 ? 1.0 : ((1.0 - t) / 0.20).clamp(0.0, 1.0);
          final angle = t * 2 * 3.141592653589793;

          return Stack(
            children: [
              Positioned(
                left: center.dx - width / 2,
                top: center.dy - height / 2,
                width: width,
                height: height,
                child: Opacity(
                  opacity: opacity,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(radius),
                      border: Border.all(
                        color: AppConstants.posGreen,
                        width: 1.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: AppConstants.posGreen.withValues(alpha: 0.28),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: Center(
                      child: Transform.rotate(
                        angle: angle,
                        child: Icon(
                          Icons.sync_rounded,
                          size: ui.lerpDouble(32.0, 21.0, t)!,
                          color: AppConstants.posGreenDark,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
