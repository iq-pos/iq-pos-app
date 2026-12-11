import 'dart:io';

import 'package:flutter/material.dart';
import 'package:pdfx/pdfx.dart';

/// Dedicated in-app PDF Viewer screen for IQPOS Reports.
class PdfViewerScreen extends StatefulWidget {
  final String filePath;
  final String title;
  final VoidCallback? onBackToPos;
  final VoidCallback? onSendEmail;

  const PdfViewerScreen({
    super.key,
    required this.filePath,
    required this.title,
    this.onBackToPos,
    this.onSendEmail,
  });

  @override
  State<PdfViewerScreen> createState() => _PdfViewerScreenState();
}

class _PdfViewerScreenState extends State<PdfViewerScreen> {
  PdfControllerPinch? _pinchController;
  PdfController? _standardController;
  bool _isLoading = true;
  bool _hasError = false;
  String _errorMessage = '';
  int _pageCount = 0;
  int _currentPage = 1;

  bool get _isMobile => Platform.isAndroid || Platform.isIOS;

  @override
  void initState() {
    super.initState();
    _initPdf();
  }

  void _initPdf() {
    final file = File(widget.filePath);
    if (!file.existsSync()) {
      setState(() {
        _isLoading = false;
        _hasError = true;
        _errorMessage = 'The report file could not be found on disk.';
      });
      return;
    }

    try {
      if (_isMobile) {
        _pinchController = PdfControllerPinch(
          document: PdfDocument.openFile(widget.filePath),
        );
      } else {
        _standardController = PdfController(
          document: PdfDocument.openFile(widget.filePath),
        );
      }
    } catch (e) {
      setState(() {
        _isLoading = false;
        _hasError = true;
        _errorMessage = 'Could not initialize PDF viewer: $e';
      });
    }
  }

  @override
  void dispose() {
    _pinchController?.dispose();
    _standardController?.dispose();
    super.dispose();
  }

  void _goToPage(int page) {
    if (_isMobile) {
      _pinchController?.animateToPage(
        pageNumber: page,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    } else {
      _standardController?.animateToPage(
        page,
        duration: const Duration(milliseconds: 250),
        curve: Curves.easeOut,
      );
    }
  }

  void _handleBackToPos() {
    if (widget.onBackToPos != null) {
      widget.onBackToPos!();
    } else {
      // Pop all the way to root / main POS screen
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F172A), // Sleek dark canvas for reading
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(60),
        child: Container(
          decoration: const BoxDecoration(
            color: Color(0xFF1E293B),
            border: Border(bottom: BorderSide(color: Color(0xFF334155), width: 1)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SafeArea(
            bottom: false,
            child: Row(
              children: [
                // ── Top-Left: Back to POS Option ──
                ElevatedButton.icon(
                  onPressed: _handleBackToPos,
                  icon: const Icon(Icons.storefront_outlined, size: 16),
                  label: const Text(
                    'Back to POS',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF10B981), // Emerald green
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
                const SizedBox(width: 10),

                // ── Back to Reports Folder ──
                IconButton(
                  tooltip: 'Back to Reports Folder',
                  icon: const Icon(Icons.arrow_back_rounded, color: Color(0xFF94A3B8)),
                  onPressed: () => Navigator.of(context).pop(),
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFF334155),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                ),
                const SizedBox(width: 16),

                // ── Title / File Name ──
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        widget.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                      const Text(
                        'IQPOS Report Viewer',
                        style: TextStyle(
                          fontSize: 11,
                          color: Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                ),

                // ── Page Indicator & Navigation ──
                if (!_hasError && _pageCount > 0) ...[
                  IconButton(
                    icon: const Icon(Icons.chevron_left_rounded, color: Colors.white),
                    tooltip: 'Previous Page',
                    onPressed: _currentPage > 1
                        ? () => _goToPage(_currentPage - 1)
                        : null,
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF334155),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      'Page $_currentPage of $_pageCount',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.chevron_right_rounded, color: Colors.white),
                    tooltip: 'Next Page',
                    onPressed: _currentPage < _pageCount
                        ? () => _goToPage(_currentPage + 1)
                        : null,
                  ),
                ],
                // ── Send Email Button (when enabled) ──
                if (widget.onSendEmail != null) ...[
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: widget.onSendEmail,
                    icon: const Icon(Icons.send_rounded, size: 14),
                    label: const Text(
                      'Send Email',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF10B981),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
      body: _buildBody(),
    );
  }

  Widget _buildBody() {
    if (_hasError) {
      return Center(
        child: Container(
          margin: const EdgeInsets.all(32),
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFFEF4444).withValues(alpha: 0.3)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline_rounded, color: Color(0xFFEF4444), size: 48),
              const SizedBox(height: 16),
              const Text(
                'Unable to Display PDF',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                _errorMessage,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 13,
                  color: Color(0xFF94A3B8),
                ),
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.folder_open_rounded, size: 16),
                    label: const Text('Back to Reports'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: const BorderSide(color: Color(0xFF475569)),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    onPressed: _handleBackToPos,
                    icon: const Icon(Icons.storefront_rounded, size: 16),
                    label: const Text('Back to POS'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF10B981),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    if ((_isMobile && _pinchController == null) || (!_isMobile && _standardController == null)) {
      return const Center(
        child: CircularProgressIndicator(color: Color(0xFF10B981)),
      );
    }

    return Stack(
      children: [
        if (_isMobile)
          PdfViewPinch(
            controller: _pinchController!,
            scrollDirection: Axis.vertical,
            onDocumentLoaded: (document) {
              if (mounted) {
                setState(() {
                  _pageCount = document.pagesCount;
                  _isLoading = false;
                });
              }
            },
            onDocumentError: (error) {
              if (mounted) {
                setState(() {
                  _hasError = true;
                  _errorMessage = error.toString();
                  _isLoading = false;
                });
              }
            },
            onPageChanged: (page) {
              if (mounted) {
                setState(() {
                  _currentPage = page;
                });
              }
            },
          )
        else
          PdfView(
            controller: _standardController!,
            scrollDirection: Axis.vertical,
            onDocumentLoaded: (document) {
              if (mounted) {
                setState(() {
                  _pageCount = document.pagesCount;
                  _isLoading = false;
                });
              }
            },
            onDocumentError: (error) {
              if (mounted) {
                setState(() {
                  _hasError = true;
                  _errorMessage = error.toString();
                  _isLoading = false;
                });
              }
            },
            onPageChanged: (page) {
              if (mounted) {
                setState(() {
                  _currentPage = page;
                });
              }
            },
          ),
        if (_isLoading)
          const Center(
            child: CircularProgressIndicator(color: Color(0xFF10B981)),
          ),
      ],
    );
  }
}
