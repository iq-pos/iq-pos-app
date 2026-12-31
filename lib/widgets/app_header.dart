import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../constants/pos_sections.dart';
import '../data/user_sqlite.dart';
import '../models/user_model.dart';
import '../models/business_module_config.dart';
import '../services/app_mode_controller.dart';
import '../services/auth_service.dart';
import '../services/business_module_service.dart';
import '../services/location_service.dart';
import '../services/notification_center.dart';
import '../services/offline_sync_service.dart';
import '../services/session.dart';
import '../services/socket_service.dart';
import '../services/terminal_service.dart';
import 'offline_mode_dialog.dart';
import 'refresh_products_button.dart';
import 'sync_fly_overlay.dart';

// ══════════════════════════════════════════════════════
//  FIXED APP HEADER
//  Live clock, a Settings dropdown holding the sections the
//  sidebar no longer carries, a Logout action, and a profile
//  dropdown for the signed-in user.
// ══════════════════════════════════════════════════════

class AppHeader extends StatefulWidget {
  /// Section currently rendered in the body, for the dropdown's active state.
  final PosSection activeSection;

  final ValueChanged<PosSection> onSectionSelected;

  /// Invoked after confirming a switch from Online Mode to Offline Mode so
  /// the shell can reinitialize and navigate directly to the Dashboard.
  final VoidCallback? onSwitchedToOffline;

  const AppHeader({
    super.key,
    required this.activeSection,
    required this.onSectionSelected,
    this.onSwitchedToOffline,
  });

  /// Fixed height of the bar, so callers can reserve space for it.
  static const double height = 68;

  @override
  State<AppHeader> createState() => _AppHeaderState();
}

class _AppHeaderState extends State<AppHeader> {
  UserModel? _user;
  DateTime _now = DateTime.now();
  Timer? _clock;

  /// Whether the live order feed is up. Seeded from the service rather than
  /// waiting for the first event, so a header built after the socket connected
  /// does not sit there claiming to be offline.
  bool _live = SocketService.instance.isConnected;
  StreamSubscription<bool>? _liveSub;

  static const List<String> _weekdays = ['MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];

  @override
  void initState() {
    super.initState();
    _loadUser();
    AuthService.instance.activeUserNotifier.addListener(_onActiveUserChanged);
    // Ticks the clock display once a second.
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });

    _liveSub = SocketService.instance.onConnectionChange.listen((connected) {
      if (mounted) setState(() => _live = connected);
    });
  }

  @override
  void dispose() {
    AuthService.instance.activeUserNotifier.removeListener(_onActiveUserChanged);
    _clock?.cancel();
    _liveSub?.cancel();
    super.dispose();
  }

  void _onActiveUserChanged() {
    final nextUser = AuthService.instance.activeUserNotifier.value;
    if (mounted) {
      setState(() => _user = nextUser);
    }
  }

  Future<void> _loadUser() async {
    final user = await AuthService.instance.getStoredUser();
    if (mounted) setState(() => _user = user);
  }

  String get _timeText {
    final hour12 = _now.hour == 0 ? 12 : (_now.hour > 12 ? _now.hour - 12 : _now.hour);
    final h = hour12.toString().padLeft(2, '0');
    final m = _now.minute.toString().padLeft(2, '0');
    final s = _now.second.toString().padLeft(2, '0');
    final ampm = _now.hour >= 12 ? 'PM' : 'AM';
    return '${_weekdays[_now.weekday - 1]} $h:$m:$s $ampm';
  }

  String get _dateText {
    final d = _now.day.toString().padLeft(2, '0');
    final m = _now.month.toString().padLeft(2, '0');
    return '$d/$m/${_now.year}';
  }

  String get _displayName {
    final user = _user;
    if (user == null) return 'Signed in user';
    return user.username;
  }

  String get _initial {
    final name = _displayName.trim();
    return name.isEmpty ? 'U' : name.substring(0, 1).toUpperCase();
  }

  // ── Logout ────────────────────────────────────────────────

  Future<void> _confirmLogout() async {
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (ctx) => const _LogoutConfirmDialog(),
    );

    if (confirmed != true) return;

    await signOut();
    final hasUsers = await UserSqlite.instance.hasUsers();
    if (!mounted) return;
    Navigator.of(context).pushNamedAndRemoveUntil(
      hasUsers ? '/user-selection' : '/login',
      (route) => false,
    );
  }

  // ── Build ─────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Container(
      height: AppHeader.height,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        color: Colors.white,
        border: const Border(bottom: BorderSide(color: AppConstants.posBorder)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          // Below ~640px the clock and the button labels are dropped in turn,
          // so the cluster keeps working down to phone widths.
          final showClock = constraints.maxWidth >= 640;
          final showLabels = constraints.maxWidth >= 460;
          final gap = showLabels ? 8.0 : 4.0;

          return Row(
            children: [
              _buildBranding(showWordmark: showLabels),
              SizedBox(width: gap),
              Expanded(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerRight,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (showClock) ...[
                          _buildClock(),
                          SizedBox(width: gap),
                        ],
                        _buildModeSwitchPill(showLabel: showLabels),
                        SizedBox(width: gap),
                        ValueListenableBuilder<BusinessModuleConfig>(
                          valueListenable:
                              BusinessModuleService.instance.configNotifier,
                          builder: (context, moduleConfig, _) {
                            if (!moduleConfig.isOnlineModeEnabled) {
                              return const SizedBox.shrink();
                            }
                            return Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                RefreshProductsButton(showLabel: showLabels),
                                SizedBox(width: gap),
                              ],
                            );
                          },
                        ),
                        _buildSettingsMenu(showLabel: showLabels),
                        SizedBox(width: gap),
                        _buildLogoutButton(showLabel: showLabels),
                        SizedBox(width: gap),
                        HeaderSyncButton(
                          onOpenOfflineHistory: () => widget.onSectionSelected(
                            PosSection.offlineSalesHistory,
                          ),
                        ),
                        SizedBox(width: gap),
                        _buildNotificationBell(),
                        SizedBox(width: gap),
                        _buildProfileMenu(),
                      ],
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

  // ── Notification bell ─────────────────────────────────────

  /// Orders that arrived from a handheld, collected rather than announced.
  ///
  /// They used to appear as cards stacked over the screen, which during a rush
  /// meant four of them covering the cart being rung, each gone twelve seconds
  /// later whether or not anyone had read it — a guaranteed interruption
  /// carrying information nobody could rely on catching. A badge interrupts
  /// once and the list keeps the last ten for as long as they are wanted.
  Widget _buildNotificationBell() {
    return ListenableBuilder(
      listenable: NotificationCenter.instance,
      builder: (context, _) {
        final centre = NotificationCenter.instance;
        final orders = centre.items;
        final unread = centre.unreadCount;

        return PopupMenuButton<void>(
          tooltip: 'Recent orders from handhelds',
          offset: const Offset(0, 54),
          color: Colors.white,
          elevation: 8,
          shadowColor: Colors.black.withValues(alpha: 0.16),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 272, maxWidth: 320),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: AppConstants.posBorderMedium),
          ),
          // Opening the list is what makes it read. Nothing is dismissed and
          // nothing is dropped — only the "you have not seen these" claim is
          // answered, which is the one thing opening it actually settles.
          onOpened: centre.markAllRead,
          itemBuilder: (context) => [
            PopupMenuItem<void>(
              enabled: false,
              padding: EdgeInsets.zero,
              child: _buildNotificationList(orders),
            ),
          ],
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: unread > 0
                      ? const Color(0xFFFFF7ED)
                      : AppConstants.posGreenLight,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: unread > 0
                        ? const Color(0xFFFFE0A3)
                        : AppConstants.posGreenBorder,
                  ),
                ),
                child: Icon(
                  unread > 0
                      ? Icons.notifications_active_rounded
                      : Icons.notifications_none_rounded,
                  size: 21,
                  color: unread > 0
                      ? const Color(0xFFB45309)
                      : AppConstants.posTextDark,
                ),
              ),
              if (unread > 0)
                Positioned(
                  top: -4,
                  right: -4,
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 1,
                    ),
                    constraints: const BoxConstraints(minWidth: 18),
                    decoration: BoxDecoration(
                      color: AppConstants.posRed,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: Colors.white, width: 1.5),
                    ),
                    child: Text(
                      '$unread',
                      textAlign: TextAlign.center,
                      style: GoogleFonts.inter(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildNotificationList(List<OrderNotification> orders) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              const Icon(
                Icons.notifications_none_rounded,
                size: 17,
                color: AppConstants.posTextMedium,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Notifications',
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
              if (orders.isNotEmpty)
                InkWell(
                  onTap: () {
                    NotificationCenter.instance.clear();
                    Navigator.of(context).maybePop();
                  },
                  borderRadius: BorderRadius.circular(6),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    child: Text(
                      'Clear',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posGreen,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          const Divider(height: 1, color: AppConstants.posBorder),
          const SizedBox(height: 6),

          if (orders.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 14),
              child: Text(
                'No orders from handhelds yet.',
                style: GoogleFonts.inter(
                  fontSize: 12.5,
                  color: AppConstants.posTextLight,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            )
          else
            ConstrainedBox(
              constraints: const BoxConstraints(maxHeight: 320),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: orders
                      .map(
                        (order) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 6),
                          child: Row(
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: const BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Color(0xFF6366F1),
                                ),
                              ),
                              const SizedBox(width: 9),
                              Text(
                                order.orderNumber,
                                style: GoogleFonts.inter(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w800,
                                  color: AppConstants.posTextDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  order.terminalName,
                                  textAlign: TextAlign.right,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    color: AppConstants.posTextMedium,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                      .toList(),
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ── Branding ──────────────────────────────────────────────

  /// IQ POS mark and wordmark, anchored to the left of the bar.
  Widget _buildBranding({required bool showWordmark}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 42,
          height: 42,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(11),
          ),
          clipBehavior: Clip.antiAlias,
          child: Image.asset(
            'assets/images/iq_logo_transparent_corners.png',
            fit: BoxFit.contain,
          ),
        ),
        if (showWordmark) ...[
          const SizedBox(width: 11),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: 'IQ',
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: AppConstants.posGreen,
                        letterSpacing: 0.4,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    TextSpan(
                      text: ' POS',
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        color: AppConstants.posTextDark,
                        letterSpacing: 0.4,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
              Text(
                'Point of Sale',
                style: GoogleFonts.inter(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w600,
                  color: AppConstants.posTextLight,
                  letterSpacing: 0.3,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ],
      ],
    );
  }

  // ── Date & time ───────────────────────────────────────────

  Widget _buildClock() {
    return Tooltip(
      message: _live ? 'Live socket connected' : 'Connecting live stream...',
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        decoration: BoxDecoration(
          color: AppConstants.posGreenLight,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: AppConstants.posGreenBorder),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Text(
              _timeText,
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w800,
                color: AppConstants.posGreenDark,
                letterSpacing: 0.4,
                // Equal-width digits stop the seconds from jittering the row.
                fontFeatures: const [FontFeature.tabularFigures()],
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
            const SizedBox(height: 1),
            Text(
              _dateText,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: AppConstants.posTextMedium,
                fontFeatures: const [FontFeature.tabularFigures()],
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
      ),
    );
  }

  // ── Settings dropdown ─────────────────────────────────────

  Widget _buildSettingsMenu({required bool showLabel}) {
    return ValueListenableBuilder<BusinessModuleConfig>(
      valueListenable: BusinessModuleService.instance.configNotifier,
      builder: (context, moduleConfig, _) {
        final isPrimaryTerminal =
            TerminalService.instance.current?.isPrimary ?? false;
        final isAnalytics = moduleConfig.isAnalyticsEnabled;
        final isStock = moduleConfig.isStockManagementEnabled;
        final isSalesCommission = moduleConfig.isSalesCommissionEnabled;

        final visibleSections = kHeaderSettingsSections.where((section) {
          if (section == PosSection.terminals && !isPrimaryTerminal) return false;
          if (section == PosSection.analysis && !isAnalytics) return false;
          if (section == PosSection.stockManagement && !isStock) return false;
          if (section == PosSection.salesCommission && !isSalesCommission) return false;
          return true;
        }).toList();

        final isActive = visibleSections.contains(widget.activeSection);

        return PopupMenuButton<PosSection>(
          tooltip: 'Settings menu',
          offset: const Offset(0, 54),
          color: Colors.white,
          elevation: 8,
          shadowColor: Colors.black.withValues(alpha: 0.16),
          padding: EdgeInsets.zero,
          constraints: const BoxConstraints(minWidth: 268, maxWidth: 308),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: const BorderSide(color: AppConstants.posBorderMedium),
          ),
          onSelected: widget.onSectionSelected,
          itemBuilder: (context) => [
            for (final section in visibleSections)
              PopupMenuItem<PosSection>(
                value: section,
                padding: EdgeInsets.zero,
                height: 46,
                child: _buildMenuRow(section),
              ),
          ],
          child: _headerPill(
            icon: Icons.settings_outlined,
            label: 'Settings',
            showLabel: showLabel,
            background: isActive ? AppConstants.posGreen : AppConstants.posGreenLight,
            border: isActive ? AppConstants.posGreen : AppConstants.posGreenBorder,
            iconColor: isActive ? Colors.white : AppConstants.posGreenDark,
            textColor: isActive ? Colors.white : AppConstants.posTextDark,
            trailing: Icons.keyboard_arrow_down_rounded,
          ),
        );
      },
    );
  }

  Widget _buildMenuRow(PosSection section) {
    final isActive = widget.activeSection == section;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: isActive ? AppConstants.posGreenLight : Colors.transparent,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isActive ? AppConstants.posGreenBorder : Colors.transparent,
        ),
      ),
      child: Row(
        children: [
          Icon(
            section.icon,
            size: 18,
            color: isActive ? AppConstants.posGreenDark : AppConstants.posTextMedium,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              section.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                color: isActive ? AppConstants.posGreenDark : AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          if (section == PosSection.offlineSalesHistory)
            ValueListenableBuilder<int>(
              valueListenable: AppModeController.instance.pendingQueueCount,
              builder: (_, pending, __) {
                final badgeTotal = pending +
                    AppModeController.instance.failedQueueCount.value +
                    AppModeController.instance.omittedConflictCount.value;
                if (badgeTotal <= 0) return const SizedBox.shrink();
                return Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                  margin: const EdgeInsets.only(right: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF3C7),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$badgeTotal',
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: const Color(0xFFB45309),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                );
              },
            ),
          if (isActive)
            const Icon(Icons.check_rounded, size: 16, color: AppConstants.posGreen),
        ],
      ),
    );
  }

  // ── Online / Offline Mode Switch Pill ─────────────────────

  Widget _buildModeSwitchPill({required bool showLabel}) {
    return PosModeSwitchPill(
      showLabel: showLabel,
      onOpenOfflineHistory: () => widget.onSectionSelected(
        PosSection.offlineSalesHistory,
      ),
      onSwitchedToOffline: widget.onSwitchedToOffline ??
          () => widget.onSectionSelected(PosSection.dashboard),
    );
  }

  // ── Logout button ─────────────────────────────────────────

  Widget _buildLogoutButton({required bool showLabel}) {
    return InkWell(
      onTap: _confirmLogout,
      borderRadius: BorderRadius.circular(12),
      child: _headerPill(
        icon: Icons.logout_rounded,
        label: 'Logout',
        showLabel: showLabel,
        background: AppConstants.posRedLight,
        border: const Color(0xFFFBD5D5),
        iconColor: AppConstants.posRed,
        textColor: AppConstants.posRed,
      ),
    );
  }

  Widget _headerPill({
    required IconData icon,
    required String label,
    required bool showLabel,
    required Color background,
    required Color border,
    required Color iconColor,
    required Color textColor,
    IconData? trailing,
  }) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      height: 44,
      padding: EdgeInsets.symmetric(horizontal: showLabel ? 16 : 12),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 19, color: iconColor),
          if (showLabel) ...[
            const SizedBox(width: 9),
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: textColor,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
          if (showLabel && trailing != null) ...[
            const SizedBox(width: 4),
            Icon(trailing, size: 18, color: iconColor),
          ],
        ],
      ),
    );
  }

  // ── Profile dropdown ──────────────────────────────────────

  Widget _buildProfileMenu() {
    return PopupMenuButton<void>(
      tooltip: 'Profile',
      offset: const Offset(0, 54),
      color: Colors.white,
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: 0.16),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 272, maxWidth: 320),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppConstants.posBorderMedium),
      ),
      itemBuilder: (context) => [
        PopupMenuItem<void>(
          enabled: false,
          padding: EdgeInsets.zero,
          child: _buildProfileCard(),
        ),
      ],
      child: Container(
        width: 44,
        height: 44,
        decoration: BoxDecoration(
          color: AppConstants.posGreenLight,
          shape: BoxShape.circle,
          border: Border.all(color: AppConstants.posGreenBorder),
        ),
        child: const Icon(
          Icons.account_circle_outlined,
          size: 24,
          color: AppConstants.posTextDark,
        ),
      ),
    );
  }

  Widget _buildProfileCard() {
    final user = _user;
    final terminal = TerminalService.instance.current;

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppConstants.posGreen,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Center(
                  child: Text(
                    _initial,
                    style: GoogleFonts.inter(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 3),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: AppConstants.posGreenLight,
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: AppConstants.posGreenBorder),
                      ),
                      child: Text(
                        user?.role ?? 'Staff',
                        style: GoogleFonts.inter(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: AppConstants.posGreenDark,
                          letterSpacing: 0.3,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (user != null || terminal != null) ...[
            const SizedBox(height: 14),
            const Divider(height: 1, color: AppConstants.posBorder),
            const SizedBox(height: 12),
            if (user != null) ...[
              _profileRow(Icons.business_rounded, user.companyName),
              _profileRow(Icons.badge_outlined, 'Business ID: ${user.businessId}'),
              _profileRow(Icons.email_outlined, user.email),
            ],
            if (LocationService.instance.currentLocationName.isNotEmpty)
              _profileRow(
                Icons.storefront_rounded,
                'Location: ${LocationService.instance.currentLocationName}',
              ),
            if (terminal != null)
              _profileRow(
                terminal.isPrimary ? Icons.point_of_sale_rounded : Icons.tablet_mac_rounded,
                'Terminal: ${terminal.terminalName}',
              ),
          ],
        ],
      ),
    );
  }

  Widget _profileRow(IconData icon, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Icon(icon, size: 15, color: AppConstants.posTextLight),
          const SizedBox(width: 9),
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(fontSize: 12.5, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════
//  LOGOUT CONFIRMATION
// ══════════════════════════════════════════════════════

class _LogoutConfirmDialog extends StatelessWidget {
  const _LogoutConfirmDialog();

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      elevation: 18,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(28, 28, 28, 22),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: AppConstants.posRedLight,
                  shape: BoxShape.circle,
                  border: Border.all(color: const Color(0xFFFBD5D5), width: 1.5),
                ),
                child: const Icon(Icons.logout_rounded, size: 32, color: AppConstants.posRed),
              ),
              const SizedBox(height: 18),
              Text(
                'Log out of your account?',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 8),
              Text(
                'Your current session will end and you will need to sign in again to use the POS.',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  height: 1.5,
                  color: AppConstants.posTextMedium,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 24),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(context, false),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: AppConstants.posTextDark,
                        side: const BorderSide(color: AppConstants.posBorderMedium),
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                      ),
                      child: Text(
                        'Cancel',
                        style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ElevatedButton(
                      onPressed: () => Navigator.pop(context, true),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppConstants.posRed,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(vertical: 15),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
                      ),
                      child: Text(
                        'Logout',
                        style: GoogleFonts.inter(fontSize: 14, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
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

/// Header Sync Icon positioned immediately to the left of the Notification bell,
/// matching its exact `44×44` rounded container, palette, and badge pill.
///
/// Hosts [SyncOverlayController.headerSyncIconKey] so the 2-second progress
/// dialog smoothly shrinks and flies into this exact target when switching
/// Offline -> Online.
class HeaderSyncButton extends StatefulWidget {
  final VoidCallback? onOpenOfflineHistory;

  const HeaderSyncButton({
    super.key,
    this.onOpenOfflineHistory,
  });

  @override
  State<HeaderSyncButton> createState() => _HeaderSyncButtonState();
}

class _HeaderSyncButtonState extends State<HeaderSyncButton>
    with TickerProviderStateMixin {
  late final AnimationController _spinCtrl;
  late final AnimationController _pulseCtrl;
  late final Animation<double> _pulseScale;
  late final Listenable _syncListenable;

  @override
  void initState() {
    super.initState();
    _spinCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    );
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
    _pulseScale = TweenSequence<double>([
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.0, end: 1.18)
            .chain(CurveTween(curve: Curves.easeOutBack)),
        weight: 55,
      ),
      TweenSequenceItem(
        tween: Tween<double>(begin: 1.18, end: 1.0)
            .chain(CurveTween(curve: Curves.easeOut)),
        weight: 45,
      ),
    ]).animate(_pulseCtrl);

    _syncListenable = Listenable.merge([
      OfflineSyncService.instance.isSyncingNotifier,
      OfflineSyncService.instance.progressNotifier,
      AppModeController.instance.pendingQueueCount,
      AppModeController.instance.failedQueueCount,
      AppModeController.instance.outOfStockQueueCount,
      AppModeController.instance.omittedConflictCount,
    ]);

    OfflineSyncService.instance.isSyncingNotifier
        .addListener(_onSyncStateChanged);
    SyncOverlayController.arrivalPulseRevision.addListener(_onArrivalPulse);
    _onSyncStateChanged();
  }

  @override
  void dispose() {
    OfflineSyncService.instance.isSyncingNotifier
        .removeListener(_onSyncStateChanged);
    SyncOverlayController.arrivalPulseRevision.removeListener(_onArrivalPulse);
    _spinCtrl.dispose();
    _pulseCtrl.dispose();
    super.dispose();
  }

  void _onSyncStateChanged() {
    final syncing = OfflineSyncService.instance.isSyncingNotifier.value;
    if (syncing) {
      if (!_spinCtrl.isAnimating) _spinCtrl.repeat();
    } else {
      if (_spinCtrl.isAnimating) {
        _spinCtrl.stop();
        _spinCtrl.value = 0;
      }
    }
  }

  void _onArrivalPulse() {
    if (!mounted) return;
    _pulseCtrl.forward(from: 0);
  }

  Future<void> _showAllSyncedPopover(BuildContext btnContext) async {
    final box = btnContext.findRenderObject() as RenderBox?;
    final overlay =
        Overlay.maybeOf(btnContext)?.context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null) return;
    final topLeft = box.localToGlobal(Offset(0, box.size.height + 10), ancestor: overlay);
    final bottomRight =
        box.localToGlobal(Offset(box.size.width, box.size.height + 10), ancestor: overlay);

    await showMenu<void>(
      context: btnContext,
      position: RelativeRect.fromRect(
        Rect.fromPoints(topLeft, bottomRight),
        Offset.zero & overlay.size,
      ),
      color: Colors.white,
      elevation: 8,
      shadowColor: Colors.black.withValues(alpha: 0.16),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: AppConstants.posBorderMedium),
      ),
      items: [
        PopupMenuItem<void>(
          enabled: false,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.check_circle_rounded,
                size: 18,
                color: AppConstants.posGreenDark,
              ),
              const SizedBox(width: 8),
              Text(
                'All data synced',
                style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _syncListenable,
      builder: (context, _) {
        final isSyncing = OfflineSyncService.instance.isSyncingNotifier.value;
        final progress = OfflineSyncService.instance.progressNotifier.value;
        final issueCount = AppModeController.instance.pendingQueueCount.value +
            AppModeController.instance.failedQueueCount.value +
            AppModeController.instance.outOfStockQueueCount.value +
            AppModeController.instance.omittedConflictCount.value;
        final remaining = (progress != null && progress.totalOrders > 0)
            ? (progress.totalOrders - progress.processedOrders)
                .clamp(0, progress.totalOrders)
            : 0;

        final hasIssues = !isSyncing && issueCount > 0;
        final bg = hasIssues
            ? const Color(0xFFFFF7ED)
            : AppConstants.posGreenLight;
        final borderColor = isSyncing
            ? AppConstants.posGreen
            : (hasIssues
                ? const Color(0xFFFFE0A3)
                : AppConstants.posGreenBorder);
        final iconColor = isSyncing
            ? AppConstants.posGreenDark
            : (hasIssues ? const Color(0xFFB45309) : AppConstants.posTextDark);
        final badgeCount = isSyncing ? remaining : issueCount;
        final badgeColor =
            isSyncing ? AppConstants.posGreenDark : AppConstants.posRed;
        final tooltip = isSyncing
            ? 'Synchronizing offline data — tap to view progress'
            : (hasIssues
                ? '$issueCount offline record(s) need sync — tap to view'
                : 'All data synced');

        return Tooltip(
          message: tooltip,
          child: ScaleTransition(
            scale: _pulseScale,
            child: InkWell(
              key: const Key('header_sync_button'),
              onTap: () {
                if (isSyncing) {
                  showReopenSyncProgressDialog(context);
                } else if (hasIssues) {
                  widget.onOpenOfflineHistory?.call();
                } else {
                  _showAllSyncedPopover(context);
                }
              },
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Container(
                    key: SyncOverlayController.headerSyncIconKey,
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: bg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: borderColor,
                        width: isSyncing ? 1.5 : 1.0,
                      ),
                    ),
                    child: RotationTransition(
                      turns: _spinCtrl,
                      child: Icon(
                        Icons.sync_rounded,
                        size: 21,
                        color: iconColor,
                      ),
                    ),
                  ),
                  if (badgeCount > 0)
                    Positioned(
                      top: -4,
                      right: -4,
                      child: Container(
                        key: const Key('header_sync_badge'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 1,
                        ),
                        constraints: const BoxConstraints(minWidth: 18),
                        decoration: BoxDecoration(
                          color: badgeColor,
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                        child: Text(
                          '$badgeCount',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.inter(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
