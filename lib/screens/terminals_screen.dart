import 'dart:async';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/terminal_model.dart';
import '../services/app_mode_controller.dart';
import '../services/socket_service.dart';
import '../services/terminal_service.dart';
import '../utils/api_error_helper.dart';
import '../widgets/api_error_toaster.dart';

// ══════════════════════════════════════════════════════
//  TERMINALS SCREEN
//  Lists every terminal for the business and lets the
//  Primary Terminal operator toggle receipt printing
//  on a per-terminal basis.
//
//  Visible only when the signed-in device is a Primary
//  Terminal — the header's Settings dropdown enforces
//  this before navigating here.
// ══════════════════════════════════════════════════════

class TerminalsScreen extends StatefulWidget {
  const TerminalsScreen({super.key});

  @override
  State<TerminalsScreen> createState() => _TerminalsScreenState();
}

class _TerminalsScreenState extends State<TerminalsScreen> {
  bool _loading = true;
  String? _error;
  List<TerminalModel> _terminals = [];

  // Tracks which terminal rows are awaiting a server response so we can show
  // a per-row loading indicator without blocking anything else.
  final Set<int> _toggling = {};

  StreamSubscription<Map<String, dynamic>>? _terminalUpdatedSub;

  @override
  void initState() {
    super.initState();
    _loadTerminals();

    // Keep the list live: if another operator toggles something on a different
    // device, the socket event arrives here and updates the row in place.
    _terminalUpdatedSub =
        SocketService.instance.onTerminalUpdated.listen(_onTerminalUpdated);
  }

  @override
  void dispose() {
    _terminalUpdatedSub?.cancel();
    super.dispose();
  }

  // ── Data loading ──────────────────────────────────────────────────────────

  Future<void> _loadTerminals() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });

    // Fetch ALL terminals (active + inactive) so the operator can see the full
    // picture. The default ?status=Active filter is intentionally omitted here.
    try {
      final res = await TerminalService.instance.fetchTerminals(
        subOnly: false,
        includeInactive: true,
      );
      if (!mounted) return;

      if (res['success'] == true) {
        setState(() {
          _terminals = List<TerminalModel>.from(res['terminals'] as List? ?? []);
          _loading = false;
        });
      } else {
        ApiErrorToaster.showIfStandardFailure(context, result: res);
        setState(() {
          _error = ApiErrorHelper.sanitizeFailureMessage(
            res['message']?.toString(),
          );
          _loading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      final err = ApiErrorHelper.fromException(e);
      ApiErrorToaster.showIfStandardFailure(context, result: err);
      setState(() {
        _error = err['message']?.toString();
        _loading = false;
      });
    }
  }

  void _onTerminalUpdated(Map<String, dynamic> payload) {
    if (AppModeController.instance.isOfflineMode) return;
    final id = payload['id'];
    if (id == null) return;
    final termId = id is int ? id : int.tryParse('$id') ?? -1;
    final pr = payload['print_receipt'];
    bool? printReceipt;
    if (pr is bool) printReceipt = pr;
    if (pr is int) printReceipt = pr != 0;
    if (printReceipt == null) return;

    if (!mounted) return;
    setState(() {
      _terminals = [
        for (final t in _terminals)
          if (t.id == termId) t.copyWith(printReceipt: printReceipt) else t,
      ];
    });
  }

  // ── Toggle handler ────────────────────────────────────────────────────────

  Future<void> _togglePrintReceipt(TerminalModel terminal, bool value) async {
    if (_toggling.contains(terminal.id)) return; // already in flight

    setState(() => _toggling.add(terminal.id));

    final res = await TerminalService.instance.updateTerminalPrintReceipt(
      terminalId: terminal.id,
      printReceipt: value,
    );

    if (!mounted) return;
    setState(() {
      _toggling.remove(terminal.id);
      if (res['success'] == true) {
        // Optimistic update (the socket event may arrive later too — idempotent).
        _terminals = [
          for (final t in _terminals)
            if (t.id == terminal.id) t.copyWith(printReceipt: value) else t,
        ];
      }
    });

    final msg = res['message']?.toString() ?? '';
    if (msg.isNotEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(msg),
            backgroundColor:
                res['success'] == true ? AppConstants.posGreen : AppConstants.posRed,
            behavior: SnackBarBehavior.floating,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            margin: const EdgeInsets.all(16),
          ),
        );
      }
    }
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppConstants.posBackground,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildPageHeader(),
          Expanded(child: _buildBody()),
        ],
      ),
    );
  }

  Widget _buildPageHeader() {
    return Container(
      padding: const EdgeInsets.fromLTRB(28, 24, 28, 20),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: AppConstants.posBorder)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Terminals',
                  style: GoogleFonts.inter(
                    fontSize: 22,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 4),
                Text(
                  'Configure receipt printing for each terminal. '
                  'When enabled, this device will automatically print '
                  'a customer receipt whenever that terminal completes an order.',
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: AppConstants.posTextMedium,
                    height: 1.5,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          // Refresh button
          _loading
              ? const SizedBox(
                  width: 36, height: 36, child: CircularProgressIndicator())
              : InkWell(
                  onTap: _loadTerminals,
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: AppConstants.posGreenBorder),
                    ),
                    child: const Icon(Icons.refresh_rounded,
                        size: 18, color: AppConstants.posGreenDark),
                  ),
                ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.error_outline_rounded,
                size: 48, color: AppConstants.posRed),
            const SizedBox(height: 16),
            Text(
              _error!,
              style: GoogleFonts.inter(
                  fontSize: 14, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: _loadTerminals,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Try Again'),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppConstants.posGreen,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
            ),
          ],
        ),
      );
    }

    if (_terminals.isEmpty) {
      return Center(
        child: Text(
          'No terminals found.',
          style: GoogleFonts.inter(
              fontSize: 14, color: AppConstants.posTextMedium).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      );
    }

    // Primary first, then Sub terminals alphabetically.
    final sorted = [..._terminals]..sort((a, b) {
        if (a.isPrimary && !b.isPrimary) return -1;
        if (!a.isPrimary && b.isPrimary) return 1;
        return a.terminalName.compareTo(b.terminalName);
      });

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Info banner explaining what Print Receipt does.
          _buildInfoBanner(),
          const SizedBox(height: 20),
          // Terminal cards
          for (final terminal in sorted) ...[
            _TerminalCard(
              terminal: terminal,
              isToggling: _toggling.contains(terminal.id),
              onToggle: (v) => _togglePrintReceipt(terminal, v),
            ),
            const SizedBox(height: 12),
          ],
        ],
      ),
    );
  }

  Widget _buildInfoBanner() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFFBFDBFE)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(Icons.info_outline_rounded,
              size: 18, color: Color(0xFF2563EB)),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Print Receipt controls whether the Primary Terminal automatically '
              'prints a customer receipt when an order is completed on each terminal. '
              'Disable it for terminals where you do not want a paper copy.',
              style: GoogleFonts.inter(
                fontSize: 13,
                color: const Color(0xFF1E40AF),
                height: 1.55,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }
}

// ══════════════════════════════════════════════════════
//  TERMINAL CARD
//  A single terminal row with its type badge and the
//  Print Receipt toggle.
// ══════════════════════════════════════════════════════

class _TerminalCard extends StatelessWidget {
  final TerminalModel terminal;
  final bool isToggling;
  final ValueChanged<bool> onToggle;

  const _TerminalCard({
    required this.terminal,
    required this.isToggling,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    final isPrimary = terminal.isPrimary;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isPrimary
              ? AppConstants.posGreenBorder
              : AppConstants.posBorderMedium,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.04),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        children: [
          // Terminal icon
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: isPrimary
                  ? AppConstants.posGreenLight
                  : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(11),
              border: Border.all(
                color: isPrimary
                    ? AppConstants.posGreenBorder
                    : AppConstants.posBorder,
              ),
            ),
            child: Icon(
              isPrimary
                  ? Icons.computer_rounded
                  : Icons.tablet_android_rounded,
              size: 22,
              color: isPrimary
                  ? AppConstants.posGreenDark
                  : AppConstants.posTextMedium,
            ),
          ),
          const SizedBox(width: 16),
          // Name + type + status
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        terminal.terminalName,
                        style: GoogleFonts.inter(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: AppConstants.posTextDark,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    _TypeBadge(isPrimary: isPrimary),
                    if (!terminal.isActive) ...[
                      const SizedBox(width: 6),
                      _StatusBadge(status: terminal.status),
                    ],
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Code: ${terminal.terminalCode}',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
          const SizedBox(width: 20),
          // Print Receipt toggle (Sub-terminals only; Primary is always enabled)
          if (isPrimary)
            const _PrimaryPrintAlwaysOnBadge()
          else
            _PrintReceiptToggle(
              value: terminal.printReceipt,
              isLoading: isToggling,
              onChanged: onToggle,
            ),
        ],
      ),
    );
  }
}

class _PrimaryPrintAlwaysOnBadge extends StatelessWidget {
  const _PrimaryPrintAlwaysOnBadge();

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Print Receipt',
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: AppConstants.posGreenLight,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: AppConstants.posGreenBorder),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.check_circle_rounded,
                size: 14,
                color: AppConstants.posGreenDark,
              ),
              const SizedBox(width: 5),
              Text(
                'Always ON',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posGreenDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _TypeBadge extends StatelessWidget {
  final bool isPrimary;
  const _TypeBadge({required this.isPrimary});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: isPrimary
            ? AppConstants.posGreenLight
            : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isPrimary
              ? AppConstants.posGreenBorder
              : AppConstants.posBorderMedium,
        ),
      ),
      child: Text(
        isPrimary ? 'Primary' : 'Sub',
        style: GoogleFonts.inter(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: isPrimary
              ? AppConstants.posGreenDark
              : AppConstants.posTextMedium,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }
}

class _StatusBadge extends StatelessWidget {
  final String status;
  const _StatusBadge({required this.status});

  @override
  Widget build(BuildContext context) {
    final isActive = status == 'Active';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: isActive
            ? const Color(0xFFECFDF5)
            : const Color(0xFFFFF7ED),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: isActive
              ? const Color(0xFFA7F3D0)
              : const Color(0xFFFDE68A),
        ),
      ),
      child: Text(
        status,
        style: GoogleFonts.inter(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          color: isActive
              ? const Color(0xFF065F46)
              : const Color(0xFF92400E),
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }
}

// ── Print Receipt toggle with label and inline loader ─────────────────────

class _PrintReceiptToggle extends StatelessWidget {
  final bool value;
  final bool isLoading;
  final ValueChanged<bool> onChanged;

  const _PrintReceiptToggle({
    required this.value,
    required this.isLoading,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'Print Receipt',
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w500,
            color: AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 4),
        isLoading
            ? const SizedBox(
                width: 46,
                height: 26,
                child: Center(
                  child: SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  ),
                ),
              )
            : Switch(
                value: value,
                onChanged: onChanged,
                activeThumbColor: AppConstants.posGreen,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
      ],
    );
  }
}
