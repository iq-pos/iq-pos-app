import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/product_variation_model.dart';
import '../services/variation_service.dart';

/// Embedded section inside the POS Inventory Product Drawer for managing
/// multi-attribute variations (Size × Colour), generating combination SKUs &
/// barcodes, and editing per-variation price, stock, and status.
class InventoryVariationSection extends StatefulWidget {
  final int? productId;
  final bool hasVariations;
  final List<int> selectedAttrIds;
  final Map<int, Set<int>> selectedOptionsByAttr;
  final List<ProductVariationModel> variations;
  final double defaultPrice;
  final bool defaultTrackStock;
  final int defaultStock;
  final void Function(
    bool hasVariations,
    List<int> attrIds,
    Map<int, Set<int>> optionsByAttr,
    List<ProductVariationModel> variations,
  ) onChanged;

  const InventoryVariationSection({
    super.key,
    this.productId,
    required this.hasVariations,
    required this.selectedAttrIds,
    required this.selectedOptionsByAttr,
    required this.variations,
    required this.defaultPrice,
    required this.defaultTrackStock,
    required this.defaultStock,
    required this.onChanged,
  });

  @override
  State<InventoryVariationSection> createState() =>
      _InventoryVariationSectionState();
}

class _InventoryVariationSectionState extends State<InventoryVariationSection> {
  List<VariationAttributeModel> _catalogAttrs = const [];
  bool _loadingAttrs = false;
  bool _busyAction = false;
  String? _errorMsg;

  final TextEditingController _newAttrCtrl = TextEditingController();
  final TextEditingController _newAttrOptsCtrl = TextEditingController();
  final Map<int, TextEditingController> _newOptCtrls = {};

  @override
  void initState() {
    super.initState();
    if (widget.hasVariations) {
      _loadAttributes();
    }
  }

  @override
  void didUpdateWidget(covariant InventoryVariationSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.hasVariations && !oldWidget.hasVariations && _catalogAttrs.isEmpty) {
      _loadAttributes();
    }
  }

  @override
  void dispose() {
    _newAttrCtrl.dispose();
    _newAttrOptsCtrl.dispose();
    for (final c in _newOptCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _loadAttributes() async {
    setState(() {
      _loadingAttrs = true;
      _errorMsg = null;
    });
    try {
      final attrs = await VariationService.instance.getAttributes();
      if (!mounted) return;
      setState(() {
        _catalogAttrs = attrs;
        _loadingAttrs = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingAttrs = false;
        _errorMsg = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  void _emit(
    bool hasVar,
    List<int> attrIds,
    Map<int, Set<int>> optsMap,
    List<ProductVariationModel> vars,
  ) {
    widget.onChanged(hasVar, attrIds, optsMap, vars);
  }

  void _rebuildMatrix({
    List<int>? attrIdsOverride,
    Map<int, Set<int>>? optsOverride,
  }) {
    final attrIds = attrIdsOverride ?? List<int>.from(widget.selectedAttrIds);
    final optsMap = optsOverride ??
        {
          for (final e in widget.selectedOptionsByAttr.entries)
            e.key: Set<int>.from(e.value),
        };
    final attrMap = {for (final a in _catalogAttrs) a.id: a};

    final buckets = <List<VariationOptionModel>>[];
    for (final aId in attrIds) {
      final attr = attrMap[aId];
      if (attr == null) continue;
      final picked = optsMap[aId] ?? const <int>{};
      final matchedOpts = attr.options
          .where((o) => picked.contains(o.optionId))
          .toList(growable: false);
      if (matchedOpts.isNotEmpty) {
        buckets.add(matchedOpts);
      }
    }

    if (buckets.isEmpty) {
      _emit(widget.hasVariations, attrIds, optsMap, const []);
      return;
    }

    List<List<VariationOptionModel>> combos = [[]];
    for (final bucket in buckets) {
      final next = <List<VariationOptionModel>>[];
      for (final prefix in combos) {
        for (final opt in bucket) {
          next.add([...prefix, opt]);
        }
      }
      combos = next;
    }

    final byKey = <String, ProductVariationModel>{
      for (final v in widget.variations)
        (v.variationKey.isNotEmpty
                ? v.variationKey
                : ProductVariationModel.buildKey(v.options)):
            v,
    };

    var built = <ProductVariationModel>[];
    for (var i = 0; i < combos.length; i++) {
      final opts = combos[i];
      final key = ProductVariationModel.buildKey(opts);
      final label = opts.map((o) => o.optionName).join(' - ');
      final existing = byKey[key];
      if (existing != null) {
        built.add(
          existing.copyWith(
            variationKey: key,
            combinationLabel: label,
            options: opts,
          ),
        );
      } else {
        built.add(
          ProductVariationModel(
            id: 0,
            productId: widget.productId ?? 0,
            variationKey: key,
            combinationLabel: label,
            sku: '',
            barcode: null,
            price: widget.defaultPrice,
            trackStock: widget.defaultTrackStock,
            stock: widget.defaultTrackStock ? widget.defaultStock : 0,
            stockStatus: 'InStock',
            status: 'Active',
            isDefault: i == 0 && byKey.isEmpty,
            options: opts,
          ),
        );
      }
    }
    if (built.isNotEmpty && !built.any((v) => v.isDefault)) {
      built[0] = built[0].copyWith(isDefault: true);
    }

    _emit(widget.hasVariations, attrIds, optsMap, built);
  }

  Future<void> _createAttribute(String name, List<String> opts) async {
    if (name.trim().isEmpty || _busyAction) return;
    setState(() {
      _busyAction = true;
      _errorMsg = null;
    });
    try {
      final created = await VariationService.instance.createAttribute(
        name: name.trim(),
        options: opts,
      );
      await _loadAttributes();
      if (!mounted) return;
      final nextAttrIds = List<int>.from(widget.selectedAttrIds);
      if (!nextAttrIds.contains(created.id)) nextAttrIds.add(created.id);
      final nextOpts = {
        for (final e in widget.selectedOptionsByAttr.entries)
          e.key: Set<int>.from(e.value),
      };
      nextOpts[created.id] = created.options.map((o) => o.optionId).toSet();
      _newAttrCtrl.clear();
      _newAttrOptsCtrl.clear();
      _rebuildMatrix(attrIdsOverride: nextAttrIds, optsOverride: nextOpts);
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMsg = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _addOptionToAttr(int attrId) async {
    final ctrl = _newOptCtrls[attrId];
    final val = ctrl?.text.trim() ?? '';
    if (val.isEmpty || _busyAction) return;
    setState(() {
      _busyAction = true;
      _errorMsg = null;
    });
    try {
      final opt = await VariationService.instance.createOption(
        attributeId: attrId,
        name: val,
      );
      ctrl?.clear();
      await _loadAttributes();
      if (!mounted) return;
      final nextOpts = {
        for (final e in widget.selectedOptionsByAttr.entries)
          e.key: Set<int>.from(e.value),
      };
      nextOpts.putIfAbsent(attrId, () => <int>{}).add(opt.optionId);
      _rebuildMatrix(optsOverride: nextOpts);
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMsg = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  Future<void> _autoGenerateCodes() async {
    if (widget.variations.isEmpty || _busyAction) return;
    setState(() {
      _busyAction = true;
      _errorMsg = null;
    });
    try {
      final codes = await VariationService.instance.generateCodes(
        productId: widget.productId,
        combinations: widget.variations,
      );
      if (!mounted) return;
      final byKey = <String, Map<String, dynamic>>{
        for (final c in codes)
          if (c['variation_key'] != null) c['variation_key'].toString(): c,
      };
      final nextVars = <ProductVariationModel>[];
      for (var i = 0; i < widget.variations.length; i++) {
        final v = widget.variations[i];
        final match = byKey[v.variationKey] ?? (i < codes.length ? codes[i] : null);
        if (match == null) {
          nextVars.add(v);
        } else {
          final nextSku =
              v.sku.trim().isEmpty ? (match['sku']?.toString() ?? '') : v.sku;
          final nextBarcode = (v.barcode ?? '').trim().isEmpty
              ? match['barcode']?.toString()
              : v.barcode;
          nextVars.add(v.copyWith(sku: nextSku, barcode: nextBarcode));
        }
      }
      _emit(
        widget.hasVariations,
        widget.selectedAttrIds,
        widget.selectedOptionsByAttr,
        nextVars,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _errorMsg = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _busyAction = false);
    }
  }

  void _updateRow(int index, ProductVariationModel updated) {
    final next = List<ProductVariationModel>.from(widget.variations);
    next[index] = updated;
    _emit(
      widget.hasVariations,
      widget.selectedAttrIds,
      widget.selectedOptionsByAttr,
      next,
    );
  }

  static const Color _accentViolet = Color(0xFF7C3AED);
  static const Color _accentVioletSoft = Color(0xFFEDE9FE);
  static const Color _accentVioletBorder = Color(0xFFC4B5FD);
  static const Color _textPrimary = Color(0xFF111827);
  static const Color _textSecondary = Color(0xFF6B7280);
  static const Color _borderNeutral = Color(0xFFE5E7EB);
  static const Color _borderInput = Color(0xFFD1D5DB);

  ThemeData _buildLightTheme(BuildContext context) {
    final base = ThemeData.light(useMaterial3: true);
    final inputBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(8),
      borderSide: const BorderSide(color: _borderInput),
    );
    return base.copyWith(
      brightness: Brightness.light,
      canvasColor: Colors.white,
      colorScheme: const ColorScheme.light(
        primary: _accentViolet,
        onPrimary: Colors.white,
        secondary: _accentViolet,
        onSecondary: Colors.white,
        surface: Colors.white,
        onSurface: _textPrimary,
        outline: _borderInput,
        outlineVariant: _borderNeutral,
        error: Color(0xFFDC2626),
      ),
      textTheme: GoogleFonts.interTextTheme(base.textTheme).apply(
        bodyColor: _textPrimary,
        displayColor: _textPrimary,
      ),
      inputDecorationTheme: InputDecorationTheme(
        isDense: true,
        filled: true,
        fillColor: Colors.white,
        contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
        hintStyle: GoogleFonts.inter(fontSize: 12, color: const Color(0xFF9CA3AF)).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        labelStyle: GoogleFonts.inter(
          fontSize: 12,
          fontWeight: FontWeight.w500,
          color: _textSecondary,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        floatingLabelStyle: GoogleFonts.inter(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: _accentViolet,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        border: inputBorder,
        enabledBorder: inputBorder,
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: _accentViolet, width: 1.4),
        ),
        disabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: const BorderSide(color: _borderNeutral),
        ),
      ),
      chipTheme: base.chipTheme.copyWith(
        backgroundColor: Colors.white,
        selectedColor: _accentVioletSoft,
        disabledColor: const Color(0xFFF3F4F6),
        surfaceTintColor: Colors.transparent,
        shadowColor: Colors.transparent,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        labelStyle: GoogleFonts.inter(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: const Color(0xFF374151),
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        secondaryLabelStyle: GoogleFonts.inter(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: const Color(0xFF5B21B6),
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        checkmarkColor: const Color(0xFF6D28D9),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(8),
          side: const BorderSide(color: _borderInput),
        ),
        side: const BorderSide(color: _borderInput),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          backgroundColor: Colors.white,
          foregroundColor: const Color(0xFF374151),
          side: const BorderSide(color: _borderInput),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
          textStyle: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: _accentViolet,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
          textStyle: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w700,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          elevation: 0,
          backgroundColor: _accentViolet,
          foregroundColor: Colors.white,
          disabledBackgroundColor: const Color(0xFFE5E7EB),
          disabledForegroundColor: const Color(0xFF9CA3AF),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(8),
          ),
          textStyle: GoogleFonts.inter(
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ),
      checkboxTheme: CheckboxThemeData(
        side: const BorderSide(color: Color(0xFF9CA3AF), width: 1.4),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return _accentViolet;
          return Colors.white;
        }),
        checkColor: WidgetStateProperty.all(Colors.white),
      ),
      radioTheme: RadioThemeData(
        fillColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return _accentViolet;
          return const Color(0xFF9CA3AF);
        }),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return Colors.white;
          return const Color(0xFF9CA3AF);
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return _accentViolet;
          return const Color(0xFFE5E7EB);
        }),
        trackOutlineColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return _accentViolet;
          return _borderInput;
        }),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: _buildLightTheme(context),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: widget.hasVariations
              ? const Color(0xFFFAF9FF)
              : const Color(0xFFF9FAFB),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: widget.hasVariations ? _accentVioletBorder : _borderNeutral,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: widget.hasVariations
                        ? _accentVioletSoft
                        : const Color(0xFFF3F4F6),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: widget.hasVariations
                          ? _accentVioletBorder
                          : _borderNeutral,
                    ),
                  ),
                  child: Icon(
                    Icons.style_rounded,
                    size: 18,
                    color: widget.hasVariations
                        ? _accentViolet
                        : _textSecondary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Product Variations (Size × Colour)',
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                          color: _textPrimary,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                      const SizedBox(height: 1),
                      Text(
                        widget.hasVariations
                            ? '${widget.variations.length} combination(s) configured'
                            : 'Enable to add combinations with unique SKUs & barcodes',
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          color: _textSecondary,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                ),
                Switch(
                  value: widget.hasVariations,
                  onChanged: (val) {
                    _emit(
                      val,
                      widget.selectedAttrIds,
                      widget.selectedOptionsByAttr,
                      widget.variations,
                    );
                  },
                ),
              ],
            ),
            if (widget.hasVariations) ...[
              const SizedBox(height: 14),
              const Divider(height: 1, color: _borderNeutral),
              const SizedBox(height: 14),
              if (_errorMsg != null)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFFECACA)),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.error_outline_rounded,
                        size: 16,
                        color: Colors.red.shade700,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _errorMsg!,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: Colors.red.shade700,
                            fontWeight: FontWeight.w600,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                    ],
                  ),
                ),
              if (_loadingAttrs)
                const Padding(
                  padding: EdgeInsets.only(bottom: 12),
                  child: ClipRRect(
                    borderRadius: BorderRadius.all(Radius.circular(4)),
                    child: LinearProgressIndicator(
                      minHeight: 3,
                      backgroundColor: _accentVioletSoft,
                      color: _accentViolet,
                    ),
                  ),
                ),
              Text(
                'Attributes',
                style: GoogleFonts.inter(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: _textSecondary,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ..._catalogAttrs.map((a) {
                    final active = widget.selectedAttrIds.contains(a.id);
                    return FilterChip(
                      selected: active,
                      label: Text(a.name),
                      backgroundColor: Colors.white,
                      selectedColor: _accentVioletSoft,
                      checkmarkColor: const Color(0xFF6D28D9),
                      side: BorderSide(
                        color: active ? _accentVioletBorder : _borderInput,
                      ),
                      labelStyle: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: active
                            ? const Color(0xFF5B21B6)
                            : const Color(0xFF374151),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      onSelected: (sel) {
                        final nextIds = List<int>.from(widget.selectedAttrIds);
                        final nextOpts = {
                          for (final e in widget.selectedOptionsByAttr.entries)
                            e.key: Set<int>.from(e.value),
                        };
                        if (sel) {
                          if (!nextIds.contains(a.id)) nextIds.add(a.id);
                          nextOpts.putIfAbsent(a.id, () => <int>{});
                        } else {
                          nextIds.remove(a.id);
                          nextOpts.remove(a.id);
                        }
                        _rebuildMatrix(
                          attrIdsOverride: nextIds,
                          optsOverride: nextOpts,
                        );
                      },
                    );
                  }),
                  ActionChip(
                    avatar: const Icon(
                      Icons.bolt_rounded,
                      size: 15,
                      color: _accentViolet,
                    ),
                    label: const Text('+ Preset Size'),
                    backgroundColor: Colors.white,
                    side: const BorderSide(color: _accentVioletBorder),
                    labelStyle: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF5B21B6),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    onPressed: _busyAction
                        ? null
                        : () =>
                            _createAttribute('Size', ['Small', 'Medium', 'Large']),
                  ),
                  ActionChip(
                    avatar: const Icon(
                      Icons.palette_outlined,
                      size: 15,
                      color: _accentViolet,
                    ),
                    label: const Text('+ Preset Colour'),
                    backgroundColor: Colors.white,
                    side: const BorderSide(color: _accentVioletBorder),
                    labelStyle: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: const Color(0xFF5B21B6),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    onPressed: _busyAction
                        ? null
                        : () =>
                            _createAttribute('Colour', ['Black', 'Blue', 'Red']),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _borderNeutral),
                ),
                child: Row(
                  children: [
                    Expanded(
                      flex: 2,
                      child: TextField(
                        controller: _newAttrCtrl,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          color: _textPrimary,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        decoration: const InputDecoration(
                          isDense: true,
                          filled: true,
                          fillColor: Color(0xFFF9FAFB),
                          hintText: 'Custom attribute (e.g. Style)',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 3,
                      child: TextField(
                        controller: _newAttrOptsCtrl,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          color: _textPrimary,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        decoration: const InputDecoration(
                          isDense: true,
                          filled: true,
                          fillColor: Color(0xFFF9FAFB),
                          hintText: 'Options comma-separated',
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    SizedBox(
                      height: 38,
                      child: OutlinedButton(
                        onPressed: _busyAction
                            ? null
                            : () {
                                final opts = _newAttrOptsCtrl.text
                                    .split(',')
                                    .map((s) => s.trim())
                                    .where((s) => s.isNotEmpty)
                                    .toList();
                                _createAttribute(_newAttrCtrl.text, opts);
                              },
                        style: OutlinedButton.styleFrom(
                          foregroundColor: _accentViolet,
                          side: const BorderSide(color: _accentVioletBorder),
                          backgroundColor: const Color(0xFFFAF9FF),
                        ),
                        child: const Text('Add Attr'),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              for (final aId in widget.selectedAttrIds)
                Builder(
                  builder: (_) {
                    final attr =
                        _catalogAttrs.where((a) => a.id == aId).firstOrNull;
                    if (attr == null) return const SizedBox.shrink();
                    final picked =
                        widget.selectedOptionsByAttr[aId] ?? const <int>{};
                    final optCtrl = _newOptCtrls.putIfAbsent(
                      aId,
                      () => TextEditingController(),
                    );
                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: _borderNeutral),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                attr.name,
                                style: GoogleFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: _textPrimary,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: picked.isNotEmpty
                                      ? _accentVioletSoft
                                      : const Color(0xFFF3F4F6),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  '${picked.length} selected',
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: picked.isNotEmpty
                                        ? const Color(0xFF5B21B6)
                                        : _textSecondary,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              ...attr.options.map((opt) {
                                final isSel = picked.contains(opt.optionId);
                                return FilterChip(
                                  selected: isSel,
                                  label: Text(opt.optionName),
                                  backgroundColor: const Color(0xFFF9FAFB),
                                  selectedColor: _accentViolet,
                                  side: BorderSide(
                                    color: isSel ? _accentViolet : _borderInput,
                                  ),
                                  labelStyle: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: isSel ? Colors.white : _textPrimary,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  checkmarkColor: Colors.white,
                                  onSelected: (sel) {
                                    final nextOpts = {
                                      for (final e
                                          in widget.selectedOptionsByAttr.entries)
                                        e.key: Set<int>.from(e.value),
                                    };
                                    final set =
                                        nextOpts.putIfAbsent(aId, () => <int>{});
                                    if (sel) {
                                      set.add(opt.optionId);
                                    } else {
                                      set.remove(opt.optionId);
                                    }
                                    _rebuildMatrix(optsOverride: nextOpts);
                                  },
                                );
                              }),
                              SizedBox(
                                width: 120,
                                height: 34,
                                child: TextField(
                                  controller: optCtrl,
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    color: _textPrimary,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                  decoration: const InputDecoration(
                                    isDense: true,
                                    filled: true,
                                    fillColor: Color(0xFFF9FAFB),
                                    hintText: '+ option',
                                    contentPadding: EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                  ),
                                ),
                              ),
                              TextButton.icon(
                                onPressed: _busyAction
                                    ? null
                                    : () => _addOptionToAttr(aId),
                                icon: const Icon(Icons.add_rounded, size: 15),
                                label: const Text('Add'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              const SizedBox(height: 4),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _rebuildMatrix(),
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Rebuild Matrix'),
                  ),
                  ElevatedButton.icon(
                    onPressed: widget.variations.isEmpty || _busyAction
                        ? null
                        : _autoGenerateCodes,
                    icon: const Icon(Icons.qr_code_2_rounded, size: 16),
                    label: const Text('Auto-Generate SKUs & Barcodes'),
                  ),
                ],
              ),
              if (widget.variations.isNotEmpty) ...[
                const SizedBox(height: 12),
                for (var i = 0; i < widget.variations.length; i++)
                  _buildVariationRow(i, widget.variations[i]),
              ],
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildVariationRow(int index, ProductVariationModel v) {
    final isActive = v.status == 'Active';
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: v.isDefault ? const Color(0xFF8B5CF6) : _borderNeutral,
          width: v.isDefault ? 1.4 : 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 28,
                height: 28,
                child: Radio<bool>(
                  value: true,
                  groupValue: v.isDefault ? true : null,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onChanged: (_) {
                    final next = [
                      for (var i = 0; i < widget.variations.length; i++)
                        widget.variations[i].copyWith(isDefault: i == index),
                    ];
                    _emit(
                      widget.hasVariations,
                      widget.selectedAttrIds,
                      widget.selectedOptionsByAttr,
                      next,
                    );
                  },
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      v.combinationLabel,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: _textPrimary,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    if (v.isDefault)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: _accentVioletSoft,
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          'Default',
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: const Color(0xFF5B21B6),
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                height: 30,
                decoration: BoxDecoration(
                  color: isActive
                      ? AppConstants.posGreenLight
                      : const Color(0xFFF3F4F6),
                  borderRadius: BorderRadius.circular(7),
                  border: Border.all(
                    color: isActive
                        ? AppConstants.posGreenBorder
                        : _borderInput,
                  ),
                ),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: v.status,
                    dropdownColor: Colors.white,
                    iconEnabledColor: isActive
                        ? AppConstants.posGreenDark
                        : _textSecondary,
                    style: GoogleFonts.inter(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: isActive
                          ? AppConstants.posGreenDark
                          : _textSecondary,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    items: const [
                      DropdownMenuItem(value: 'Active', child: Text('Active')),
                      DropdownMenuItem(
                        value: 'Inactive',
                        child: Text('Inactive'),
                      ),
                    ],
                    onChanged: (val) {
                      if (val != null) _updateRow(index, v.copyWith(status: val));
                    },
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                tooltip: 'Remove variation',
                visualDensity: VisualDensity.compact,
                icon: const Icon(
                  Icons.delete_outline_rounded,
                  size: 18,
                  color: Color(0xFFDC2626),
                ),
                onPressed: () {
                  final next =
                      List<ProductVariationModel>.from(widget.variations)
                        ..removeAt(index);
                  if (next.isNotEmpty && !next.any((e) => e.isDefault)) {
                    next[0] = next[0].copyWith(isDefault: true);
                  }
                  _emit(
                    widget.hasVariations,
                    widget.selectedAttrIds,
                    widget.selectedOptionsByAttr,
                    next,
                  );
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  key: ValueKey('v_sku_${v.variationKey}_${v.sku}'),
                  initialValue: v.sku,
                  style: GoogleFonts.inter(fontSize: 12.5, color: _textPrimary).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'SKU *',
                    filled: true,
                    fillColor: Color(0xFFF9FAFB),
                  ),
                  onChanged: (val) => _updateRow(index, v.copyWith(sku: val)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  key: ValueKey('v_bc_${v.variationKey}_${v.barcode ?? ''}'),
                  initialValue: v.barcode ?? '',
                  style: GoogleFonts.inter(fontSize: 12.5, color: _textPrimary).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Barcode',
                    filled: true,
                    fillColor: Color(0xFFF9FAFB),
                  ),
                  onChanged: (val) => _updateRow(
                    index,
                    ProductVariationModel(
                      id: v.id,
                      productId: v.productId,
                      variationKey: v.variationKey,
                      combinationLabel: v.combinationLabel,
                      sku: v.sku,
                      barcode: val.trim().isEmpty ? null : val.trim(),
                      price: v.price,
                      trackStock: v.trackStock,
                      stock: v.stock,
                      stockStatus: v.stockStatus,
                      status: v.status,
                      isDefault: v.isDefault,
                      options: v.options,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SizedBox(
                width: 96,
                child: TextFormField(
                  key: ValueKey('v_price_${v.variationKey}'),
                  initialValue: v.price.toString(),
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  style: GoogleFonts.inter(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: _textPrimary,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Price *',
                    filled: true,
                    fillColor: Color(0xFFF9FAFB),
                  ),
                  onChanged: (val) {
                    final p = double.tryParse(val.trim());
                    if (p != null) _updateRow(index, v.copyWith(price: p));
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              SizedBox(
                width: 26,
                height: 26,
                child: Checkbox(
                  value: v.trackStock,
                  visualDensity: VisualDensity.compact,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  onChanged: (checked) {
                    _updateRow(
                      index,
                      v.copyWith(
                        trackStock: checked ?? false,
                        stock: (checked ?? false) ? (v.stock ?? 0) : 0,
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(width: 6),
              Text(
                'Track Stock',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                  color: _textPrimary,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const SizedBox(width: 14),
              if (v.trackStock)
                SizedBox(
                  width: 96,
                  child: TextFormField(
                    key: ValueKey('v_stock_${v.variationKey}'),
                    initialValue: '${v.stock ?? 0}',
                    keyboardType: TextInputType.number,
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: _textPrimary,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Qty',
                      filled: true,
                      fillColor: Color(0xFFF9FAFB),
                    ),
                    onChanged: (val) {
                      final st = int.tryParse(val.trim());
                      if (st != null && st >= 0) {
                        _updateRow(
                          index,
                          v.copyWith(
                            stock: st,
                            stockStatus: st <= 0 ? 'OutOfStock' : 'InStock',
                          ),
                        );
                      }
                    },
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
