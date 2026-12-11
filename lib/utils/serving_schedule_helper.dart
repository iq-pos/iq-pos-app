import '../models/product_model.dart';

/// Shared normalization, formatting, availability checking, and sequence ordering
/// helpers for optional product serving schedules.
class ServingScheduleHelper {
  ServingScheduleHelper._();

  static const List<String> weekdayOrder = [
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];

  static const Map<String, String> weekdayFullNames = {
    'Mon': 'Monday',
    'Tue': 'Tuesday',
    'Wed': 'Wednesday',
    'Thu': 'Thursday',
    'Fri': 'Friday',
    'Sat': 'Saturday',
    'Sun': 'Sunday',
  };

  static const Map<String, String> _weekdayAliases = {
    'mon': 'Mon',
    'monday': 'Mon',
    '1': 'Mon',
    'tue': 'Tue',
    'tues': 'Tue',
    'tuesday': 'Tue',
    '2': 'Tue',
    'wed': 'Wed',
    'weds': 'Wed',
    'wednesday': 'Wed',
    '3': 'Wed',
    'thu': 'Thu',
    'thur': 'Thu',
    'thurs': 'Thu',
    'thursday': 'Thu',
    '4': 'Thu',
    'fri': 'Fri',
    'friday': 'Fri',
    '5': 'Fri',
    'sat': 'Sat',
    'saturday': 'Sat',
    '6': 'Sat',
    'sun': 'Sun',
    'sunday': 'Sun',
    '7': 'Sun',
    '0': 'Sun',
  };

  static const List<String> _monthShort = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  static String _pad2(int n) => n < 10 ? '0$n' : '$n';

  static String? normalizeDateYmd(dynamic raw) {
    if (raw == null) return null;
    if (raw is DateTime) {
      return '${raw.year}-${_pad2(raw.month)}-${_pad2(raw.day)}';
    }
    final str = raw.toString().trim();
    if (str.isEmpty) return null;

    final m = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})(?:$|T|\s)').firstMatch(str);
    if (m != null) {
      final y = int.tryParse(m.group(1)!);
      final mo = int.tryParse(m.group(2)!);
      final d = int.tryParse(m.group(3)!);
      if (y != null && mo != null && d != null && _isRealDate(y, mo, d)) {
        return '$y-${_pad2(mo)}-${_pad2(d)}';
      }
      return null;
    }

    final dmy = RegExp(r'^(\d{1,2})[/-](\d{1,2})[/-](\d{4})$').firstMatch(str);
    if (dmy != null) {
      final d = int.tryParse(dmy.group(1)!);
      final mo = int.tryParse(dmy.group(2)!);
      final y = int.tryParse(dmy.group(3)!);
      if (y != null && mo != null && d != null && _isRealDate(y, mo, d)) {
        return '$y-${_pad2(mo)}-${_pad2(d)}';
      }
    }
    return null;
  }

  static DateTime? parseDateYmd(String? ymd) {
    final norm = normalizeDateYmd(ymd);
    if (norm == null) return null;
    final parts = norm.split('-');
    return DateTime(
      int.parse(parts[0]),
      int.parse(parts[1]),
      int.parse(parts[2]),
    );
  }

  static bool _isRealDate(int y, int m, int d) {
    if (m < 1 || m > 12 || d < 1 || d > 31) return false;
    final dt = DateTime(y, m, d);
    return dt.year == y && dt.month == m && dt.day == d;
  }

  static String? normalizeTimeHms(dynamic raw) {
    if (raw == null) return null;
    final str = raw.toString().trim();
    if (str.isEmpty) return null;

    final m24 = RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2})(?:\.\d+)?)?$').firstMatch(str);
    if (m24 != null) {
      final hh = int.tryParse(m24.group(1)!);
      final mm = int.tryParse(m24.group(2)!);
      final ss = m24.group(3) != null ? int.tryParse(m24.group(3)!) : 0;
      if (hh == null || mm == null || ss == null) return null;
      if (hh < 0 || hh > 23 || mm < 0 || mm > 59 || ss < 0 || ss > 59) return null;
      return '${_pad2(hh)}:${_pad2(mm)}:${_pad2(ss)}';
    }

    final m12 = RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(AM|PM)$', caseSensitive: false).firstMatch(str);
    if (m12 != null) {
      var hh = int.tryParse(m12.group(1)!);
      final mm = int.tryParse(m12.group(2)!);
      final ss = m12.group(3) != null ? int.tryParse(m12.group(3)!) : 0;
      final period = m12.group(4)!.toUpperCase();
      if (hh == null || mm == null || ss == null) return null;
      if (hh < 1 || hh > 12 || mm < 0 || mm > 59 || ss < 0 || ss > 59) return null;
      if (period == 'AM') {
        if (hh == 12) hh = 0;
      } else if (hh != 12) {
        hh += 12;
      }
      return '${_pad2(hh)}:${_pad2(mm)}:${_pad2(ss)}';
    }

    return null;
  }

  static List<String> normalizeDaysList(dynamic raw) {
    if (raw == null) return const [];
    final Iterable<dynamic> tokens = raw is Iterable
        ? raw
        : raw.toString().split(RegExp(r'[,;|]+'));
    final selected = <String>{};
    for (final t in tokens) {
      final key = t.toString().trim().toLowerCase();
      if (key.isEmpty) continue;
      final mapped = _weekdayAliases[key];
      if (mapped != null) selected.add(mapped);
    }
    if (selected.isEmpty) return const [];
    return weekdayOrder.where(selected.contains).toList(growable: false);
  }

  static String? normalizeDaysCsv(dynamic raw) {
    final list = normalizeDaysList(raw);
    return list.isEmpty ? null : list.join(',');
  }

  static int? normalizeSequence(dynamic raw) {
    if (raw == null) return null;
    if (raw is int) return raw >= 0 ? raw : null;
    if (raw is num) {
      final v = raw.toInt();
      return v >= 0 ? v : null;
    }
    final str = raw.toString().trim();
    if (str.isEmpty) return null;
    final parsed = int.tryParse(str);
    return (parsed != null && parsed >= 0) ? parsed : null;
  }

  static String formatDisplayDate(String? ymd) {
    final dt = parseDateYmd(ymd);
    if (dt == null) return '';
    return '${_pad2(dt.day)} ${_monthShort[dt.month - 1]} ${dt.year}';
  }

  static String formatDisplayTime(String? hms) {
    final norm = normalizeTimeHms(hms);
    if (norm == null) return '';
    final parts = norm.split(':');
    final hh = int.parse(parts[0]);
    final mm = int.parse(parts[1]);
    final ampm = hh >= 12 ? 'PM' : 'AM';
    final h12 = hh % 12 == 0 ? 12 : hh % 12;
    return '${_pad2(h12)}:${_pad2(mm)} $ampm';
  }

  static int? _timeToSeconds(String? hms) {
    final norm = normalizeTimeHms(hms);
    if (norm == null) return null;
    final parts = norm.split(':');
    return int.parse(parts[0]) * 3600 +
        int.parse(parts[1]) * 60 +
        int.parse(parts[2]);
  }

  /// Returns true if [product] satisfies all configured date, weekday, and time
  /// constraints at [now] (or when no schedule restrictions are set).
  static bool isProductAvailableAt(ProductModel product, [DateTime? now]) {
    return isScheduleAvailableAt(
      servingStartDate: product.servingStartDate,
      servingEndDate: product.servingEndDate,
      servingStartTime: product.servingStartTime,
      servingEndTime: product.servingEndTime,
      servingDays: product.servingDays,
      now: now,
    );
  }

  static bool isScheduleAvailableAt({
    String? servingStartDate,
    String? servingEndDate,
    String? servingStartTime,
    String? servingEndTime,
    String? servingDays,
    DateTime? now,
  }) {
    final current = now ?? DateTime.now();
    final startYmd = normalizeDateYmd(servingStartDate);
    final endYmd = normalizeDateYmd(servingEndDate);

    if (startYmd != null || endYmd != null) {
      final todayYmd =
          '${current.year}-${_pad2(current.month)}-${_pad2(current.day)}';
      if (startYmd != null && todayYmd.compareTo(startYmd) < 0) {
        return false;
      }
      if (endYmd != null && todayYmd.compareTo(endYmd) > 0) {
        return false;
      }
    }

    final allowedDays = normalizeDaysList(servingDays);
    if (allowedDays.isNotEmpty) {
      // DateTime.weekday: 1 = Monday .. 7 = Sunday
      final todayCode = weekdayOrder[(current.weekday - 1).clamp(0, 6)];
      if (!allowedDays.contains(todayCode)) {
        return false;
      }
    }

    final startSec = _timeToSeconds(servingStartTime);
    final endSec = _timeToSeconds(servingEndTime);
    if (startSec != null || endSec != null) {
      final currentSec =
          current.hour * 3600 + current.minute * 60 + current.second;
      if (startSec != null && endSec != null) {
        if (startSec <= endSec) {
          if (currentSec < startSec || currentSec > endSec) return false;
        } else {
          // Overnight range (e.g. 22:00 -> 02:00)
          if (currentSec < startSec && currentSec > endSec) return false;
        }
      } else if (startSec != null) {
        if (currentSec < startSec) return false;
      } else if (endSec != null) {
        if (currentSec > endSec) return false;
      }
    }

    return true;
  }

  /// Compares two products by `serving_sequence` ascending; products with a
  /// configured `serving_sequence` come before products with null sequence.
  static int compareServingSequence(ProductModel a, ProductModel b) {
    final seqA = a.servingSequence;
    final seqB = b.servingSequence;
    if (seqA != null && seqB != null) return seqA.compareTo(seqB);
    if (seqA != null) return -1;
    if (seqB != null) return 1;
    return 0;
  }

  /// Deterministically sorts [items] by `serving_sequence` ascending while
  /// preserving original relative ordering on equal/null sequences.
  static List<ProductModel> sortByServingSequence(Iterable<ProductModel> items) {
    final entries = items.toList(growable: false).asMap().entries.toList();
    entries.sort((e1, e2) {
      final cmp = compareServingSequence(e1.value, e2.value);
      return cmp != 0 ? cmp : e1.key.compareTo(e2.key);
    });
    return entries.map((e) => e.value).toList(growable: false);
  }
}
