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
  final totalMinutes = (safeMs / 60000).ceil();
  if (totalMinutes <= 0) return 'Done';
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

/// Natural human sort comparison so "Chapter 2" precedes "Chapter 10".
int naturalCompare(String a, String b) {
  final tokenRe = RegExp(r'(\d+|\D+)');
  final aParts = tokenRe.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
  final bParts = tokenRe.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();

  final minLen = aParts.length < bParts.length ? aParts.length : bParts.length;
  for (var i = 0; i < minLen; i++) {
    final ap = aParts[i];
    final bp = bParts[i];
    final an = int.tryParse(ap);
    final bn = int.tryParse(bp);
    if (an != null && bn != null) {
      final numCmp = an.compareTo(bn);
      if (numCmp != 0) return numCmp;
      final lenCmp = ap.length.compareTo(bp.length);
      if (lenCmp != 0) return lenCmp;
    } else {
      final strCmp = ap.compareTo(bp);
      if (strCmp != 0) return strCmp;
    }
  }
  return aParts.length.compareTo(bParts.length);
}
