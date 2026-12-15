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

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFFAFAFA),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: widget.hasVariations
              ? const Color(0xFFC4B5FD)
              : AppConstants.posBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.style_rounded, size: 18, color: Color(0xFF7C3AED)),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Product Variations (Size × Colour)',
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ),
                    ),
                    Text(
                      widget.hasVariations
                          ? '${widget.variations.length} combination(s) configured'
                          : 'Enable to add combinations with unique SKUs & barcodes',
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        color: AppConstants.posTextMedium,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: widget.hasVariations,
                activeThumbColor: const Color(0xFF7C3AED),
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
            const SizedBox(height: 10),
            if (_errorMsg != null)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: const Color(0xFFFEF2F2),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: const Color(0xFFFECACA)),
                ),
                child: Text(
                  _errorMsg!,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    color: Colors.red.shade700,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            if (_loadingAttrs)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 8),
                child: LinearProgressIndicator(minHeight: 2),
              ),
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
                    selectedColor: const Color(0xFFEDE9FE),
                    checkmarkColor: const Color(0xFF6D28D9),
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
                      _rebuildMatrix(attrIdsOverride: nextIds, optsOverride: nextOpts);
                    },
                  );
                }),
                ActionChip(
                  avatar: const Icon(Icons.bolt, size: 15),
                  label: const Text('+ Preset Size'),
                  onPressed: _busyAction
                      ? null
                      : () => _createAttribute('Size', ['Small', 'Medium', 'Large']),
                ),
                ActionChip(
                  avatar: const Icon(Icons.palette_outlined, size: 15),
                  label: const Text('+ Preset Colour'),
                  onPressed: _busyAction
                      ? null
                      : () => _createAttribute('Colour', ['Black', 'Blue', 'Red']),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  flex: 2,
                  child: TextField(
                    controller: _newAttrCtrl,
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: 'Custom attribute (e.g. Style)',
                      border: OutlineInputBorder(),
                    ),
                    style: GoogleFonts.inter(fontSize: 12.5),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _newAttrOptsCtrl,
                    decoration: const InputDecoration(
                      isDense: true,
                      hintText: 'Options comma-separated',
                      border: OutlineInputBorder(),
                    ),
                    style: GoogleFonts.inter(fontSize: 12.5),
                  ),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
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
                  child: const Text('Add Attr'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            for (final aId in widget.selectedAttrIds)
              Builder(
                builder: (_) {
                  final attr = _catalogAttrs.where((a) => a.id == aId).firstOrNull;
                  if (attr == null) return const SizedBox.shrink();
                  final picked = widget.selectedOptionsByAttr[aId] ?? const <int>{};
                  final optCtrl = _newOptCtrls.putIfAbsent(
                    aId,
                    () => TextEditingController(),
                  );
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: AppConstants.posBorder),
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
                              ),
                            ),
                            Text(
                              '${picked.length} selected',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                color: AppConstants.posTextMedium,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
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
                                selectedColor: const Color(0xFF2563EB),
                                labelStyle: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: isSel
                                      ? Colors.white
                                      : AppConstants.posTextDark,
                                ),
                                checkmarkColor: Colors.white,
                                onSelected: (sel) {
                                  final nextOpts = {
                                    for (final e in widget.selectedOptionsByAttr.entries)
                                      e.key: Set<int>.from(e.value),
                                  };
                                  final set = nextOpts.putIfAbsent(aId, () => <int>{});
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
                              width: 110,
                              child: TextField(
                                controller: optCtrl,
                                decoration: const InputDecoration(
                                  isDense: true,
                                  hintText: '+ option',
                                  contentPadding: EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 6,
                                  ),
                                  border: OutlineInputBorder(),
                                ),
                                style: GoogleFonts.inter(fontSize: 12),
                              ),
                            ),
                            TextButton(
                              onPressed:
                                  _busyAction ? null : () => _addOptionToAttr(aId),
                              child: const Text('Add'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  );
                },
              ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: () => _rebuildMatrix(),
                  icon: const Icon(Icons.refresh, size: 16),
                  label: const Text('Rebuild Matrix'),
                ),
                ElevatedButton.icon(
                  onPressed: widget.variations.isEmpty || _busyAction
                      ? null
                      : _autoGenerateCodes,
                  icon: const Icon(Icons.qr_code_2, size: 16),
                  label: const Text('Auto-Generate SKUs & Barcodes'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF7C3AED),
                    foregroundColor: Colors.white,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            for (var i = 0; i < widget.variations.length; i++)
              _buildVariationRow(i, widget.variations[i]),
          ],
        ],
      ),
    );
  }

  Widget _buildVariationRow(int index, ProductVariationModel v) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: v.isDefault ? const Color(0xFF8B5CF6) : AppConstants.posBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Radio<bool>(
                value: true,
                groupValue: v.isDefault ? true : null,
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
              Expanded(
                child: Text(
                  v.combinationLabel,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppConstants.posTextDark,
                  ),
                ),
              ),
              DropdownButton<String>(
                value: v.status,
                underline: const SizedBox.shrink(),
                style: GoogleFonts.inter(fontSize: 12, color: AppConstants.posTextDark),
                items: const [
                  DropdownMenuItem(value: 'Active', child: Text('Active')),
                  DropdownMenuItem(value: 'Inactive', child: Text('Inactive')),
                ],
                onChanged: (val) {
                  if (val != null) _updateRow(index, v.copyWith(status: val));
                },
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red),
                onPressed: () {
                  final next = List<ProductVariationModel>.from(widget.variations)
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
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  key: ValueKey('v_sku_${v.variationKey}_${v.sku}'),
                  initialValue: v.sku,
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'SKU *',
                    border: OutlineInputBorder(),
                  ),
                  style: GoogleFonts.inter(fontSize: 12.5),
                  onChanged: (val) => _updateRow(index, v.copyWith(sku: val)),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: TextFormField(
                  key: ValueKey('v_bc_${v.variationKey}_${v.barcode ?? ''}'),
                  initialValue: v.barcode ?? '',
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Barcode',
                    border: OutlineInputBorder(),
                  ),
                  style: GoogleFonts.inter(fontSize: 12.5),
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
                width: 88,
                child: TextFormField(
                  key: ValueKey('v_price_${v.variationKey}'),
                  initialValue: v.price.toString(),
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Price *',
                    border: OutlineInputBorder(),
                  ),
                  style: GoogleFonts.inter(fontSize: 12.5),
                  onChanged: (val) {
                    final p = double.tryParse(val.trim());
                    if (p != null) _updateRow(index, v.copyWith(price: p));
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              Checkbox(
                value: v.trackStock,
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
              Text('Track Stock', style: GoogleFonts.inter(fontSize: 12)),
              const SizedBox(width: 10),
              if (v.trackStock)
                SizedBox(
                  width: 90,
                  child: TextFormField(
                    key: ValueKey('v_stock_${v.variationKey}'),
                    initialValue: '${v.stock ?? 0}',
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      isDense: true,
                      labelText: 'Qty',
                      border: OutlineInputBorder(),
                    ),
                    style: GoogleFonts.inter(fontSize: 12.5),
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
