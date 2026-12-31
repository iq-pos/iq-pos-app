import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/printer_settings_model.dart';
import '../models/product_model.dart';
import 'barcode_view.dart';

// ══════════════════════════════════════════════════════
//  BARCODE PRODUCT PICKER
//
//  The "which products?" step shared by Print Barcode and Export Barcode.
//
//  One widget, two entry points. The two features are independent in what they
//  do with the answer — one drives a printer, the other writes a PDF — but the
//  question they ask is identical, and two copies of a checkbox list would
//  drift the moment one of them gained a search box.
//
//  Products without a usable SKU are shown rather than hidden, greyed and
//  unselectable, with the reason on the row. Hiding them would leave an
//  operator hunting for an item that is on the menu, in the inventory, and
//  simply absent from this list.
// ══════════════════════════════════════════════════════

/// What the picker was opened for. Changes only the wording and label-specific controls.
enum BarcodePickerMode { print, export, label }

extension _PickerModeInfo on BarcodePickerMode {
  String get title => switch (this) {
        BarcodePickerMode.print => 'Print Barcode',
        BarcodePickerMode.export => 'Export Barcode',
        BarcodePickerMode.label => 'Print Label',
      };

  String get confirmLabel => switch (this) {
        BarcodePickerMode.print => 'Print',
        BarcodePickerMode.export => 'Export PDF',
        BarcodePickerMode.label => 'Print Label',
      };

  IconData get icon => switch (this) {
        BarcodePickerMode.print => Icons.print_rounded,
        BarcodePickerMode.export => Icons.picture_as_pdf_rounded,
        BarcodePickerMode.label => Icons.label_outline_rounded,
      };

  String get emptySelectionMessage => switch (this) {
        BarcodePickerMode.print =>
          'Please select at least one product to print.',
        BarcodePickerMode.export =>
          'Please select at least one product to export.',
        BarcodePickerMode.label =>
          'Please select at least one product to print labels.',
      };

  String get unusableReason => switch (this) {
        BarcodePickerMode.print =>
          'No SKU — cannot be printed as a barcode.',
        BarcodePickerMode.export =>
          'No SKU — cannot be exported as a barcode.',
        BarcodePickerMode.label =>
          'No SKU — cannot be printed as a barcode label.',
      };
}

/// What the picker hands back. Null when the operator cancelled.
class BarcodePickerSelection {
  final List<ProductModel> products;

  /// Per-product label quantities (used in [BarcodePickerMode.label]).
  final Map<int, int> quantities;

  /// Exact per-item quantities aligned 1:1 with [products], avoiding id
  /// collisions when multiple variations of the same product are selected.
  final List<int>? itemQuantities;

  /// Which printer to send to. Always null in export mode.
  final PrinterSettings? printer;

  /// Selected barcode label size (used in [BarcodePickerMode.label]).
  final UsbLabelSize? labelSize;

  const BarcodePickerSelection({
    required this.products,
    this.quantities = const {},
    this.itemQuantities,
    this.printer,
    this.labelSize,
  });

  List<({ProductModel product, int quantity})> get itemsWithQuantities => [
        for (var i = 0; i < products.length; i++)
          (
            product: products[i],
            quantity: ((itemQuantities != null && i < itemQuantities!.length)
                    ? itemQuantities![i]
                    : (quantities[products[i].id] ?? 1))
                .clamp(1, 999),
          ),
      ];
}

/// Opens the picker. Returns null on Cancel.
Future<BarcodePickerSelection?> showBarcodeProductPicker({
  required BuildContext context,
  required BarcodePickerMode mode,
  required List<ProductModel> products,
  List<PrinterSettings> printers = const [],
  PrinterSettings? initialPrinter,
}) {
  return showDialog<BarcodePickerSelection>(
    context: context,
    builder: (_) => _BarcodeProductPicker(
      mode: mode,
      products: products,
      printers: printers,
      initialPrinter: initialPrinter,
    ),
  );
}

class _BarcodeProductPicker extends StatefulWidget {
  final BarcodePickerMode mode;
  final List<ProductModel> products;
  final List<PrinterSettings> printers;
  final PrinterSettings? initialPrinter;

  const _BarcodeProductPicker({
    required this.mode,
    required this.products,
    required this.printers,
    this.initialPrinter,
  });

  @override
  State<_BarcodeProductPicker> createState() => _BarcodeProductPickerState();
}

class _PickerEntry {
  final String key;
  final ProductModel product;
  final bool hasDuplicateProductId;

  const _PickerEntry({
    required this.key,
    required this.product,
    required this.hasDuplicateProductId,
  });

  String get widgetKeySuffix => hasDuplicateProductId ? key : '${product.id}';
}

class _BarcodeProductPickerState extends State<_BarcodeProductPicker> {
  /// Selected row keys. Variations of the same parent product share `product.id`
  /// and therefore must be keyed per variation SKU/name/occurrence rather than
  /// by `product.id` alone.
  final Set<String> _selected = {};
  final Map<String, int> _quantities = {};
  late List<_PickerEntry> _entries;

  final TextEditingController _searchCtrl = TextEditingController();
  String _query = '';
  PrinterSettings? _printer;
  late UsbLabelSize _labelSize;

  bool get _isLabelMode => widget.mode == BarcodePickerMode.label;

  List<_PickerEntry> _buildEntries(List<ProductModel> products) {
    final idCounts = <int, int>{};
    for (final p in products) {
      idCounts[p.id] = (idCounts[p.id] ?? 0) + 1;
    }
    final seenBaseKeys = <String, int>{};
    final out = <_PickerEntry>[];
    for (final p in products) {
      final baseKey = '${p.id}|${p.scanCode ?? ''}|${p.name}';
      final occ = seenBaseKeys[baseKey] ?? 0;
      seenBaseKeys[baseKey] = occ + 1;
      out.add(
        _PickerEntry(
          key: '$baseKey|$occ',
          product: p,
          hasDuplicateProductId: (idCounts[p.id] ?? 0) > 1,
        ),
      );
    }
    return out;
  }

  @override
  void initState() {
    super.initState();
    _entries = _buildEntries(widget.products);
    _printer = widget.initialPrinter ??
        (widget.printers.isNotEmpty ? widget.printers.first : null);
    _labelSize = _printer?.resolvedLabelSize ?? UsbLabelSize.standard;
  }

  @override
  void didUpdateWidget(covariant _BarcodeProductPicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.products, widget.products)) {
      _entries = _buildEntries(widget.products);
      final validKeys = {for (final e in _entries) e.key};
      _selected.removeWhere((k) => !validKeys.contains(k));
      _quantities.removeWhere((k, _) => !validKeys.contains(k));
    }
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  /// Products that can actually be turned into a barcode.
  List<_PickerEntry> get _usable =>
      _entries.where((e) => _isUsable(e.product)).toList();

  List<_PickerEntry> get _visible {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _entries;
    return _entries.where((e) {
      final p = e.product;
      return p.name.toLowerCase().contains(q) ||
          (p.sku?.toLowerCase().contains(q) ?? false) ||
          (p.scanCode?.toLowerCase().contains(q) ?? false);
    }).toList();
  }

  bool _isUsable(ProductModel p) => canEncodeCode39(p.scanCode ?? '');

  int _quantityFor(String entryKey) => _quantities[entryKey] ?? 1;

  void _toggleEntry(String entryKey, bool select) {
    setState(() {
      if (select) {
        _selected.add(entryKey);
        _quantities.putIfAbsent(entryKey, () => 1);
      } else {
        _selected.remove(entryKey);
        _quantities.remove(entryKey);
      }
    });
  }

  void _adjustQuantity(String entryKey, int delta) {
    setState(() {
      final next = (_quantityFor(entryKey) + delta).clamp(1, 999);
      _quantities[entryKey] = next;
    });
  }

  int get _totalLabelCount {
    var total = 0;
    for (final key in _selected) {
      total += _quantityFor(key);
    }
    return total;
  }

  /// Select All covers what is on screen and selectable, so it means what it
  /// says while a search is filtering the list.
  void _selectAll() {
    setState(() {
      for (final e in _visible.where((e) => _isUsable(e.product))) {
        _selected.add(e.key);
        _quantities.putIfAbsent(e.key, () => 1);
      }
    });
  }

  void _deselectAll() {
    setState(() {
      for (final e in _visible) {
        _selected.remove(e.key);
        _quantities.remove(e.key);
      }
    });
  }

  void _confirm() {
    if (_selected.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(widget.mode.emptySelectionMessage),
          backgroundColor: AppConstants.posRed,
        ),
      );
      return;
    }

    final chosenEntries =
        _entries.where((e) => _selected.contains(e.key)).toList();
    final chosen = [for (final e in chosenEntries) e.product];
    final itemQtys = [for (final e in chosenEntries) _quantityFor(e.key)];
    final qtyMap = <int, int>{
      for (final e in chosenEntries) e.product.id: _quantityFor(e.key),
    };
    Navigator.pop(
      context,
      BarcodePickerSelection(
        products: chosen,
        quantities: _isLabelMode ? qtyMap : const {},
        itemQuantities: _isLabelMode ? itemQtys : null,
        printer: (widget.mode == BarcodePickerMode.print || _isLabelMode)
            ? _printer
            : null,
        labelSize: _isLabelMode ? _labelSize : null,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final visible = _visible;
    final usableCount = _usable.length;
    final skippedCount = _entries.length - usableCount;

    return Dialog(
      backgroundColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: _isLabelMode ? 680 : 560,
          maxHeight: _isLabelMode ? 760 : 640,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildHeader(skippedCount),
            const Divider(height: 1, color: AppConstants.posBorder),
            _buildToolbar(visible),
            const Divider(height: 1, color: AppConstants.posBorder),
            Flexible(
              child: visible.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(vertical: 44),
                      child: Text(
                        _entries.isEmpty
                            ? 'No products to show.'
                            : 'No product matches "${_query.trim()}".',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.inter(
                          fontSize: 13,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    )
                  : ListView.separated(
                      shrinkWrap: true,
                      itemCount: visible.length,
                      separatorBuilder: (_, _) =>
                          const Divider(height: 1, color: AppConstants.posBorder),
                      itemBuilder: (_, i) => _buildRow(visible[i]),
                    ),
            ),
            if (_isLabelMode && _selected.isNotEmpty) ...[
              const Divider(height: 1, color: AppConstants.posBorder),
              _buildSelectedQuantitiesSummary(),
            ],
            const Divider(height: 1, color: AppConstants.posBorder),
            _buildFooter(),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader(int skippedCount) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: AppConstants.posGreenLight,
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(widget.mode.icon,
                size: 18, color: AppConstants.posGreen),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.mode.title,
                  style: GoogleFonts.inter(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
                Text(
                  _isLabelMode && _selected.isNotEmpty
                      ? '${_selected.length} product${_selected.length == 1 ? '' : 's'} selected · $_totalLabelCount label${_totalLabelCount == 1 ? '' : 's'} total'
                      : (skippedCount == 0
                          ? '${_selected.length} of ${_entries.length} selected'
                          : '${_selected.length} of ${_usable.length} selected · '
                              '$skippedCount without a SKU'),
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: skippedCount == 0
                        ? AppConstants.posTextMedium
                        : AppConstants.posOrange,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar(List<_PickerEntry> visible) {
    final selectableOnScreen =
        visible.where((e) => _isUsable(e.product)).length;
    final selectedOnScreen = visible
        .where((e) => _isUsable(e.product) && _selected.contains(e.key))
        .length;
    final allSelected =
        selectableOnScreen > 0 && selectedOnScreen >= selectableOnScreen;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 40,
              child: TextField(
                controller: _searchCtrl,
                onChanged: (v) => setState(() => _query = v),
                style: GoogleFonts.inter(fontSize: 13).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: Colors.white,
                  prefixIcon: const Icon(Icons.search_rounded,
                      size: 18, color: AppConstants.posTextLight),
                  hintText: 'Search product / SKU…',
                  hintStyle: GoogleFonts.inter(
                      fontSize: 13, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(9),
                    borderSide:
                        const BorderSide(color: AppConstants.posBorderMedium),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(9),
                    borderSide:
                        const BorderSide(color: AppConstants.posBorderMedium),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(9),
                    borderSide: const BorderSide(color: AppConstants.posGreen),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          TextButton(
            onPressed: allSelected ? _deselectAll : _selectAll,
            style: TextButton.styleFrom(
              foregroundColor: AppConstants.posGreen,
              padding: const EdgeInsets.symmetric(horizontal: 12),
            ),
            child: Text(
              allSelected ? 'Deselect all' : 'Select all',
              style: GoogleFonts.inter(
                  fontSize: 12.5, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRow(_PickerEntry entry) {
    final product = entry.product;
    final usable = _isUsable(product);
    final checked = _selected.contains(entry.key);
    final qty = _quantityFor(entry.key);

    return InkWell(
      // Null for an unusable product, so the whole row is inert rather than
      // only the checkbox — a tap that does nothing is less confusing than a
      // tap that silently fails.
      onTap: usable ? () => _toggleEntry(entry.key, !checked) : null,
      child: Opacity(
        opacity: usable ? 1 : 0.55,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              Checkbox(
                value: checked,
                activeColor: AppConstants.posGreen,
                onChanged: usable
                    ? (v) => _toggleEntry(entry.key, v == true)
                    : null,
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      product.name,
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      usable
                          ? product.scanCode!
                          : widget.mode.unusableReason,
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: usable
                            ? AppConstants.posTextMedium
                            : AppConstants.posOrange,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
              if (_isLabelMode && usable && checked)
                _buildQuantityStepper(entry, qty),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQuantityStepper(_PickerEntry entry, int qty) {
    final suffix = entry.widgetKeySuffix;
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: AppConstants.posBorderMedium),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          InkWell(
            key: Key('label_qty_minus_$suffix'),
            onTap: qty > 1 ? () => _adjustQuantity(entry.key, -1) : null,
            borderRadius: const BorderRadius.horizontal(left: Radius.circular(7)),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Icon(
                Icons.remove_rounded,
                size: 16,
                color: qty > 1
                    ? AppConstants.posTextDark
                    : AppConstants.posTextLight,
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Text(
              '$qty',
              key: Key('label_qty_value_$suffix'),
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
          InkWell(
            key: Key('label_qty_plus_$suffix'),
            onTap: () => _adjustQuantity(entry.key, 1),
            borderRadius:
                const BorderRadius.horizontal(right: Radius.circular(7)),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Icon(
                Icons.add_rounded,
                size: 16,
                color: AppConstants.posGreen,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectedQuantitiesSummary() {
    final selectedEntries =
        _entries.where((e) => _selected.contains(e.key)).toList();

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
      color: const Color(0xFFF6FBF7),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.checklist_rounded,
                  size: 15, color: AppConstants.posGreenDark),
              const SizedBox(width: 6),
              Text(
                'Selected Products (${selectedEntries.length}) · $_totalLabelCount Sticker${_totalLabelCount == 1 ? '' : 's'}',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posGreenDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 84),
            child: SingleChildScrollView(
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final e in selectedEntries)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 4),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: AppConstants.posGreenBorder),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '${e.product.name} × ${_quantityFor(e.key)}',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(width: 4),
                          InkWell(
                            onTap: () => _toggleEntry(e.key, false),
                            child: const Icon(
                              Icons.close_rounded,
                              size: 14,
                              color: AppConstants.posTextMedium,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLabelSizePicker() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Label Size (Width × Height)',
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 6),
        RadioGroup<String>(
          groupValue: _labelSize.key,
          onChanged: (v) {
            if (v == null) return;
            setState(() => _labelSize = UsbLabelSize.byKey(v));
          },
          child: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              for (final preset in UsbLabelSize.presets)
                InkWell(
                  key: Key('picker_label_size_${preset.key}'),
                  onTap: () => setState(() => _labelSize = preset),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    decoration: BoxDecoration(
                      color: _labelSize.key == preset.key
                          ? const Color(0xFFEDF8EF)
                          : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: _labelSize.key == preset.key
                            ? AppConstants.posGreen
                            : AppConstants.posBorderMedium,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Radio<String>(
                          value: preset.key,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          visualDensity: VisualDensity.compact,
                        ),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              preset.name,
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: AppConstants.posTextDark,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            Text(
                              'W: ${preset.widthMm}mm · H: ${preset.heightMm}mm',
                              style: GoogleFonts.inter(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w600,
                                color: AppConstants.posTextMedium,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildFooter() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_isLabelMode) ...[
            _buildLabelSizePicker(),
            const SizedBox(height: 10),
          ],
          // Only Print / Print Label asks where the job goes.
          if ((widget.mode == BarcodePickerMode.print || _isLabelMode) &&
              widget.printers.length > 1) ...[
            _buildPrinterPicker(),
            const SizedBox(height: 12),
          ] else if (_isLabelMode && widget.printers.length == 1) ...[
            Row(
              children: [
                const Icon(Icons.usb_rounded,
                    size: 15, color: AppConstants.posGreenDark),
                const SizedBox(width: 6),
                Text(
                  'USB Label Printer: ${widget.printers.first.printerName}',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppConstants.posTextMedium,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ],
            ),
            const SizedBox(height: 10),
          ],
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                style: TextButton.styleFrom(
                  foregroundColor: AppConstants.posTextMedium,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                ),
                child: Text('Cancel',
                    style: GoogleFonts.inter(
                        fontSize: 13, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil'])),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                onPressed: _confirm,
                icon: Icon(widget.mode.icon, size: 17),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppConstants.posGreen,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 22, vertical: 15),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                label: Text(
                  widget.mode.confirmLabel,
                  style: GoogleFonts.inter(
                      fontSize: 13, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildPrinterPicker() {
    return Row(
      children: [
        Text(
          'Printer',
          style: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: AppConstants.posTextMedium,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: AppConstants.posBorderMedium),
            ),
            child: DropdownButtonHideUnderline(
              child: DropdownButton<PrinterSettings>(
                value: _printer,
                isDense: true,
                isExpanded: true,
                onChanged: (v) => setState(() {
                  _printer = v;
                  if (_isLabelMode && v != null) {
                    _labelSize = v.resolvedLabelSize;
                  }
                }),
                items: [
                  for (final p in widget.printers)
                    DropdownMenuItem(
                      value: p,
                      child: Text(
                        p.printerName,
                        style: GoogleFonts.inter(
                            fontSize: 12.5, fontWeight: FontWeight.w600).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
