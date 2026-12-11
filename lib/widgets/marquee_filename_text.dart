import 'dart:async';

import 'package:flutter/material.dart';

/// A fixed-size text display that:
/// - Renders normally when the filename fits within the container width.
/// - Smoothly and continuously scrolls (marquee/ticker) horizontally from
///   right to left when the text is too wide to fit, without resizing the
///   container or breaking the popup layout.
///
/// Usage:
/// ```dart
/// SizedBox(
///   width: double.infinity,
///   child: MarqueeFilenameText(
///     text: 'Analytics_Report_2026-09-13_09-15-32.pdf',
///     style: TextStyle(...),
///   ),
/// )
/// ```
class MarqueeFilenameText extends StatefulWidget {
  final String text;
  final TextStyle? style;
  final double scrollSpeed; // pixels per second
  final Duration pauseDuration; // pause at end before restarting

  const MarqueeFilenameText({
    super.key,
    required this.text,
    this.style,
    this.scrollSpeed = 60.0,
    this.pauseDuration = const Duration(seconds: 2),
  });

  @override
  State<MarqueeFilenameText> createState() => _MarqueeFilenameTextState();
}

class _MarqueeFilenameTextState extends State<MarqueeFilenameText>
    with SingleTickerProviderStateMixin {
  final ScrollController _scrollController = ScrollController();
  bool _isScrolling = false;
  Timer? _scrollTimer;

  @override
  void initState() {
    super.initState();
    // Delay to let layout settle before measuring
    WidgetsBinding.instance.addPostFrameCallback((_) => _checkAndStartScroll());
  }

  @override
  void didUpdateWidget(MarqueeFilenameText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      _stopScroll();
      WidgetsBinding.instance.addPostFrameCallback((_) => _checkAndStartScroll());
    }
  }

  void _checkAndStartScroll() {
    if (!mounted) return;
    if (!_scrollController.hasClients) return;

    final maxScroll = _scrollController.position.maxScrollExtent;
    if (maxScroll > 0) {
      _startScrollLoop();
    }
  }

  Timer? _pauseTimer;

  Future<void> _pause(Duration duration) {
    final completer = Completer<void>();
    _pauseTimer?.cancel();
    _pauseTimer = Timer(duration, () {
      if (!completer.isCompleted) completer.complete();
    });
    return completer.future;
  }

  void _startScrollLoop() {
    if (!mounted || _isScrolling) return;
    _isScrolling = true;
    _animateScroll();
  }

  Future<void> _animateScroll() async {
    while (_isScrolling && mounted) {
      if (!_scrollController.hasClients) break;

      final maxScroll = _scrollController.position.maxScrollExtent;
      if (maxScroll <= 0) break;

      // Scroll to the end
      final duration = Duration(
        milliseconds: (maxScroll / widget.scrollSpeed * 1000).round(),
      );

      await _scrollController.animateTo(
        maxScroll,
        duration: duration,
        curve: Curves.linear,
      );

      if (!mounted || !_isScrolling) break;

      // Pause at the end
      await _pause(widget.pauseDuration);

      if (!mounted || !_isScrolling) break;

      // Jump back to start instantly
      _scrollController.jumpTo(0);

      // Pause at start
      await _pause(const Duration(milliseconds: 500));
    }
  }

  void _stopScroll() {
    _isScrolling = false;
    _scrollTimer?.cancel();
    _pauseTimer?.cancel();
  }

  @override
  void dispose() {
    _isScrolling = false;
    _scrollTimer?.cancel();
    _pauseTimer?.cancel();
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = widget.style ??
        const TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: Color(0xFF064E3B),
        );

    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: SingleChildScrollView(
        controller: _scrollController,
        scrollDirection: Axis.horizontal,
        physics: const NeverScrollableScrollPhysics(),
        child: Text(
          widget.text,
          style: effectiveStyle,
          softWrap: false,
          maxLines: 1,
        ),
      ),
    );
  }
}
