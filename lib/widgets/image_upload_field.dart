import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../services/upload_service.dart';
import 'product_image.dart';

/// Product image control: pick a file from the device, upload it, preview it.
///
/// The caller only ever receives the stored URL through [onChanged] — there is
/// no way to type a link, which is deliberate: every image on a product comes
/// from a file the backend has written and named.
class ImageUploadField extends StatefulWidget {
  /// Currently stored image URL, or null when the product has no image.
  final String? imageUrl;

  /// Fires with the new URL after a successful upload, and with null when the
  /// image is removed.
  final ValueChanged<String?> onChanged;

  final String label;

  const ImageUploadField({
    super.key,
    required this.imageUrl,
    required this.onChanged,
    this.label = 'Product Image',
  });

  @override
  State<ImageUploadField> createState() => _ImageUploadFieldState();
}

class _ImageUploadFieldState extends State<ImageUploadField> {
  bool _isUploading = false;
  String? _error;
  String? _pickedName;

  Future<void> _pickImage() async {
    setState(() {
      _isUploading = true;
      _error = null;
    });

    final result = await UploadService.instance.pickAndUploadImage();
    if (!mounted) return;

    setState(() {
      _isUploading = false;
      if (result.cancelled) return;

      if (result.isSuccess) {
        _pickedName = result.originalName;
        _error = null;
      } else {
        _error = result.error;
      }
    });

    if (result.isSuccess) widget.onChanged(result.imageUrl);
  }

  void _removeImage() {
    setState(() {
      _pickedName = null;
      _error = null;
    });
    widget.onChanged(null);
  }

  @override
  Widget build(BuildContext context) {
    final hasImage = widget.imageUrl != null && widget.imageUrl!.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.label,
          style: GoogleFonts.inter(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: AppConstants.posTextDark,
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
        const SizedBox(height: 8),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFFF9FAFB),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppConstants.posBorderMedium),
          ),
          child: Row(
            children: [
              _buildPreview(hasImage),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      hasImage ? (_pickedName ?? 'Image uploaded') : 'No image selected',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppConstants.posTextDark,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      _isUploading
                          ? 'Uploading…'
                          : 'PNG, JPG, WEBP or GIF · up to 5 MB',
                      style: GoogleFonts.inter(fontSize: 11.5, color: AppConstants.posTextLight).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        ElevatedButton.icon(
                          onPressed: _isUploading ? null : _pickImage,
                          icon: _isUploading
                              ? const SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.upload_file_rounded, size: 17),
                          label: Text(
                            hasImage ? 'Replace Image' : 'Choose Image',
                            style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppConstants.posGreen,
                            foregroundColor: Colors.white,
                            disabledBackgroundColor: const Color(0xFFD1D5DB),
                            elevation: 0,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                          ),
                        ),
                        if (hasImage) ...[
                          const SizedBox(width: 8),
                          TextButton.icon(
                            onPressed: _isUploading ? null : _removeImage,
                            icon: const Icon(Icons.delete_outline_rounded, size: 17),
                            label: Text(
                              'Remove',
                              style: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                            ),
                            style: TextButton.styleFrom(
                              foregroundColor: AppConstants.posRed,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.error_outline_rounded, size: 15, color: AppConstants.posRed),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  _error!,
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: AppConstants.posRed,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildPreview(bool hasImage) {
    return Container(
      width: 78,
      height: 78,
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppConstants.posBorderMedium),
      ),
      clipBehavior: Clip.antiAlias,
      child: hasImage
          ? CachedUrlImage(
              imageUrl: widget.imageUrl,
              fit: BoxFit.cover,
              allowNetworkDownload: true,
              fallback: _placeholder(Icons.broken_image_outlined),
            )
          : _placeholder(Icons.image_outlined),
    );
  }

  Widget _placeholder(IconData icon) {
    return Center(child: Icon(icon, size: 26, color: AppConstants.posTextLight));
  }
}
