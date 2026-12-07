/// Formatting and natural sorting utilities for Vellum.
String formatDuration(int milliseconds) {
  final safeMs = milliseconds < 0 ? 0 : milliseconds;
  final totalSeconds = safeMs ~/ 1000;
  final hours = totalSeconds ~/ 3600;
  final minutes = (totalSeconds % 3600) ~/ 60;
  final seconds = totalSeconds % 60;

  String two(int n) => n.toString().padLeft(2, '0');
  if (hours > 0) {
    return '$hours:${two(minutes)}:${two(seconds)}';
  }
  return '${two(minutes)}:${two(seconds)}';
}

String formatHumanRemaining(int milliseconds) {
  final safeMs = milliseconds < 0 ? 0 : milliseconds;
  if (safeMs == 0) return 'Done';
  if (safeMs < 60000) return '< 1m left';
  final totalMinutes = (safeMs / 60000).ceil();
  final hours = totalMinutes ~/ 60;
  final minutes = totalMinutes % 60;
  if (hours > 0 && minutes > 0) {
    return '${hours}h ${minutes}m left';
  }
  if (hours > 0) {
    return '${hours}h left';
  }
  return '${minutes}m left';
}

String formatTimestampDate(int epochMs) {
  final dt = DateTime.fromMillisecondsSinceEpoch(epochMs);
  const months = [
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
  final hour12 = dt.hour % 12 == 0 ? 12 : dt.hour % 12;
  final amPm = dt.hour >= 12 ? 'PM' : 'AM';
  final min = dt.minute.toString().padLeft(2, '0');
  return '${months[dt.month - 1]} ${dt.day}, ${dt.year} • $hour12:$min $amPm';
}

final RegExp _naturalTokenRe = RegExp(r'(\d+|\D+)');

bool _isAsciiDigit(int codeUnit) => codeUnit >= 0x30 && codeUnit <= 0x39;

/// Natural human sort comparison so "Chapter 2" precedes "Chapter 10".
int naturalCompare(String a, String b) {
  final aMatches = _naturalTokenRe.allMatches(a.toLowerCase()).iterator;
  final bMatches = _naturalTokenRe.allMatches(b.toLowerCase()).iterator;

  while (aMatches.moveNext()) {
    if (!bMatches.moveNext()) return 1;
    final ap = aMatches.current.group(0)!;
    final bp = bMatches.current.group(0)!;
    if (_isAsciiDigit(ap.codeUnitAt(0)) && _isAsciiDigit(bp.codeUnitAt(0))) {
      final numCmp = (ap.length <= 18 && bp.length <= 18)
          ? int.parse(ap).compareTo(int.parse(bp))
          : BigInt.parse(ap).compareTo(BigInt.parse(bp));
      if (numCmp != 0) return numCmp;
      final lenCmp = ap.length.compareTo(bp.length);
      if (lenCmp != 0) return lenCmp;
    } else {
      final strCmp = ap.compareTo(bp);
      if (strCmp != 0) return strCmp;
    }
  }
  return bMatches.moveNext() ? -1 : 0;
}
