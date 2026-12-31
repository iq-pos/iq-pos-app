import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Compact, elegant Date Range Picker Popup Modal.
///
/// Lifted out of the Analytics dashboard so Sales History can present the same
/// calendar. Two different range pickers in one app is how "start date" comes
/// to mean subtly different things on two screens.
class CompactDateRangePickerPopup extends StatefulWidget {
  final DateTime initialStartDate;
  final DateTime initialEndDate;
  final bool singleDateOnly;

  const CompactDateRangePickerPopup({
    super.key,
    required this.initialStartDate,
    required this.initialEndDate,
    this.singleDateOnly = false,
  });

  @override
  State<CompactDateRangePickerPopup> createState() => _CompactDateRangePickerPopupState();
}

class _CompactDateRangePickerPopupState extends State<CompactDateRangePickerPopup> {
  late DateTime _tempStart;
  late DateTime _tempEnd;
  late DateTime _displayedMonth;

  bool _isSelectingStart = true;
  String _activePreset = '';

  @override
  void initState() {
    super.initState();
    _tempStart = DateTime(widget.initialStartDate.year, widget.initialStartDate.month, widget.initialStartDate.day);
    _tempEnd = DateTime(widget.initialEndDate.year, widget.initialEndDate.month, widget.initialEndDate.day);
    _displayedMonth = DateTime(_tempEnd.year, _tempEnd.month, 1);
  }

  void _applyQuickPreset(String presetLabel, int daysBack) {
    final today = DateTime.now();
    final endDate = DateTime(today.year, today.month, today.day);
    final startDate = endDate.subtract(Duration(days: daysBack - 1));

    setState(() {
      _activePreset = presetLabel;
      _tempStart = startDate;
      _tempEnd = endDate;
      _displayedMonth = DateTime(endDate.year, endDate.month, 1);
      _isSelectingStart = true;
    });
  }

  void _applyThisMonth() {
    final today = DateTime.now();
    final startDate = DateTime(today.year, today.month, 1);
    final endDate = DateTime(today.year, today.month, today.day);

    setState(() {
      _activePreset = 'This Month';
      _tempStart = startDate;
      _tempEnd = endDate;
      _displayedMonth = DateTime(endDate.year, endDate.month, 1);
      _isSelectingStart = true;
    });
  }

  void _onDateTapped(DateTime date) {
    setState(() {
      _activePreset = '';
      if (widget.singleDateOnly) {
        _tempStart = date;
        _tempEnd = date;
        _isSelectingStart = true;
        return;
      }
      if (_isSelectingStart || date.isBefore(_tempStart)) {
        _tempStart = date;
        _tempEnd = date;
        _isSelectingStart = false;
      } else {
        _tempEnd = date;
        _isSelectingStart = true;
      }
    });
  }

  void _applySingleOffset(String presetLabel, int daysAgo) {
    final now = DateTime.now();
    final target = DateTime(now.year, now.month, now.day)
        .subtract(Duration(days: daysAgo));
    setState(() {
      _activePreset = presetLabel;
      _tempStart = target;
      _tempEnd = target;
      _displayedMonth = DateTime(target.year, target.month, 1);
      _isSelectingStart = true;
    });
  }

  void _prevMonth() {
    setState(() {
      _displayedMonth = DateTime(_displayedMonth.year, _displayedMonth.month - 1, 1);
    });
  }

  void _nextMonth() {
    setState(() {
      _displayedMonth = DateTime(_displayedMonth.year, _displayedMonth.month + 1, 1);
    });
  }

  String _formatDateShort(DateTime dt) {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
  }

  @override
  Widget build(BuildContext context) {
    const monthNames = [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December'
    ];

    final monthTitle = '${monthNames[_displayedMonth.month - 1]} ${_displayedMonth.year}';

    // Calendar grid math
    final daysInMonth = DateTime(_displayedMonth.year, _displayedMonth.month + 1, 0).day;
    final firstWeekday = DateTime(_displayedMonth.year, _displayedMonth.month, 1).weekday % 7; // 0 for Sunday

    return Container(
      width: 440,
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 24,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: const Color(0xFFECFDF5),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.date_range_rounded, color: Color(0xFF10B981), size: 18),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        widget.singleDateOnly ? 'Select Date' : 'Select Date Range',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: const Color(0xFF0F172A),
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              IconButton(
                onPressed: () => Navigator.pop(context, null),
                icon: const Icon(Icons.close_rounded, size: 20, color: Color(0xFF64748B)),
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFFF1F5F9),
                  padding: const EdgeInsets.all(6),
                  minimumSize: const Size(32, 32),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Quick Preset Pills
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: widget.singleDateOnly
                ? Row(
                    children: [
                      _presetPill('Today', () => _applySingleOffset('Today', 0)),
                      const SizedBox(width: 8),
                      _presetPill('Yesterday', () => _applySingleOffset('Yesterday', 1)),
                    ],
                  )
                : Row(
                    children: [
                      _presetPill('7 Days', () => _applyQuickPreset('7 Days', 7)),
                      const SizedBox(width: 8),
                      _presetPill('14 Days', () => _applyQuickPreset('14 Days', 14)),
                      const SizedBox(width: 8),
                      _presetPill('30 Days', () => _applyQuickPreset('30 Days', 30)),
                      const SizedBox(width: 8),
                      _presetPill('This Month', _applyThisMonth),
                      const SizedBox(width: 8),
                      _presetPill('3 Months', () => _applyQuickPreset('3 Months', 90)),
                      const SizedBox(width: 8),
                      _presetPill('6 Months', () => _applyQuickPreset('6 Months', 180)),
                      const SizedBox(width: 8),
                      _presetPill('1 Year', () => _applyQuickPreset('1 Year', 365)),
                    ],
                  ),
          ),
          const SizedBox(height: 18),
          // Month Navigator (â—€ July 2026 â–¶)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                onPressed: _prevMonth,
                icon: const Icon(Icons.chevron_left_rounded, size: 22, color: Color(0xFF0F172A)),
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFFF1F5F9),
                  padding: const EdgeInsets.all(6),
                  minimumSize: const Size(32, 32),
                ),
              ),
              Text(
                monthTitle,
                style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: const Color(0xFF0F172A),
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              IconButton(
                onPressed: _nextMonth,
                icon: const Icon(Icons.chevron_right_rounded, size: 22, color: Color(0xFF0F172A)),
                style: IconButton.styleFrom(
                  backgroundColor: const Color(0xFFF1F5F9),
                  padding: const EdgeInsets.all(6),
                  minimumSize: const Size(32, 32),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Days Header (Sun Mon Tue...)
          Row(
            children: ['S', 'M', 'T', 'W', 'T', 'F', 'S'].map((day) {
              return Expanded(
                child: Center(
                  child: Text(
                    day,
                    style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFF94A3B8),
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              );
            }).toList(),
          ),
          const SizedBox(height: 8),
          // Calendar Grid
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 7,
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
              childAspectRatio: 1.1,
            ),
            itemCount: firstWeekday + daysInMonth,
            itemBuilder: (context, index) {
              if (index < firstWeekday) {
                return const SizedBox();
              }
              final dayNum = index - firstWeekday + 1;
              final cellDate = DateTime(_displayedMonth.year, _displayedMonth.month, dayNum);

              final isStart = cellDate.year == _tempStart.year &&
                  cellDate.month == _tempStart.month &&
                  cellDate.day == _tempStart.day;

              final isEnd = cellDate.year == _tempEnd.year &&
                  cellDate.month == _tempEnd.month &&
                  cellDate.day == _tempEnd.day;

              final inRange = cellDate.isAfter(_tempStart) && cellDate.isBefore(_tempEnd);

              Color bgColor = Colors.transparent;
              Color textColor = const Color(0xFF1E293B);
              FontWeight fontWeight = FontWeight.w500;

              if (isStart || isEnd) {
                bgColor = const Color(0xFF10B981);
                textColor = Colors.white;
                fontWeight = FontWeight.w700;
              } else if (inRange) {
                bgColor = const Color(0xFFECFDF5);
                textColor = const Color(0xFF059669);
                fontWeight = FontWeight.w600;
              }

              return InkWell(
                onTap: () => _onDateTapped(cellDate),
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  decoration: BoxDecoration(
                    color: bgColor,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Center(
                    child: Text(
                      '$dayNum',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: fontWeight,
                        color: textColor,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 18),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 14),
          // Selection Summary & Actions
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.singleDateOnly ? 'SELECTED DATE' : 'SELECTED RANGE',
                      style: GoogleFonts.inter(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF94A3B8),
                        letterSpacing: 0.5,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.singleDateOnly
                          ? _formatDateShort(_tempStart)
                          : '${_formatDateShort(_tempStart)} - ${_formatDateShort(_tempEnd)}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: const Color(0xFF0F172A),
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, null),
                    child: Text(
                      'Cancel',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        color: const Color(0xFF64748B),
                        fontWeight: FontWeight.w600,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                  const SizedBox(width: 6),
                  ElevatedButton(
                    onPressed: () {
                      Navigator.pop(
                        context,
                        DateTimeRange(start: _tempStart, end: _tempEnd),
                      );
                    },
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFF10B981),
                      foregroundColor: Colors.white,
                      elevation: 0,
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    child: Text(
                      'Apply',
                      style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _presetPill(String label, VoidCallback onTap) {
    final isSelected = _activePreset == label;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFF10B981) : const Color(0xFFF1F5F9),
          borderRadius: BorderRadius.circular(20),
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 11,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
            color: isSelected ? Colors.white : const Color(0xFF475569),
          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
        ),
      ),
    );
  }
}
