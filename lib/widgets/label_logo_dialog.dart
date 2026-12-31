import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../constants/app_constants.dart';
import '../models/printer_settings_model.dart';
import '../services/label_logo_service.dart';
import '../services/printer_service.dart';

/// Shows the independent Add Logo & Text Label popup for an active USB Label
/// Printer (`labelPrinterToggle == false`).
Future<void> showLabelLogoDialog(
  BuildContext context, {
  required PrinterSettings printer,
}) {
  return showDialog<void>(
    context: context,
    builder: (_) => LabelLogoDialog(printer: printer),
  );
}

class LabelLogoDialog extends StatefulWidget {
  final PrinterSettings printer;

  const LabelLogoDialog({super.key, required this.printer});

  @override
  State<LabelLogoDialog> createState() => _LabelLogoDialogState();
}

class _LabelLogoDialogState extends State<LabelLogoDialog> {
  final TextEditingController _textCtrl = TextEditingController();
  final LabelLogoService _logoService = LabelLogoService.instance;

  bool _loading = true;
  bool _isUploading = false;
  bool _isPrinting = false;

  LogoLabelConfig _config = const LogoLabelConfig();
  List<SavedLabelLogo> _savedLogos = const [];
  final Map<String, Uint8List> _logoBytesCache = {};
  String? _statusMessage;
  bool _statusIsError = false;

  @override
  void initState() {
    super.initState();
    _loadInitial();
  }

  @override
  void dispose() {
    _textCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInitial() async {
    final loadedConfig =
        await _logoService.loadConfig(printerId: widget.printer.id);
    final logos = await _logoService.listSavedLogos();

    final cache = <String, Uint8List>{};
    for (final logo in logos) {
      final bytes = await _logoService.readLogoFileBytes(logo.path);
      if (bytes != null && bytes.isNotEmpty) {
        cache[logo.path] = bytes;
      }
    }

    String? resolvedPath = loadedConfig.selectedLogoPath;
    if (resolvedPath == null || !cache.containsKey(resolvedPath)) {
      resolvedPath = logos.isNotEmpty ? logos.first.path : null;
    }

    final effectiveConfig = loadedConfig.copyWith(
      selectedLogoPath: resolvedPath,
      clearSelectedLogo: resolvedPath == null,
    );

    if (!mounted) return;
    _textCtrl.text = effectiveConfig.topText;
    setState(() {
      _config = effectiveConfig;
      _savedLogos = logos;
      _logoBytesCache
        ..clear()
        ..addAll(cache);
      _loading = false;
    });
  }

  Future<void> _persistConfig(LogoLabelConfig next) async {
    setState(() => _config = next);
    await _logoService.saveConfig(next, printerId: widget.printer.id);
  }

  Future<void> _handleUploadLogo() async {
    setState(() {
      _isUploading = true;
      _statusMessage = null;
      _statusIsError = false;
    });

    final result = await _logoService.pickAndAddLogo();
    if (!mounted) return;

    if (result.cancelled) {
      setState(() => _isUploading = false);
      return;
    }

    if (!result.isSuccess) {
      setState(() {
        _isUploading = false;
        _statusMessage = result.error ?? 'Failed to add logo.';
        _statusIsError = true;
      });
      return;
    }

    final added = result.savedLogo!;
    final bytes = await _logoService.readLogoFileBytes(added.path);
    final logos = await _logoService.listSavedLogos();
    final cache = Map<String, Uint8List>.from(_logoBytesCache);
    if (bytes != null && bytes.isNotEmpty) {
      cache[added.path] = bytes;
    }
    for (final logo in logos) {
      if (!cache.containsKey(logo.path)) {
        final b = await _logoService.readLogoFileBytes(logo.path);
        if (b != null && b.isNotEmpty) cache[logo.path] = b;
      }
    }

    final nextConfig = _config.copyWith(selectedLogoPath: added.path);
    await _logoService.saveConfig(nextConfig, printerId: widget.printer.id);
    if (!mounted) return;

    setState(() {
      _isUploading = false;
      _savedLogos = logos;
      _logoBytesCache
        ..clear()
        ..addAll(cache);
      _config = nextConfig;
      _statusMessage = 'Saved "${added.fileName}" to IQ POS/Logo.';
      _statusIsError = false;
    });
  }

  Future<void> _handlePrintLogo() async {
    if (!_config.printLogoEnabled) {
      setState(() {
        _statusMessage = 'Enable Print Logo to print logo and text.';
        _statusIsError = true;
      });
      return;
    }

    final selectedPath = _config.selectedLogoPath;
    final logoBytes =
        selectedPath != null ? _logoBytesCache[selectedPath] : null;
    if (logoBytes == null || logoBytes.isEmpty) {
      setState(() {
        _statusMessage = 'Please select or upload a logo first.';
        _statusIsError = true;
      });
      return;
    }

    setState(() {
      _isPrinting = true;
      _statusMessage = null;
      _statusIsError = false;
    });

    final result = await PrinterService.instance.printLogoAndTextLabel(
      widget.printer.id,
      logoBytes: logoBytes,
      topText: _textCtrl.text,
      alignment: _config.alignment,
      enabled: _config.printLogoEnabled,
    );

    if (!mounted) return;
    setState(() {
      _isPrinting = false;
      _statusMessage = result.success
          ? 'Logo label sent to ${widget.printer.printerName}.'
          : (result.error ?? 'Failed to print logo label.');
      _statusIsError = !result.success;
    });
  }

  @override
  Widget build(BuildContext context) {
    final labelSize = widget.printer.resolvedLabelSize;
    final selectedBytes = _config.selectedLogoPath != null
        ? _logoBytesCache[_config.selectedLogoPath]
        : null;
    final canPrint = !_loading &&
        !_isPrinting &&
        _config.printLogoEnabled &&
        selectedBytes != null &&
        selectedBytes.isNotEmpty;

    return Dialog(
      key: const Key('label_logo_dialog'),
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 520,
          maxHeight: MediaQuery.sizeOf(context).height * 0.88,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 14, 12),
              child: Row(
                children: [
                  Container(
                    width: 38,
                    height: 38,
                    decoration: BoxDecoration(
                      color: const Color(0xFFFEF3C7),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Icon(
                      Icons.add_photo_alternate_outlined,
                      size: 20,
                      color: Color(0xFFB45309),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Logo & Text Label',
                          style: GoogleFonts.inter(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          '${widget.printer.printerName} · ${labelSize.name} (${labelSize.dimensionsLabel})',
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w500,
                            color: AppConstants.posTextMedium,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    color: AppConstants.posTextMedium,
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
            const Divider(height: 1, color: Color(0xFFE2E8F0)),

            // Body
            Flexible(
              child: _loading
                  ? const Padding(
                      padding: EdgeInsets.all(40),
                      child: Center(
                        child: CircularProgressIndicator(
                          color: AppConstants.posGreen,
                        ),
                      ),
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 1. Optional Top Text Field
                          Text(
                            'Header Text (Optional)',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            key: const Key('label_logo_text_input'),
                            controller: _textCtrl,
                            maxLength: 80,
                            decoration: InputDecoration(
                              hintText: 'Enter optional text to print at top',
                              counterText: '',
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              filled: true,
                              fillColor: const Color(0xFFF8FAFC),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(
                                  color: AppConstants.posBorderMedium,
                                ),
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(
                                  color: AppConstants.posBorderMedium,
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(
                                  color: AppConstants.posGreen,
                                  width: 1.5,
                                ),
                              ),
                            ),
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            onChanged: (val) => _persistConfig(
                              _config.copyWith(topText: val),
                            ),
                          ),
                          const SizedBox(height: 12),

                          // 2. Text Alignment Options (Left / Center / Right)
                          Text(
                            'Text Alignment',
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: AppConstants.posTextDark,
                            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              for (var i = 0;
                                  i < LogoTextAlignment.values.length;
                                  i++) ...[
                                if (i > 0) const SizedBox(width: 8),
                                Expanded(
                                  child: _alignmentButton(
                                    LogoTextAlignment.values[i],
                                  ),
                                ),
                              ],
                            ],
                          ),
                          const SizedBox(height: 14),

                          // 3. Print Logo Toggle + Add Logo Upload Action
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF8FAFC),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: AppConstants.posBorderMedium,
                              ),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'Print Logo',
                                        style: GoogleFonts.inter(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w700,
                                          color: AppConstants.posTextDark,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                      Text(
                                        _config.printLogoEnabled
                                            ? 'Prints top text & centered logo'
                                            : 'Disabled — logo & text will not print',
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          color: AppConstants.posTextMedium,
                                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                      ),
                                    ],
                                  ),
                                ),
                                Switch(
                                  key: const Key('label_logo_print_toggle'),
                                  value: _config.printLogoEnabled,
                                  activeThumbColor: Colors.white,
                                  activeTrackColor: AppConstants.posGreen,
                                  onChanged: (val) => _persistConfig(
                                    _config.copyWith(printLogoEnabled: val),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),

                          // 4. Saved Logos Header + Add Logo Button
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'Saved Logos (IQ POS/Logo)',
                                  style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w700,
                                    color: AppConstants.posTextDark,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                              ElevatedButton.icon(
                                key: const Key('label_logo_upload_button'),
                                onPressed:
                                    _isUploading ? null : _handleUploadLogo,
                                icon: _isUploading
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2,
                                          color: Colors.white,
                                        ),
                                      )
                                    : const Icon(Icons.upload_rounded, size: 16),
                                label: Text(
                                  _isUploading ? 'Adding...' : 'Add Logo',
                                  style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: AppConstants.posGreen,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),

                          // 5. 3 × 3 Grid of Previously Saved Logos
                          _buildSavedLogosGrid(),
                          const SizedBox(height: 14),

                          // 6. Live Label Preview
                          _buildLabelPreview(labelSize, selectedBytes),

                          if (_statusMessage != null) ...[
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: _statusIsError
                                    ? const Color(0xFFFEF2F2)
                                    : AppConstants.posGreenLight,
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                  color: _statusIsError
                                      ? AppConstants.posRed
                                      : AppConstants.posGreen,
                                ),
                              ),
                              child: Text(
                                _statusMessage!,
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: _statusIsError
                                      ? AppConstants.posRed
                                      : AppConstants.posGreenDark,
                                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
            ),

            // Footer Actions
            const Divider(height: 1, color: Color(0xFFE2E8F0)),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    key: const Key('label_logo_close_button'),
                    onPressed: () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppConstants.posTextDark,
                      side: const BorderSide(
                        color: AppConstants.posBorderMedium,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                    child: const Text('Close'),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton.icon(
                    key: const Key('label_logo_print_button'),
                    onPressed: canPrint ? _handlePrintLogo : null,
                    icon: _isPrinting
                        ? const SizedBox(
                            width: 15,
                            height: 15,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(Icons.print_outlined, size: 17),
                    label: Text(
                      _isPrinting ? 'Printing...' : 'Print Logo',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppConstants.posGreen,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor: const Color(0xFFE2E8F0),
                      disabledForegroundColor: AppConstants.posTextLight,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(9),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _alignmentButton(LogoTextAlignment option) {
    final selected = _config.alignment == option;
    final keyName = switch (option) {
      LogoTextAlignment.left => 'label_logo_align_left',
      LogoTextAlignment.center => 'label_logo_align_center',
      LogoTextAlignment.right => 'label_logo_align_right',
    };
    final icon = switch (option) {
      LogoTextAlignment.left => Icons.format_align_left_rounded,
      LogoTextAlignment.center => Icons.format_align_center_rounded,
      LogoTextAlignment.right => Icons.format_align_right_rounded,
    };

    return InkWell(
      key: Key(keyName),
      onTap: () => _persistConfig(_config.copyWith(alignment: option)),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? AppConstants.posGreenLight : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected
                ? AppConstants.posGreen
                : AppConstants.posBorderMedium,
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 16,
              color: selected
                  ? AppConstants.posGreenDark
                  : AppConstants.posTextMedium,
            ),
            const SizedBox(width: 5),
            Text(
              option.label,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: selected
                    ? AppConstants.posGreenDark
                    : AppConstants.posTextMedium,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSavedLogosGrid() {
    if (_savedLogos.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: AppConstants.posBorderMedium),
        ),
        child: Column(
          children: [
            const Icon(
              Icons.image_search_outlined,
              size: 28,
              color: AppConstants.posTextLight,
            ),
            const SizedBox(height: 6),
            Text(
              'No saved logos yet. Click "Add Logo" to upload an image.',
              textAlign: TextAlign.center,
              style: GoogleFonts.inter(
                fontSize: 12,
                color: AppConstants.posTextMedium,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ],
        ),
      );
    }

    final rows = ((_savedLogos.length + 2) ~/ 3).clamp(1, 3);
    final gridHeight = rows == 1 ? 118.0 : (rows == 2 ? 236.0 : 340.0);

    return SizedBox(
      height: gridHeight,
      child: GridView.builder(
        key: const Key('label_logo_grid'),
        itemCount: _savedLogos.length,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 3,
          crossAxisSpacing: 10,
          mainAxisSpacing: 10,
          childAspectRatio: 1.05,
        ),
        itemBuilder: (context, index) {
          final logo = _savedLogos[index];
          final bytes = _logoBytesCache[logo.path];
          final selected = _config.selectedLogoPath == logo.path;

          return InkWell(
            key: Key('label_logo_item_$index'),
            onTap: () => _persistConfig(
              _config.copyWith(selectedLogoPath: logo.path),
            ),
            borderRadius: BorderRadius.circular(10),
            child: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: selected ? const Color(0xFFF0FDF4) : Colors.white,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: selected
                      ? AppConstants.posGreen
                      : AppConstants.posBorderMedium,
                  width: selected ? 2.0 : 1.0,
                ),
              ),
              child: Stack(
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: bytes != null && bytes.isNotEmpty
                            ? Center(
                                child: Image.memory(
                                  bytes,
                                  fit: BoxFit.contain,
                                  gaplessPlayback: true,
                                  errorBuilder: (_, _, _) => const Icon(
                                    Icons.broken_image_outlined,
                                    color: AppConstants.posTextLight,
                                  ),
                                ),
                              )
                            : const Center(
                                child: Icon(
                                  Icons.image_outlined,
                                  color: AppConstants.posTextLight,
                                ),
                              ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        logo.fileName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: GoogleFonts.inter(
                          fontSize: 10,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected
                              ? AppConstants.posGreenDark
                              : AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ],
                  ),
                  if (selected)
                    const Positioned(
                      top: 0,
                      right: 0,
                      child: Icon(
                        Icons.check_circle_rounded,
                        size: 18,
                        color: AppConstants.posGreen,
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildLabelPreview(UsbLabelSize labelSize, Uint8List? selectedBytes) {
    final textAlign = switch (_config.alignment) {
      LogoTextAlignment.left => TextAlign.left,
      LogoTextAlignment.center => TextAlign.center,
      LogoTextAlignment.right => TextAlign.right,
    };
    final topText = _textCtrl.text.trim();

    return Container(
      key: const Key('label_logo_preview_box'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppConstants.posBorderMedium),
      ),
      child: Column(
        children: [
          Text(
            'Label Preview (${labelSize.widthMm} × ${labelSize.heightMm} mm)',
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppConstants.posTextMedium,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 8),
          Opacity(
            opacity: _config.printLogoEnabled ? 1.0 : 0.45,
            child: Container(
              width: 200,
              height: (200 * (labelSize.heightMm / labelSize.widthMm))
                  .clamp(90.0, 145.0),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: const Color(0xFFCBD5E1)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (topText.isNotEmpty) ...[
                    Text(
                      topText,
                      textAlign: textAlign,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 4),
                  ],
                  Expanded(
                    child: selectedBytes != null && selectedBytes.isNotEmpty
                        ? Center(
                            child: Image.memory(
                              selectedBytes,
                              fit: BoxFit.contain,
                              gaplessPlayback: true,
                              errorBuilder: (_, _, _) => const Icon(
                                Icons.broken_image_outlined,
                                size: 24,
                                color: AppConstants.posTextLight,
                              ),
                            ),
                          )
                        : Center(
                            child: Text(
                              'Select or upload a logo',
                              style: GoogleFonts.inter(
                                fontSize: 10.5,
                                color: AppConstants.posTextLight,
                              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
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
}
