import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';

/// One selectable option.
class AppDropdownItem<T> {
  final T value;
  final String label;

  /// Optional trailing note — a count, a hint, a unit.
  final String? trailing;

  const AppDropdownItem({
    required this.value,
    required this.label,
    this.trailing,
  });
}

/// The POS's single dropdown control: a green-bordered popup anchored under the
/// field, optionally with a search box.
///
/// Replaces Material's [DropdownButtonFormField], which renders an opaque grey
/// menu that ignores the app's palette and offers no way to type-to-filter a
/// long list. Every select in the app routes through this so they cannot drift
/// apart again.
///
/// The list shows [maxVisibleItems] rows and scrolls beyond that, with a slim
/// green scrollbar — a category list of twenty must not become a popup that
/// covers the form behind it.
class AppDropdown<T> extends StatefulWidget {
  final T? value;
  final List<AppDropdownItem<T>> items;
  final ValueChanged<T> onChanged;

  /// Shown when nothing is selected.
  final String hint;

  /// Adds a filter box at the top of the popup. Worth it for categories;
  /// pointless for a two-option status field.
  final bool searchable;

  final String searchHint;

  /// Leading icon on the closed field.
  final IconData? icon;

  /// Fixed width. Null lets the field fill its parent.
  final double? width;

  /// Closed trigger field height. Defaults to 46.
  final double height;

  /// Rows visible before the list starts scrolling.
  final int maxVisibleItems;

  /// Message shown when a search matches nothing.
  final String emptyText;

  final bool enabled;

  /// Optional callback to connect on-screen custom keyboard instead of native keyboard.
  final void Function(TextEditingController searchController, String searchLabel)? onSearchInputTap;

  const AppDropdown({
    super.key,
    required this.value,
    required this.items,
    required this.onChanged,
    required this.hint,
    this.searchable = false,
    this.searchHint = 'Search…',
    this.icon,
    this.width,
    this.height = 46,
    this.maxVisibleItems = 5,
    this.emptyText = 'No matches',
    this.enabled = true,
    this.onSearchInputTap,
  });

  @override
  State<AppDropdown<T>> createState() => _AppDropdownState<T>();
}

class _AppDropdownState<T> extends State<AppDropdown<T>> {
  final LayerLink _link = LayerLink();
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final ScrollController _scrollCtrl = ScrollController();

  OverlayEntry? _entry;
  bool get _isOpen => _entry != null;

  /// Row height and paddings live here because the popup's height is computed
  /// from them — a value that drifts would make the "five rows" cutoff wrong.
  static const double _rowHeight = 44;
  static const double _listPadding = 6;
  static const double _searchBoxHeight = 52;

  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(_onSearchCtrlChanged);
  }

  void _onSearchCtrlChanged() {
    if (_entry != null) {
      _entry?.markNeedsBuild();
    }
  }

  @override
  void dispose() {
    _removeOverlay();
    _searchCtrl.removeListener(_onSearchCtrlChanged);
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  AppDropdownItem<T>? get _selected {
    for (final item in widget.items) {
      if (item.value == widget.value) return item;
    }
    return null;
  }

  List<AppDropdownItem<T>> get _filtered {
    final query = _searchCtrl.text.trim().toLowerCase();
    if (!widget.searchable || query.isEmpty) return widget.items;
    return widget.items
        .where((i) => i.label.toLowerCase().contains(query))
        .toList();
  }

  // ── Open / close ──────────────────────────────────

  void _toggle() {
    if (!widget.enabled) return;
    _isOpen ? _close() : _open();
  }

  void _open() {
    _searchCtrl.clear();

    final overlay = Overlay.of(context);
    final box = context.findRenderObject() as RenderBox?;
    final fieldWidth = box?.size.width ?? widget.width ?? 240;

    _entry = OverlayEntry(
      builder: (overlayContext) => _buildOverlay(overlayContext, fieldWidth),
    );
    overlay.insert(_entry!);
    setState(() {});

    if (widget.searchable) {
      if (widget.onSearchInputTap != null) {
        widget.onSearchInputTap!(
          _searchCtrl,
          widget.searchHint.isNotEmpty ? widget.searchHint : 'Search',
        );
      } else {
        // Typing should filter immediately, without a second tap into the box.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _searchFocus.requestFocus();
        });
      }
    }

    // Jump straight to the current choice so a long list does not open at the
    // top with the selected row somewhere out of sight.
    WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToSelected());
  }

  void _scrollToSelected() {
    if (!_scrollCtrl.hasClients) return;
    final index = _filtered.indexWhere((i) => i.value == widget.value);
    if (index < widget.maxVisibleItems) return;

    final target = (index - widget.maxVisibleItems ~/ 2) * _rowHeight;
    _scrollCtrl.jumpTo(target.clamp(0, _scrollCtrl.position.maxScrollExtent));
  }

  void _close() {
    _removeOverlay();
    if (mounted) setState(() {});
  }

  void _removeOverlay() {
    _entry?.remove();
    _entry = null;
  }

  void _select(AppDropdownItem<T> item) {
    _close();
    widget.onChanged(item.value);
  }

  /// Height the popup needs: the search box plus at most [maxVisibleItems]
  /// rows. Anything beyond that scrolls.
  double get _popupHeight {
    final rows = _filtered.isEmpty ? 1 : _filtered.length;
    final visible = rows.clamp(1, widget.maxVisibleItems);
    return visible * _rowHeight +
        _listPadding * 2 +
        (widget.searchable ? _searchBoxHeight : 0);
  }

  // ── Overlay ───────────────────────────────────────

  Widget _buildOverlay(BuildContext overlayContext, double fieldWidth) {
    final media = MediaQuery.of(overlayContext);
    final box = context.findRenderObject() as RenderBox?;
    final fieldTop = box?.localToGlobal(Offset.zero).dy ?? 0;
    final fieldHeight = box?.size.height ?? 44;

    // Flip above the field when there is not enough room below — otherwise the
    // popup would be clipped by the bottom of the window.
    final spaceBelow = media.size.height - (fieldTop + fieldHeight) - 16;
    final openUpwards = spaceBelow < _popupHeight && fieldTop > _popupHeight;

    return Stack(
      children: [
        // Full-screen catcher so a tap anywhere else dismisses the popup.
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: _close,
          ),
        ),
        Positioned(
          width: widget.width ?? fieldWidth,
          child: CompositedTransformFollower(
            link: _link,
            showWhenUnlinked: false,
            targetAnchor:
                openUpwards ? Alignment.topLeft : Alignment.bottomLeft,
            followerAnchor:
                openUpwards ? Alignment.bottomLeft : Alignment.topLeft,
            offset: Offset(0, openUpwards ? -6 : 6),
            child: _buildPopup(),
          ),
        ),
      ],
    );
  }

  Widget _buildPopup() {
    final items = _filtered;

    return Material(
      color: Colors.transparent,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _close,
        },
        child: Focus(
          child: Container(
            decoration: BoxDecoration(
              color: AppConstants.posSurface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: AppConstants.posGreen, width: 1.5),
              boxShadow: [
                BoxShadow(
                  color: AppConstants.posGreen.withValues(alpha: 0.18),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10.5),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.searchable) _buildSearchBox(),
                  Flexible(
                    child: items.isEmpty
                        ? _buildEmpty()
                        : _buildList(items),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSearchBox() {
    return Container(
      height: _searchBoxHeight,
      padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
      decoration: const BoxDecoration(
        color: AppConstants.posGreenLight,
        border: Border(
          bottom: BorderSide(color: AppConstants.posGreenBorder),
        ),
      ),
      child: TextField(
        controller: _searchCtrl,
        focusNode: _searchFocus,
        keyboardType: widget.onSearchInputTap != null
            ? TextInputType.none
            : TextInputType.text,
        showCursor: true,
        onTap: () {
          if (widget.onSearchInputTap != null) {
            widget.onSearchInputTap!(
              _searchCtrl,
              widget.searchHint.isNotEmpty ? widget.searchHint : 'Search',
            );
          }
        },
        // The overlay is built outside this widget's element, so it does not
        // rebuild from setState — the entry has to be marked dirty by hand.
        onChanged: (_) => _entry?.markNeedsBuild(),
        style: GoogleFonts.inter(
            fontSize: 13, color: AppConstants.posTextDark).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        decoration: InputDecoration(
          isDense: true,
          hintText: widget.searchHint,
          hintStyle: GoogleFonts.inter(
              fontSize: 13, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          prefixIcon: const Icon(Icons.search_rounded,
              size: 17, color: AppConstants.posGreenDark),
          prefixIconConstraints:
              const BoxConstraints(minWidth: 34, minHeight: 34),
          filled: true,
          fillColor: AppConstants.posSurface,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppConstants.posGreenBorder),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: AppConstants.posGreenBorder),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide:
                const BorderSide(color: AppConstants.posGreen, width: 1.4),
          ),
        ),
      ),
    );
  }

  Widget _buildList(List<AppDropdownItem<T>> items) {
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight:
            widget.maxVisibleItems * _rowHeight + _listPadding * 2,
      ),
      child: Theme(
        // A slim green thumb, always visible once the list overflows, so it is
        // obvious there is more below the fifth row.
        data: Theme.of(context).copyWith(
          scrollbarTheme: ScrollbarThemeData(
            thumbVisibility: WidgetStateProperty.all(true),
            thickness: WidgetStateProperty.all(4),
            radius: const Radius.circular(999),
            thumbColor: WidgetStateProperty.all(
                AppConstants.posGreen.withValues(alpha: 0.55)),
            trackColor: WidgetStateProperty.all(
                AppConstants.posGreenLight),
            trackVisibility: WidgetStateProperty.all(true),
          ),
        ),
        child: Scrollbar(
          controller: _scrollCtrl,
          child: ListView.builder(
            controller: _scrollCtrl,
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: _listPadding),
            itemCount: items.length,
            itemBuilder: (_, index) => _buildRow(items[index]),
          ),
        ),
      ),
    );
  }

  Widget _buildRow(AppDropdownItem<T> item) {
    final isSelected = item.value == widget.value;

    return _HoverRow(
      height: _rowHeight,
      isSelected: isSelected,
      onTap: () => _select(item),
      child: Row(
        children: [
          Expanded(
            child: Text(
              item.label,
              style: GoogleFonts.inter(
                fontSize: 13.5,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected
                    ? AppConstants.posGreenDark
                    : AppConstants.posTextDark,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (item.trailing != null) ...[
            const SizedBox(width: 8),
            Text(
              item.trailing!,
              style: GoogleFonts.inter(
                  fontSize: 11.5, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
          if (isSelected) ...[
            const SizedBox(width: 8),
            const Icon(Icons.check_rounded,
                size: 17, color: AppConstants.posGreen),
          ],
        ],
      ),
    );
  }

  Widget _buildEmpty() {
    return SizedBox(
      height: _rowHeight,
      child: Center(
        child: Text(
          widget.emptyText,
          style: GoogleFonts.inter(
              fontSize: 13, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ),
    );
  }

  // ── Closed field ──────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final selected = _selected;
    final enabled = widget.enabled;

    return CompositedTransformTarget(
      link: _link,
      child: SizedBox(
        width: widget.width,
        child: MouseRegion(
          cursor: enabled
              ? SystemMouseCursors.click
              : SystemMouseCursors.forbidden,
          child: GestureDetector(
            onTap: _toggle,
            behavior: HitTestBehavior.opaque,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 120),
              height: widget.height,
              padding: EdgeInsets.symmetric(
                horizontal: widget.height < 40 ? 10 : 13,
              ),
              decoration: BoxDecoration(
                // Light green when open or filled, so a chosen value reads as
                // part of the same family as the popup it came from.
                color: enabled
                    ? (_isOpen
                        ? AppConstants.posGreenLight
                        : AppConstants.posSurface)
                    : const Color(0xFFF3F4F6),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _isOpen
                      ? AppConstants.posGreen
                      : AppConstants.posGreenBorder,
                  width: _isOpen ? 1.5 : 1,
                ),
              ),
              child: Row(
                children: [
                  if (widget.icon != null) ...[
                    Icon(widget.icon,
                        size: 17,
                        color: enabled
                            ? AppConstants.posGreenDark
                            : AppConstants.posTextLight),
                    const SizedBox(width: 9),
                  ],
                  Expanded(
                    child: Text(
                      selected?.label ?? widget.hint,
                      style: GoogleFonts.inter(
                        fontSize: widget.height < 40 ? 12.5 : 13.5,
                        fontWeight: selected == null
                            ? FontWeight.w400
                            : FontWeight.w600,
                        color: !enabled
                            ? AppConstants.posTextLight
                            : selected == null
                                ? AppConstants.posTextLight
                                : AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 6),
                  AnimatedRotation(
                    turns: _isOpen ? 0.5 : 0,
                    duration: const Duration(milliseconds: 160),
                    child: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      size: 21,
                      color: enabled
                          ? AppConstants.posGreenDark
                          : AppConstants.posTextLight,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A popup row that tints on hover.
///
/// Its own widget because the overlay does not rebuild with the parent, so the
/// hover state has to live below the point where [OverlayEntry] rebuilds.
class _HoverRow extends StatefulWidget {
  final double height;
  final bool isSelected;
  final VoidCallback onTap;
  final Widget child;

  const _HoverRow({
    required this.height,
    required this.isSelected,
    required this.onTap,
    required this.child,
  });

  @override
  State<_HoverRow> createState() => _HoverRowState();
}

class _HoverRowState extends State<_HoverRow> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final background = widget.isSelected
        ? AppConstants.posGreenLight
        : _hovered
            ? AppConstants.posGreenLight.withValues(alpha: 0.6)
            : Colors.transparent;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: widget.onTap,
        behavior: HitTestBehavior.opaque,
        child: Container(
          height: widget.height,
          margin: const EdgeInsets.symmetric(horizontal: 6),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(8),
          ),
          alignment: Alignment.centerLeft,
          child: widget.child,
        ),
      ),
    );
  }
}
