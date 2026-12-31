import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../constants/app_constants.dart';
import '../utils/serving_schedule_helper.dart';

/// Touchscreen-friendly Calendar selector popup matching the POS light theme.
class ServingCalendarPopup extends StatefulWidget {
  final String title;
  final String? selectedYmd;
  final String? minYmd;
  final String? maxYmd;
  final String? rangeStartYmd;
  final String? rangeEndYmd;
  final ValueChanged<String?> onDateChanged;
  final VoidCallback onClose;

  const ServingCalendarPopup({
    super.key,
    required this.title,
    this.selectedYmd,
    this.minYmd,
    this.maxYmd,
    this.rangeStartYmd,
    this.rangeEndYmd,
    required this.onDateChanged,
    required this.onClose,
  });

  @override
  State<ServingCalendarPopup> createState() => _ServingCalendarPopupState();
}

class _ServingCalendarPopupState extends State<ServingCalendarPopup> {
  static const List<String> _monthNames = [
    'January',
    'February',
    'March',
    'April',
    'May',
    'June',
    'July',
    'August',
    'September',
    'October',
    'November',
    'December',
  ];

  late DateTime _visibleMonth;
  late String? _currentYmd;

  @override
  void initState() {
    super.initState();
    _currentYmd = ServingScheduleHelper.normalizeDateYmd(widget.selectedYmd);
    final seed = ServingScheduleHelper.parseDateYmd(_currentYmd) ??
        ServingScheduleHelper.parseDateYmd(widget.minYmd) ??
        DateTime.now();
    _visibleMonth = DateTime(seed.year, seed.month, 1);
  }

  @override
  void didUpdateWidget(covariant ServingCalendarPopup oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedYmd != widget.selectedYmd) {
      _currentYmd = ServingScheduleHelper.normalizeDateYmd(widget.selectedYmd);
      final parsed = ServingScheduleHelper.parseDateYmd(_currentYmd);
      if (parsed != null) {
        _visibleMonth = DateTime(parsed.year, parsed.month, 1);
      }
    }
  }

  void _prevMonth() {
    setState(() {
      _visibleMonth = DateTime(_visibleMonth.year, _visibleMonth.month - 1, 1);
    });
  }

  void _nextMonth() {
    setState(() {
      _visibleMonth = DateTime(_visibleMonth.year, _visibleMonth.month + 1, 1);
    });
  }

  bool _isDisabled(String ymd) {
    final min = ServingScheduleHelper.normalizeDateYmd(widget.minYmd);
    final max = ServingScheduleHelper.normalizeDateYmd(widget.maxYmd);
    if (min != null && ymd.compareTo(min) < 0) return true;
    if (max != null && ymd.compareTo(max) > 0) return true;
    return false;
  }

  bool _isInRange(String ymd) {
    final start = ServingScheduleHelper.normalizeDateYmd(widget.rangeStartYmd);
    final end = ServingScheduleHelper.normalizeDateYmd(widget.rangeEndYmd);
    if (start == null || end == null) return false;
    return ymd.compareTo(start) > 0 && ymd.compareTo(end) < 0;
  }

  @override
  Widget build(BuildContext context) {
    final todayYmd = ServingScheduleHelper.normalizeDateYmd(DateTime.now())!;
    final daysInMonth =
        DateUtils.getDaysInMonth(_visibleMonth.year, _visibleMonth.month);
    // DateTime.weekday: 1=Mon .. 7=Sun -> leading blanks 0..6
    final leadingBlanks = _visibleMonth.weekday - 1;
    final totalCells = ((leadingBlanks + daysInMonth + 6) ~/ 7) * 7;

    return _PopupCardShell(
      icon: Icons.calendar_month_rounded,
      eyebrow: 'SERVING CALENDAR',
      title: widget.title,
      onClose: widget.onClose,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Selected date readout chip
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: _currentYmd != null
                  ? AppConstants.posGreenLight
                  : const Color(0xFFF9FAFB),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _currentYmd != null
                    ? AppConstants.posGreen
                    : const Color(0xFFE5E7EB),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.event_available_rounded,
                  size: 18,
                  color: _currentYmd != null
                      ? AppConstants.posGreenDark
                      : AppConstants.posTextMedium,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _currentYmd != null
                        ? 'Selected: ${ServingScheduleHelper.formatDisplayDate(_currentYmd)} ($_currentYmd)'
                        : 'No date selected (tap a date below)',
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: _currentYmd != null
                          ? AppConstants.posGreenDark
                          : AppConstants.posTextMedium,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                if (_currentYmd != null)
                  TextButton(
                    onPressed: () {
                      setState(() => _currentYmd = null);
                      widget.onDateChanged(null);
                    },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: Text(
                      'Clear',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: AppConstants.posRed,
                      ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Month & Year Header
          Row(
            children: [
              _NavIconButton(
                icon: Icons.chevron_left_rounded,
                tooltip: 'Previous Month',
                onTap: _prevMonth,
              ),
              Expanded(
                child: Center(
                  child: Text(
                    '${_monthNames[_visibleMonth.month - 1]} ${_visibleMonth.year}',
                    style: GoogleFonts.inter(
                      fontSize: 15.5,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
              ),
              _NavIconButton(
                icon: Icons.chevron_right_rounded,
                tooltip: 'Next Month',
                onTap: _nextMonth,
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Weekday Headers
          Row(
            children: ServingScheduleHelper.weekdayOrder
                .map(
                  (day) => Expanded(
                    child: Center(
                      child: Text(
                        day,
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: AppConstants.posTextMedium,
                        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                      ),
                    ),
                  ),
                )
                .toList(),
          ),
          const SizedBox(height: 6),

          // Days Grid
          for (int row = 0; row < totalCells ~/ 7; row++)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  for (int col = 0; col < 7; col++)
                    Expanded(
                      child: _buildDayCell(
                        dayNumber: row * 7 + col - leadingBlanks + 1,
                        daysInMonth: daysInMonth,
                        todayYmd: todayYmd,
                      ),
                    ),
                ],
              ),
            ),

          const SizedBox(height: 10),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: _isDisabled(todayYmd)
                    ? null
                    : () {
                        final now = DateTime.now();
                        setState(() {
                          _currentYmd = todayYmd;
                          _visibleMonth = DateTime(now.year, now.month, 1);
                        });
                        widget.onDateChanged(todayYmd);
                      },
                icon: const Icon(Icons.today_rounded, size: 16),
                label: const Text('Today'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppConstants.posTextDark,
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFFD1D5DB)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const Spacer(),
              ElevatedButton.icon(
                onPressed: widget.onClose,
                icon: const Icon(Icons.check_rounded, size: 17),
                label: const Text('Done'),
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
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDayCell({
    required int dayNumber,
    required int daysInMonth,
    required String todayYmd,
  }) {
    if (dayNumber < 1 || dayNumber > daysInMonth) {
      return const SizedBox(height: 38);
    }

    final dt = DateTime(_visibleMonth.year, _visibleMonth.month, dayNumber);
    final ymd = ServingScheduleHelper.normalizeDateYmd(dt)!;
    final disabled = _isDisabled(ymd);
    final selected = _currentYmd == ymd;
    final isToday = todayYmd == ymd;
    final inRange = !selected && _isInRange(ymd);

    Color bg = Colors.white;
    Color fg = AppConstants.posTextDark;
    Color borderColor = const Color(0xFFF3F4F6);

    if (disabled) {
      bg = const Color(0xFFF9FAFB);
      fg = const Color(0xFFCBD5E1);
      borderColor = Colors.transparent;
    } else if (selected) {
      bg = AppConstants.posGreen;
      fg = Colors.white;
      borderColor = AppConstants.posGreenDark;
    } else if (inRange) {
      bg = const Color(0xFFE8F8E7);
      fg = AppConstants.posGreenDark;
      borderColor = AppConstants.posGreenBorder;
    } else if (isToday) {
      bg = AppConstants.posGreenLight;
      fg = AppConstants.posGreenDark;
      borderColor = AppConstants.posGreen;
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: disabled
              ? null
              : () {
                  setState(() => _currentYmd = ymd);
                  widget.onDateChanged(ymd);
                },
          borderRadius: BorderRadius.circular(10),
          child: Container(
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: borderColor,
                width: selected || isToday ? 1.4 : 1.0,
              ),
            ),
            child: Text(
              '$dayNumber',
              style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight:
                    selected || isToday ? FontWeight.w800 : FontWeight.w600,
                color: fg,
              ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
            ),
          ),
        ),
      ),
    );
  }
}

/// Touchscreen-friendly Clock selector popup matching the POS light theme.
class ServingClockPopup extends StatefulWidget {
  final String title;
  final String? selectedTimeHms;
  final ValueChanged<String?> onTimeChanged;
  final VoidCallback onClose;

  const ServingClockPopup({
    super.key,
    required this.title,
    this.selectedTimeHms,
    required this.onTimeChanged,
    required this.onClose,
  });

  @override
  State<ServingClockPopup> createState() => _ServingClockPopupState();
}

class _ServingClockPopupState extends State<ServingClockPopup> {
  late int _hour12;
  late int _minute;
  late bool _isPm;
  late bool _hasSelection;

  @override
  void initState() {
    super.initState();
    _loadFrom(widget.selectedTimeHms);
  }

  @override
  void didUpdateWidget(covariant ServingClockPopup oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedTimeHms != widget.selectedTimeHms) {
      _loadFrom(widget.selectedTimeHms);
    }
  }

  void _loadFrom(String? raw) {
    final norm = ServingScheduleHelper.normalizeTimeHms(raw);
    if (norm == null) {
      _hasSelection = false;
      _hour12 = 9;
      _minute = 0;
      _isPm = false;
      return;
    }
    _hasSelection = true;
    final parts = norm.split(':');
    final h24 = int.parse(parts[0]);
    _minute = int.parse(parts[1]);
    _isPm = h24 >= 12;
    _hour12 = h24 % 12 == 0 ? 12 : h24 % 12;
  }

  String _toHms() {
    var h24 = _hour12 % 12;
    if (_isPm) h24 += 12;
    final hh = h24 < 10 ? '0$h24' : '$h24';
    final mm = _minute < 10 ? '0$_minute' : '$_minute';
    return '$hh:$mm:00';
  }

  void _commitSelection() {
    setState(() => _hasSelection = true);
    widget.onTimeChanged(_toHms());
  }

  static String _p2(int v) => v < 10 ? '0$v' : '$v';

  @override
  Widget build(BuildContext context) {
    final displayText = _hasSelection
        ? '${_p2(_hour12)}:${_p2(_minute)} ${_isPm ? 'PM' : 'AM'}'
        : 'Not set';

    return _PopupCardShell(
      icon: Icons.access_time_filled_rounded,
      eyebrow: 'SERVING CLOCK',
      title: widget.title,
      onClose: widget.onClose,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Digital Readout + AM/PM Switch
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFF9FAFB),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE5E7EB)),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.schedule_rounded,
                  size: 20,
                  color: _hasSelection
                      ? AppConstants.posGreenDark
                      : AppConstants.posTextMedium,
                ),
                const SizedBox(width: 10),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: _hasSelection
                          ? AppConstants.posGreen
                          : const Color(0xFFD1D5DB),
                    ),
                  ),
                  child: Text(
                    displayText,
                    style: GoogleFonts.inter(
                      fontSize: 17,
                      fontWeight: FontWeight.w800,
                      color: AppConstants.posTextDark,
                    ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                  ),
                ),
                const Spacer(),
                _AmPmPill(
                  label: 'AM',
                  selected: !_isPm && _hasSelection,
                  onTap: () {
                    _isPm = false;
                    _commitSelection();
                  },
                ),
                const SizedBox(width: 6),
                _AmPmPill(
                  label: 'PM',
                  selected: _isPm && _hasSelection,
                  onTap: () {
                    _isPm = true;
                    _commitSelection();
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          Text(
            'Hour (1 – 12)',
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
          const SizedBox(height: 6),
          GridView.count(
            crossAxisCount: 6,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 6,
            crossAxisSpacing: 6,
            childAspectRatio: 1.9,
            children: List.generate(12, (index) {
              final hr = index + 1;
              final isSel = _hasSelection && _hour12 == hr;
              return _TimeTileButton(
                label: _p2(hr),
                selected: isSel,
                onTap: () {
                  _hour12 = hr;
                  _commitSelection();
                },
              );
            }),
          ),
          const SizedBox(height: 12),

          Row(
            children: [
              Text(
                'Minute (00 – 59)',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppConstants.posTextDark,
                ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
              ),
              const Spacer(),
              _SmallStepperBtn(
                label: '-1m',
                onTap: () {
                  _minute = (_minute - 1 + 60) % 60;
                  _commitSelection();
                },
              ),
              const SizedBox(width: 6),
              _SmallStepperBtn(
                label: '+1m',
                onTap: () {
                  _minute = (_minute + 1) % 60;
                  _commitSelection();
                },
              ),
            ],
          ),
          const SizedBox(height: 6),
          GridView.count(
            crossAxisCount: 6,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 6,
            crossAxisSpacing: 6,
            childAspectRatio: 1.9,
            children: List.generate(12, (index) {
              final m = index * 5;
              final isSel = _hasSelection && _minute == m;
              return _TimeTileButton(
                label: _p2(m),
                selected: isSel,
                onTap: () {
                  _minute = m;
                  _commitSelection();
                },
              );
            }),
          ),
          const SizedBox(height: 12),

          Row(
            children: [
              OutlinedButton.icon(
                onPressed: () {
                  setState(() => _hasSelection = false);
                  widget.onTimeChanged(null);
                },
                icon: const Icon(Icons.close_rounded, size: 16),
                label: const Text('Clear Time'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppConstants.posRed,
                  backgroundColor: Colors.white,
                  side: const BorderSide(color: Color(0xFFFECACA)),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
              const Spacer(),
              ElevatedButton.icon(
                onPressed: widget.onClose,
                icon: const Icon(Icons.check_rounded, size: 17),
                label: const Text('Done'),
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
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Touchscreen-friendly Serving Days selector popup with weekday checkboxes.
class ServingDaysPopup extends StatefulWidget {
  final String? selectedDaysCsv;
  final ValueChanged<String?> onDaysChanged;
  final VoidCallback onClose;

  const ServingDaysPopup({
    super.key,
    this.selectedDaysCsv,
    required this.onDaysChanged,
    required this.onClose,
  });

  @override
  State<ServingDaysPopup> createState() => _ServingDaysPopupState();
}

class _ServingDaysPopupState extends State<ServingDaysPopup> {
  late Set<String> _selectedDays;

  @override
  void initState() {
    super.initState();
    _selectedDays =
        ServingScheduleHelper.normalizeDaysList(widget.selectedDaysCsv).toSet();
  }

  @override
  void didUpdateWidget(covariant ServingDaysPopup oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedDaysCsv != widget.selectedDaysCsv) {
      _selectedDays = ServingScheduleHelper.normalizeDaysList(
        widget.selectedDaysCsv,
      ).toSet();
    }
  }

  void _emitCurrent() {
    final ordered = ServingScheduleHelper.weekdayOrder
        .where(_selectedDays.contains)
        .toList();
    widget.onDaysChanged(ordered.isEmpty ? null : ordered.join(','));
  }

  void _toggleDay(String day) {
    setState(() {
      if (_selectedDays.contains(day)) {
        _selectedDays.remove(day);
      } else {
        _selectedDays.add(day);
      }
    });
    _emitCurrent();
  }

  void _setPreset(List<String> days) {
    setState(() => _selectedDays = days.toSet());
    _emitCurrent();
  }

  @override
  Widget build(BuildContext context) {
    return _PopupCardShell(
      icon: Icons.view_week_rounded,
      eyebrow: 'WEEKDAY AVAILABILITY',
      title: 'Select Serving Days',
      onClose: widget.onClose,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _PresetChipButton(
                label: 'Select All',
                icon: Icons.done_all_rounded,
                onTap: () => _setPreset(ServingScheduleHelper.weekdayOrder),
              ),
              _PresetChipButton(
                label: 'Weekdays (Mon–Fri)',
                icon: Icons.work_outline_rounded,
                onTap: () =>
                    _setPreset(const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri']),
              ),
              _PresetChipButton(
                label: 'Weekends',
                icon: Icons.weekend_outlined,
                onTap: () => _setPreset(const ['Sat', 'Sun']),
              ),
              _PresetChipButton(
                label: 'Clear',
                icon: Icons.clear_all_rounded,
                isDanger: true,
                onTap: () => _setPreset(const []),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Weekday Checkbox Tiles Grid
          LayoutBuilder(
            builder: (context, constraints) {
              final twoCols = constraints.maxWidth >= 340;
              return Wrap(
                spacing: 10,
                runSpacing: 10,
                children: ServingScheduleHelper.weekdayOrder.map((day) {
                  final full =
                      ServingScheduleHelper.weekdayFullNames[day] ?? day;
                  final checked = _selectedDays.contains(day);
                  final itemWidth = twoCols
                      ? (constraints.maxWidth - 10) / 2
                      : constraints.maxWidth;
                  return SizedBox(
                    width: itemWidth,
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () => _toggleDay(day),
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: checked
                                ? AppConstants.posGreenLight
                                : Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: checked
                                  ? AppConstants.posGreen
                                  : const Color(0xFFD1D5DB),
                              width: checked ? 1.6 : 1.0,
                            ),
                          ),
                          child: Row(
                            children: [
                              Checkbox(
                                value: checked,
                                onChanged: (_) => _toggleDay(day),
                                activeColor: AppConstants.posGreen,
                                checkColor: Colors.white,
                                side: const BorderSide(
                                  color: Color(0xFF9CA3AF),
                                  width: 1.5,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                visualDensity: VisualDensity.compact,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  full,
                                  style: GoogleFonts.inter(
                                    fontSize: 13.5,
                                    fontWeight: checked
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    color: checked
                                        ? AppConstants.posGreenDark
                                        : AppConstants.posTextDark,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: checked
                                      ? AppConstants.posGreen
                                      : const Color(0xFFF3F4F6),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  day,
                                  style: GoogleFonts.inter(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: checked
                                        ? Colors.white
                                        : AppConstants.posTextMedium,
                                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              );
            },
          ),
          const SizedBox(height: 14),

          Row(
            children: [
              Expanded(
                child: Text(
                  _selectedDays.isEmpty
                      ? 'No specific day selected (available every day).'
                      : '${_selectedDays.length} day${_selectedDays.length == 1 ? '' : 's'} selected.',
                  style: GoogleFonts.inter(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _selectedDays.isEmpty
                        ? AppConstants.posTextMedium
                        : AppConstants.posGreenDark,
                  ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                ),
              ),
              ElevatedButton.icon(
                onPressed: widget.onClose,
                icon: const Icon(Icons.check_rounded, size: 17),
                label: const Text('Done'),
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
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PopupCardShell extends StatelessWidget {
  final IconData icon;
  final String eyebrow;
  final String title;
  final VoidCallback onClose;
  final Widget child;

  const _PopupCardShell({
    required this.icon,
    required this.eyebrow,
    required this.title,
    required this.onClose,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFE5E7EB), width: 1.2),
          boxShadow: const [
            BoxShadow(
              color: Color(0x1E000000),
              blurRadius: 22,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: AppConstants.posGreenLight,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(icon, size: 20, color: AppConstants.posGreen),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          eyebrow,
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.w800,
                            color: AppConstants.posGreen,
                            letterSpacing: 0.8,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            color: AppConstants.posTextDark,
                          ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    onPressed: onClose,
                    icon: const Icon(
                      Icons.close_rounded,
                      color: Color(0xFF6B7280),
                    ),
                    tooltip: 'Close',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              const Divider(height: 1, color: Color(0xFFF3F4F6)),
              const SizedBox(height: 14),
              child,
            ],
          ),
        ),
      ),
    );
  }
}

class _NavIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _NavIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onTap,
      tooltip: tooltip,
      icon: Icon(icon, color: AppConstants.posTextDark, size: 22),
      style: IconButton.styleFrom(
        backgroundColor: Colors.white,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: const BorderSide(color: Color(0xFFE5E7EB)),
        ),
      ),
    );
  }
}

class _AmPmPill extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _AmPmPill({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: selected ? AppConstants.posGreen : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? AppConstants.posGreen : const Color(0xFFD1D5DB),
              width: 1.2,
            ),
          ),
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: selected ? Colors.white : AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      ),
    );
  }
}

class _TimeTileButton extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _TimeTileButton({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: Container(
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? AppConstants.posGreen : Colors.white,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? AppConstants.posGreen : const Color(0xFFE5E7EB),
              width: selected ? 1.5 : 1.0,
            ),
          ),
          child: Text(
            label,
            style: GoogleFonts.inter(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: selected ? Colors.white : AppConstants.posTextDark,
            ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
          ),
        ),
      ),
    );
  }
}

class _SmallStepperBtn extends StatelessWidget {
  final String label;
  final VoidCallback onTap;

  const _SmallStepperBtn({required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return OutlinedButton(
      onPressed: onTap,
      style: OutlinedButton.styleFrom(
        backgroundColor: Colors.white,
        foregroundColor: AppConstants.posTextDark,
        side: const BorderSide(color: Color(0xFFD1D5DB)),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      child: Text(
        label,
        style: GoogleFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w700).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
    );
  }
}

class _PresetChipButton extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool isDanger;
  final VoidCallback onTap;

  const _PresetChipButton({
    required this.label,
    required this.icon,
    this.isDanger = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = isDanger ? AppConstants.posRed : AppConstants.posTextDark;
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(
        icon,
        size: 15,
        color: isDanger ? AppConstants.posRed : AppConstants.posGreen,
      ),
      label: Text(
        label,
        style: GoogleFonts.inter(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: fg,
        ).copyWith(fontFamilyFallback: const ['Inter', 'NotoSansTamil']),
      ),
      style: OutlinedButton.styleFrom(
        backgroundColor: Colors.white,
        side: BorderSide(
          color: isDanger ? const Color(0xFFFECACA) : const Color(0xFFD1D5DB),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }
}
