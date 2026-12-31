import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';

// ══════════════════════════════════════════════════════
//  CUSTOM ON-SCREEN KEYBOARD FOR POS
//
//  Opens on the left side when editing product forms,
//  keeping the right-side product drawer 100% visible.
// ══════════════════════════════════════════════════════

enum KeyboardLayoutType {
  qwerty,
  numeric,
  symbols,
}

class CustomOnScreenKeyboard extends StatefulWidget {
  final TextEditingController controller;
  final String fieldLabel;
  final bool isNumeric;
  final double keyHeight;
  final VoidCallback? onNext;
  final VoidCallback? onPrev;
  final VoidCallback? onClose;

  const CustomOnScreenKeyboard({
    super.key,
    required this.controller,
    required this.fieldLabel,
    this.isNumeric = false,
    this.keyHeight = 48.0,
    this.onNext,
    this.onPrev,
    this.onClose,
  });

  /// Inserts text at the current selection or end of the controller
  static void insertText(TextEditingController controller, String text) {
    final current = controller.text;
    final selection = controller.selection;

    int start = selection.start;
    int end = selection.end;

    if (start < 0 || end < 0 || start > current.length || end > current.length) {
      start = current.length;
      end = current.length;
    }

    final newText = current.replaceRange(start, end, text);
    controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: start + text.length),
    );
  }

  /// Deletes the character before cursor or removes selected text
  static void deleteText(TextEditingController controller) {
    final current = controller.text;
    final selection = controller.selection;

    int start = selection.start;
    int end = selection.end;

    if (start < 0 || end < 0 || start > current.length || end > current.length) {
      start = current.length;
      end = current.length;
    }

    if (start == end) {
      if (start > 0) {
        final newText = current.substring(0, start - 1) + current.substring(start);
        controller.value = TextEditingValue(
          text: newText,
          selection: TextSelection.collapsed(offset: start - 1),
        );
      }
    } else {
      final newText = current.substring(0, start) + current.substring(end);
      controller.value = TextEditingValue(
        text: newText,
        selection: TextSelection.collapsed(offset: start),
      );
    }
  }

  /// Clears the entire text
  static void clearText(TextEditingController controller) {
    controller.value = const TextEditingValue(
      text: '',
      selection: TextSelection.collapsed(offset: 0),
    );
  }

  @override
  State<CustomOnScreenKeyboard> createState() => _CustomOnScreenKeyboardState();
}

class _CustomOnScreenKeyboardState extends State<CustomOnScreenKeyboard> {
  late KeyboardLayoutType _layout;
  bool _isCaps = true;

  @override
  void initState() {
    super.initState();
    _layout = widget.isNumeric ? KeyboardLayoutType.numeric : KeyboardLayoutType.qwerty;
  }

  @override
  void didUpdateWidget(CustomOnScreenKeyboard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.isNumeric != widget.isNumeric) {
      setState(() {
        _layout = widget.isNumeric ? KeyboardLayoutType.numeric : KeyboardLayoutType.qwerty;
      });
    }
  }

  void _onKeyPress(String char) {
    final text = _isCaps ? char.toUpperCase() : char.toLowerCase();
    CustomOnScreenKeyboard.insertText(widget.controller, text);
  }

  void _onBackspace() {
    CustomOnScreenKeyboard.deleteText(widget.controller);
  }

  void _onClear() {
    CustomOnScreenKeyboard.clearText(widget.controller);
  }

  void _toggleCaps() {
    setState(() => _isCaps = !_isCaps);
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFE5E7EB), width: 1.2),
          boxShadow: const [
            BoxShadow(
              color: Color(0x18000000),
              blurRadius: 18,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header Bar: Field Name & Navigation Controls
            _buildHeader(),
            const SizedBox(height: 12),
            const Divider(height: 1, color: Color(0xFFF3F4F6)),
            const SizedBox(height: 12),

            // Keyboard Body according to active layout
            if (_layout == KeyboardLayoutType.numeric)
              _buildNumericLayout()
            else if (_layout == KeyboardLayoutType.symbols)
              _buildSymbolsLayout()
            else
              _buildQwertyLayout(),
          ],
        ),
      ),
    );
  }

  // ── HEADER BAR ──
  Widget _buildHeader() {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            color: AppConstants.posGreenLight,
            borderRadius: BorderRadius.circular(8),
          ),
          child: const Icon(
            Icons.keyboard_rounded,
            size: 18,
            color: AppConstants.posGreen,
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'ON-SCREEN KEYBOARD',
                style: GoogleFonts.inter(
                  fontSize: 10,
                  fontWeight: FontWeight.w800,
                  color: AppConstants.posGreen,
                  letterSpacing: 0.8,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              Flexible(
                child: Text(
                  widget.fieldLabel.isNotEmpty ? widget.fieldLabel : 'Editing Input',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
        ),

        // Layout Selector Tabs
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: const Color(0xFFF3F4F6),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildModeTab(
                label: 'ABC',
                isActive: _layout == KeyboardLayoutType.qwerty,
                onTap: () => setState(() => _layout = KeyboardLayoutType.qwerty),
              ),
              const SizedBox(width: 2),
              _buildModeTab(
                label: '123',
                isActive: _layout == KeyboardLayoutType.numeric,
                onTap: () => setState(() => _layout = KeyboardLayoutType.numeric),
              ),
              const SizedBox(width: 2),
              _buildModeTab(
                label: '#+=',
                isActive: _layout == KeyboardLayoutType.symbols,
                onTap: () => setState(() => _layout = KeyboardLayoutType.symbols),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),

        // Prev & Next navigation buttons
        if (widget.onPrev != null) ...[
          _buildNavButton(
            icon: Icons.arrow_upward_rounded,
            tooltip: 'Previous Field',
            onTap: widget.onPrev!,
          ),
          const SizedBox(width: 4),
        ],
        if (widget.onNext != null) ...[
          _buildNavButton(
            icon: Icons.arrow_downward_rounded,
            tooltip: 'Next Field',
            onTap: widget.onNext!,
          ),
          const SizedBox(width: 6),
        ],

        // Close / Hide button
        if (widget.onClose != null)
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: widget.onClose,
              borderRadius: BorderRadius.circular(8),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEE2E2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.keyboard_hide_rounded, size: 15, color: AppConstants.posRed),
                    const SizedBox(width: 4),
                    Text(
                      'Hide',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posRed,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildModeTab({
    required String label,
    required bool isActive,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: isActive ? Colors.white : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
            boxShadow: isActive
                ? const [
                    BoxShadow(
                      color: Color(0x0F000000),
                      blurRadius: 3,
                      offset: Offset(0, 1),
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: isActive ? FontWeight.w800 : FontWeight.w600,
              color: isActive ? AppConstants.posGreen : AppConstants.posTextMedium,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      ),
    );
  }

  Widget _buildNavButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: const Color(0xFFF3F4F6),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(icon, size: 16, color: AppConstants.posTextDark),
        ),
      ),
    );
  }

  // ── QWERTY LAYOUT ──
  Widget _buildQwertyLayout() {
    const row1 = ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0', '-'];
    const row2 = ['Q', 'W', 'E', 'R', 'T', 'Y', 'U', 'I', 'O', 'P'];
    const row3 = ['A', 'S', 'D', 'F', 'G', 'H', 'J', 'K', 'L'];
    const row4 = ['Z', 'X', 'C', 'V', 'B', 'N', 'M'];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Number row
        _buildCharRow(row1, isDigitRow: true),
        const SizedBox(height: 6),

        // Row Q-P
        _buildCharRow(row2),
        const SizedBox(height: 6),

        // Row A-L
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: _buildCharRow(row3),
        ),
        const SizedBox(height: 6),

        // Row Shift + Z-M + Backspace
        Row(
          children: [
            // Shift / Caps key
            Expanded(
              flex: 3,
              child: _buildSpecialKey(
                icon: _isCaps ? Icons.arrow_circle_up_rounded : Icons.arrow_upward_rounded,
                label: 'Caps',
                isActive: _isCaps,
                activeColor: AppConstants.posGreen,
                onTap: _toggleCaps,
              ),
            ),
            const SizedBox(width: 4),

            // Letter keys Z-M
            ...row4.map((k) {
              return Expanded(
                flex: 2,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: _buildKey(
                    label: _isCaps ? k.toUpperCase() : k.toLowerCase(),
                    onTap: () => _onKeyPress(k),
                  ),
                ),
              );
            }),
            const SizedBox(width: 4),

            // Backspace key
            Expanded(
              flex: 3,
              child: _buildSpecialKey(
                icon: Icons.backspace_outlined,
                label: '',
                onTap: _onBackspace,
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),

        // Spacebar & Utility row
        Row(
          children: [
            // Clear Key
            Expanded(
              flex: 2,
              child: _buildSpecialKey(
                label: 'Clear',
                textColor: AppConstants.posRed,
                bgColor: const Color(0xFFFFF1F2),
                borderColor: const Color(0xFFFECDD3),
                onTap: _onClear,
              ),
            ),
            const SizedBox(width: 4),

            // Comma Key
            Expanded(
              flex: 1,
              child: _buildKey(label: ',', onTap: () => _onKeyPress(',')),
            ),
            const SizedBox(width: 4),

            // Spacebar
            Expanded(
              flex: 6,
              child: _buildKey(
                label: 'Space',
                isSpace: true,
                onTap: () => CustomOnScreenKeyboard.insertText(widget.controller, ' '),
              ),
            ),
            const SizedBox(width: 4),

            // Period Key
            Expanded(
              flex: 1,
              child: _buildKey(label: '.', onTap: () => _onKeyPress('.')),
            ),
            const SizedBox(width: 4),

            // Next / Done Key
            Expanded(
              flex: 2,
              child: _buildSpecialKey(
                label: widget.onNext != null ? 'Next ➔' : 'Done ✓',
                textColor: Colors.white,
                bgColor: AppConstants.posGreen,
                borderColor: AppConstants.posGreen,
                onTap: () {
                  if (widget.onNext != null) {
                    widget.onNext!();
                  } else if (widget.onClose != null) {
                    widget.onClose!();
                  }
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ── NUMERIC LAYOUT ──
  Widget _buildNumericLayout() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Left Column: Quick Amount Presets
        Expanded(
          flex: 4,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildPresetRow(['10', '20', '50']),
              const SizedBox(height: 6),
              _buildPresetRow(['100', '200', '500']),
              const SizedBox(height: 6),
              _buildPresetRow(['00', '000', '%']),
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: _buildSpecialKey(
                  label: 'Clear Field',
                  textColor: AppConstants.posRed,
                  bgColor: const Color(0xFFFFF1F2),
                  borderColor: const Color(0xFFFECDD3),
                  onTap: _onClear,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        const VerticalDivider(width: 1, color: Color(0xFFE5E7EB)),
        const SizedBox(width: 12),

        // Right Column: 3x4 Numpad Grid
        Expanded(
          flex: 6,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildCharRow(['1', '2', '3']),
              const SizedBox(height: 6),
              _buildCharRow(['4', '5', '6']),
              const SizedBox(height: 6),
              _buildCharRow(['7', '8', '9']),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: _buildKey(
                        label: '.',
                        fontSize: 22,
                        onTap: () => _onKeyPress('.'),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: _buildKey(
                        label: '0',
                        fontSize: 18,
                        onTap: () => _onKeyPress('0'),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 2),
                      child: _buildSpecialKey(
                        icon: Icons.backspace_outlined,
                        label: '',
                        onTap: _onBackspace,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPresetRow(List<String> presets) {
    return Row(
      children: presets.map((p) {
        return Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: _buildKey(
              label: p,
              fontSize: 13,
              bgColor: const Color(0xFFF3F4F6),
              onTap: () => CustomOnScreenKeyboard.insertText(widget.controller, p),
            ),
          ),
        );
      }).toList(),
    );
  }

  // ── SYMBOLS LAYOUT ──
  Widget _buildSymbolsLayout() {
    const row1 = ['[', ']', '{', '}', '#', '%', '^', '*', '+', '='];
    const row2 = ['_', '\\', '|', '~', '<', '>', '₹', '\$', '€', '£'];
    const row3 = ['•', '?', '!', ':', ';', '"', '\'', '(', ')', '/'];

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildCharRow(row1),
        const SizedBox(height: 6),
        _buildCharRow(row2),
        const SizedBox(height: 6),
        _buildCharRow(row3),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              flex: 2,
              child: _buildSpecialKey(
                label: 'Clear',
                textColor: AppConstants.posRed,
                bgColor: const Color(0xFFFFF1F2),
                borderColor: const Color(0xFFFECDD3),
                onTap: _onClear,
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              flex: 6,
              child: _buildKey(
                label: 'Space',
                isSpace: true,
                onTap: () => CustomOnScreenKeyboard.insertText(widget.controller, ' '),
              ),
            ),
            const SizedBox(width: 4),
            Expanded(
              flex: 2,
              child: _buildSpecialKey(
                icon: Icons.backspace_outlined,
                label: '',
                onTap: _onBackspace,
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ── HELPER ROW BUILDER ──
  Widget _buildCharRow(List<String> keys, {bool isDigitRow = false}) {
    return Row(
      children: keys.map((k) {
        final label = _isCaps ? k.toUpperCase() : k.toLowerCase();
        return Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: _buildKey(
              label: label,
              fontSize: isDigitRow ? 14 : 16,
              onTap: () => _onKeyPress(k),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildKey({
    required String label,
    required VoidCallback onTap,
    double fontSize = 16,
    Color? bgColor,
    Color? textColor,
    bool isSpace = false,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Ink(
          height: widget.keyHeight,
          decoration: BoxDecoration(
            color: bgColor ?? const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: const Color(0xFFE5E7EB)),
            boxShadow: const [
              BoxShadow(
                color: Color(0x06000000),
                blurRadius: 2,
                offset: Offset(0, 1),
              ),
            ],
          ),
          child: Center(
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: fontSize,
                fontWeight: isSpace ? FontWeight.w600 : FontWeight.w700,
                color: textColor ?? AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSpecialKey({
    String? label,
    IconData? icon,
    bool isActive = false,
    Color? activeColor,
    Color? bgColor,
    Color? borderColor,
    Color? textColor,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Ink(
          height: widget.keyHeight,
          decoration: BoxDecoration(
            color: isActive
                ? (activeColor?.withValues(alpha: 0.15) ?? AppConstants.posGreenLight)
                : (bgColor ?? const Color(0xFFF3F4F6)),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isActive
                  ? (activeColor ?? AppConstants.posGreen)
                  : (borderColor ?? const Color(0xFFE5E7EB)),
              width: isActive ? 1.4 : 1.0,
            ),
          ),
          child: Center(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (icon != null)
                  Icon(
                    icon,
                    size: 16,
                    color: isActive
                        ? (activeColor ?? AppConstants.posGreen)
                        : (textColor ?? AppConstants.posTextDark),
                  ),
                if (icon != null && label != null && label.isNotEmpty)
                  const SizedBox(width: 4),
                if (label != null && label.isNotEmpty)
                  Text(
                    label,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: isActive
                          ? (activeColor ?? AppConstants.posGreen)
                          : (textColor ?? AppConstants.posTextDark),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
