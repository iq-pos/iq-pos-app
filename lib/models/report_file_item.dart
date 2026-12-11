class ReportFileItem {
  final String name;
  final String path;
  final int sizeBytes;
  final DateTime modified;
  final String extension;

  const ReportFileItem({
    required this.name,
    required this.path,
    required this.sizeBytes,
    required this.modified,
    required this.extension,
  });

  bool get isPdf => extension.toLowerCase() == 'pdf';
  bool get isExcel => ['xlsx', 'xls'].contains(extension.toLowerCase());
  bool get isCsv => extension.toLowerCase() == 'csv';

  String get formattedSize {
    if (sizeBytes < 1024) return '$sizeBytes B';
    if (sizeBytes < 1024 * 1024) {
      return '${(sizeBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String get formattedDate {
    const months = [
      'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
      'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'
    ];
    final monthName = months[modified.month - 1];
    final day = modified.day.toString().padLeft(2, '0');
    final year = modified.year;

    final hour24 = modified.hour;
    final hour12 = (hour24 % 12 == 0) ? 12 : (hour24 % 12);
    final minute = modified.minute.toString().padLeft(2, '0');
    final ampm = hour24 >= 12 ? 'PM' : 'AM';

    return '$day $monthName $year, $hour12:$minute $ampm';
  }
}
