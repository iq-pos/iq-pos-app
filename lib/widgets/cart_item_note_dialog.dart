import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';

/// Quick kitchen/order note presets staff can tap to build a note fast.
const List<String> kQuickItemNotePresets = [
  'Less Sugar',
  'No Sugar',
  'No Ice',
  'Less Ice',
  'Extra Spicy',
  'Less Spicy',
  'No Onion',
  'No Garlic',
  'Extra Crispy',
  'Pack Separately',
];

/// Normalizes an optional item note: returns `null` when blank.
String? normalizeItemNote(String? raw) {
  if (raw == null) return null;
  final trimmed = raw.replaceAll('\r\n', '\n').replaceAll('\r', '\n').trim();
  return trimmed.isEmpty ? null : trimmed;
}

/// Opens the Item Note editor dialog for a cart item.
///
/// Returns:
/// - a trimmed non-empty string when saved via **Done**
/// - `''` when cleared via **Clear** or saved empty via **Done**
/// - `null` when cancelled/dismissed without saving
Future<String?> showItemNoteDialog(
  BuildContext context, {
  required String productName,
  String? initialNote,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _ItemNoteDialog(
      productName: productName,
      initialNote: initialNote,
    ),
  );
}

/// Opens a read-only popup displaying an item's attached note, with an option
/// to switch straight into editing it.
///
/// Returns `true` if the user tapped **Edit**, otherwise `false`/`null`.
Future<bool?> showItemNoteViewDialog(
  BuildContext context, {
  required String productName,
  required String note,
}) {
  final cleanNote = normalizeItemNote(note) ?? '';
  return showDialog<bool>(
    context: context,
    builder: (ctx) => Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: const Color(0xFFFCD34D)),
                    ),
                    child: const Icon(
                      Icons.sticky_note_2_rounded,
                      color: Color(0xFFD97706),
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Item Note',
                          style: GoogleFonts.inter(
                            fontSize: 16.5,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          productName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.of(ctx).pop(false),
                    icon: const Icon(
                      Icons.close_rounded,
                      color: AppConstants.posTextLight,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFFBEB),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFFDE68A)),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(top: 1),
                      child: Icon(
                        Icons.sticky_note_2_outlined,
                        size: 16,
                        color: Color(0xFFB45309),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        cleanNote,
                        style: GoogleFonts.inter(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          height: 1.4,
                          color: const Color(0xFF92400E),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton.icon(
                    onPressed: () => Navigator.of(ctx).pop(true),
                    icon: const Icon(
                      Icons.edit_outlined,
                      size: 16,
                      color: Color(0xFFD97706),
                    ),
                    label: Text(
                      'Edit Note',
                      style: GoogleFonts.inter(
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFFD97706),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: () => Navigator.of(ctx).pop(false),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppConstants.posGreen,
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 11,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: Text(
                      'Close',
                      style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

/// Compact amber note indicator shown under/beside items in Cart and Sales History.
class ItemNoteChip extends StatelessWidget {
  final String note;
  final VoidCallback? onTap;
  final bool compact;

  const ItemNoteChip({
    super.key,
    required this.note,
    this.onTap,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final cleanNote = normalizeItemNote(note);
    if (cleanNote == null) return const SizedBox.shrink();

    final badge = Container(
      padding: EdgeInsets.symmetric(
        horizontal: compact ? 6 : 8,
        vertical: compact ? 2 : 3,
      ),
      decoration: BoxDecoration(
        color: const Color(0xFFFFFBEB),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: const Color(0xFFFCD34D)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.sticky_note_2_rounded,
            size: compact ? 12 : 13.5,
            color: const Color(0xFFD97706),
          ),
          const SizedBox(width: 4),
          Flexible(
            child: Text(
              'Note: $cleanNote',
              maxLines: compact ? 1 : 3,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: compact ? 10.5 : 11,
                fontWeight: FontWeight.w600,
                color: const Color(0xFF92400E),
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );

    if (onTap == null) return badge;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: badge,
    );
  }
}

class _ItemNoteDialog extends StatefulWidget {
  final String productName;
  final String? initialNote;

  const _ItemNoteDialog({
    required this.productName,
    this.initialNote,
  });

  @override
  State<_ItemNoteDialog> createState() => _ItemNoteDialogState();
}

class _ItemNoteDialogState extends State<_ItemNoteDialog> {
  late final TextEditingController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: normalizeItemNote(widget.initialNote) ?? '');
    _ctrl.addListener(_onChanged);
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _ctrl.removeListener(_onChanged);
    _ctrl.dispose();
    super.dispose();
  }

  List<String> _currentParts() {
    return _ctrl.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
  }

  bool _isPresetSelected(String preset) {
    final target = preset.toLowerCase();
    return _currentParts().any((p) => p.toLowerCase() == target);
  }

  void _togglePreset(String preset) {
    final parts = _currentParts();
    final idx = parts.indexWhere((p) => p.toLowerCase() == preset.toLowerCase());
    if (idx >= 0) {
      parts.removeAt(idx);
    } else {
      parts.add(preset);
    }
    final nextText = parts.join(', ');
    _ctrl.value = TextEditingValue(
      text: nextText,
      selection: TextSelection.collapsed(offset: nextText.length),
    );
  }

  void _done() {
    Navigator.of(context).pop(_ctrl.text.trim());
  }

  @override
  Widget build(BuildContext context) {
    final hasExisting = normalizeItemNote(widget.initialNote) != null;

    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 500),
        child: Padding(
          padding: const EdgeInsets.all(22),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      decoration: BoxDecoration(
                        color: const Color(0xFFFEF3C7),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFFFCD34D)),
                      ),
                      child: const Icon(
                        Icons.sticky_note_2_rounded,
                        color: Color(0xFFD97706),
                        size: 21,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Item Note',
                            style: GoogleFonts.inter(
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          Text(
                            widget.productName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: AppConstants.posTextMedium,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: AppConstants.posTextLight,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                const Divider(height: 1, color: Color(0xFFF3F4F6)),
                const SizedBox(height: 14),

                // Input field
                Text(
                  'Kitchen / Modification Note',
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 6),
                TextField(
                  key: const ValueKey('item_note_text_field'),
                  controller: _ctrl,
                  autofocus: true,
                  minLines: 2,
                  maxLines: 4,
                  maxLength: 250,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => _done(),
                  style: GoogleFonts.inter(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  decoration: InputDecoration(
                    hintText: 'e.g. Less sugar, no ice, extra spicy...',
                    hintStyle: GoogleFonts.inter(
                      fontSize: 13.5,
                      color: AppConstants.posTextLight,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    filled: true,
                    fillColor: const Color(0xFFFFFBEB),
                    contentPadding: const EdgeInsets.all(14),
                    suffixIcon: _ctrl.text.isNotEmpty
                        ? IconButton(
                            tooltip: 'Clear note',
                            onPressed: _ctrl.clear,
                            icon: const Icon(
                              Icons.cancel_rounded,
                              size: 18,
                              color: AppConstants.posTextLight,
                            ),
                          )
                        : null,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xFFFCD34D)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(color: Color(0xFFFCD34D)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: const BorderSide(
                        color: Color(0xFFD97706),
                        width: 1.6,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10),

                // Quick note chips
                Text(
                  'Quick Notes',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: kQuickItemNotePresets.map((preset) {
                    final selected = _isPresetSelected(preset);
                    return InkWell(
                      onTap: () => _togglePreset(preset),
                      borderRadius: BorderRadius.circular(20),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 11,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: selected
                              ? const Color(0xFFFEF3C7)
                              : const Color(0xFFF3F4F6),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                            color: selected
                                ? const Color(0xFFD97706)
                                : const Color(0xFFE5E7EB),
                            width: selected ? 1.3 : 1,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (selected) ...[
                              const Icon(
                                Icons.check_rounded,
                                size: 14,
                                color: Color(0xFFB45309),
                              ),
                              const SizedBox(width: 4),
                            ],
                            Text(
                              preset,
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: selected
                                    ? const Color(0xFF92400E)
                                    : AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 18),

                // Actions
                Row(
                  children: [
                    if (hasExisting)
                      TextButton.icon(
                        onPressed: () => Navigator.of(context).pop(''),
                        icon: const Icon(
                          Icons.delete_outline_rounded,
                          size: 16,
                          color: AppConstants.posRed,
                        ),
                        label: Text(
                          'Remove',
                          style: GoogleFonts.inter(
                            fontWeight: FontWeight.w600,
                            color: AppConstants.posRed,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    const Spacer(),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(
                        'Cancel',
                        style: GoogleFonts.inter(
                          color: AppConstants.posTextMedium,
                          fontWeight: FontWeight.w600,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton.icon(
                      key: const ValueKey('item_note_done_button'),
                      onPressed: _done,
                      icon: const Icon(Icons.check_rounded, size: 18),
                      label: Text(
                        'Done',
                        style: GoogleFonts.inter(fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppConstants.posGreen,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 22,
                          vertical: 12,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10),
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
