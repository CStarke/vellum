class ParsedBookTitle {
  const ParsedBookTitle({
    required this.rawAlbum,
    required this.displayTitle,
    this.seriesName,
    this.seriesIndex,
  });

  final String rawAlbum;
  final String displayTitle;
  final String? seriesName;
  final String? seriesIndex;
}

final RegExp _bookCodePrefixRe = RegExp(
  r'^([A-Za-z]{1,6})(\s*)0*(\d{1,3})\s*(?::\s*|[\-–—|]\s+)(.+)$',
);

final RegExp _bookBracketPrefixRe = RegExp(
  r'^(?:\[\s*0*(\d{1,3})\s*\]|\(\s*0*(\d{1,3})\s*\))\s*[:\-–—]?\s*(.+)$',
);

final RegExp _bookNumericDashPrefixRe = RegExp(
  r'^#?0*(\d{1,2})\s*[-–—|]\s+(.+)$',
);

const Set<String> _bookSeriesKeywords = {
  'book',
  'bk',
  'vol',
  'volume',
  'part',
  'pt',
};

/// Non-destructively extracts optional series prefixes while preserving [rawAlbum].
///
/// Examples:
/// - "HP01: Harry Potter And The Philosopher's Stone"
///   -> displayTitle: "Harry Potter And The Philosopher's Stone", seriesName: "HP", seriesIndex: "1"
/// - "Book 02 - The Two Towers"
///   -> displayTitle: "The Two Towers", seriesIndex: "2"
/// - "[03] Dune Messiah"
///   -> displayTitle: "Dune Messiah", seriesIndex: "3"
/// - "2001: A Space Odyssey" -> kept intact (numeric year isn't stripped)
ParsedBookTitle parseBookTitle(String rawAlbum, {bool cleanPrefixes = true}) {
  final trimmed = rawAlbum.trim();
  if (trimmed.isEmpty || !cleanPrefixes) {
    return ParsedBookTitle(rawAlbum: trimmed, displayTitle: trimmed);
  }

  // Pattern 1: Alphanumeric series code like "HP01: Title" or "Book 02 - Title"
  final codePrefix = _bookCodePrefixRe.firstMatch(trimmed);
  if (codePrefix != null) {
    final code = codePrefix.group(1)!;
    final space = codePrefix.group(2)!;
    final index = codePrefix.group(3)!;
    final title = codePrefix.group(4)!.trim();
    final lowerCode = code.toLowerCase();
    final isShortCaps = code.length <= 4 && code == code.toUpperCase();
    // Avoid stripping real title phrases like "Apollo 13: The Lost Moon".
    final allowPrefix =
        space.isEmpty || isShortCaps || _bookSeriesKeywords.contains(lowerCode);
    if (allowPrefix && title.isNotEmpty) {
      return ParsedBookTitle(
        rawAlbum: trimmed,
        displayTitle: title,
        seriesName: _bookSeriesKeywords.contains(lowerCode) ? null : code,
        seriesIndex: index,
      );
    }
  }

  // Pattern 2: Bracketed number like "[01] Title" or "(01) Title"
  final bracketPrefix = _bookBracketPrefixRe.firstMatch(trimmed);
  if (bracketPrefix != null) {
    final index = bracketPrefix.group(1) ?? bracketPrefix.group(2)!;
    final title = bracketPrefix.group(3)!.trim();
    if (title.isNotEmpty) {
      return ParsedBookTitle(
        rawAlbum: trimmed,
        displayTitle: title,
        seriesIndex: index,
      );
    }
  }

  // Pattern 3: "#01 - Title" or "01 - Title" (explicit dash/pipe, never "2001: ...")
  final numericDashPrefix = _bookNumericDashPrefixRe.firstMatch(trimmed);
  if (numericDashPrefix != null) {
    final index = numericDashPrefix.group(1)!;
    final title = numericDashPrefix.group(2)!.trim();
    if (title.isNotEmpty) {
      return ParsedBookTitle(
        rawAlbum: trimmed,
        displayTitle: title,
        seriesIndex: index,
      );
    }
  }

  return ParsedBookTitle(rawAlbum: trimmed, displayTitle: trimmed);
}

const String _numberWordsPattern =
    r'(?:zero|one|two|three|four|five|six|seven|eight|nine|ten|'
    r'eleven|twelve|thirteen|fourteen|fifteen|sixteen|seventeen|eighteen|nineteen|'
    r'twenty(?:[- ](?:one|two|three|four|five|six|seven|eight|nine))?|'
    r'thirty(?:[- ](?:one|two|three|four|five|six|seven|eight|nine))?|'
    r'forty(?:[- ](?:one|two|three|four|five|six|seven|eight|nine))?|'
    r'fifty(?:[- ](?:one|two|three|four|five|six|seven|eight|nine))?|'
    r'sixty(?:[- ](?:one|two|three|four|five|six|seven|eight|nine))?|'
    r'seventy(?:[- ](?:one|two|three|four|five|six|seven|eight|nine))?|'
    r'eighty(?:[- ](?:one|two|three|four|five|six|seven|eight|nine))?|'
    r'ninety(?:[- ](?:one|two|three|four|five|six|seven|eight|nine))?|'
    r'hundred)';

final RegExp _labeledNumericChapterRe = RegExp(
  r'^(?:chapter|chap\.?|ch\.?|track|trk\.?|part|pt\.?|section|sec\.?|episode|ep\.?|disc|cd)\s*'
  r'0*\d{1,3}(?:\s*(?:of|/)\s*\d{1,3})?\s*[:\-–—.|,]\s*(.+)$',
  caseSensitive: false,
);

final RegExp _labeledSpaceChapterRe = RegExp(
  r'^(?:chapter|chap\.?|ch\.?)\s+0*\d{1,3}(?:\s*(?:of|/)\s*\d{1,3})?\s+(?!(?:of|/)\s*\d)(.+)$',
  caseSensitive: false,
);

final RegExp _labeledRomanChapterRe = RegExp(
  r'^(?:[Cc]hapter|[Cc]hap\.?|[Cc]h\.?|[Pp]art|[Pp]t\.?|CHAPTER|CHAP\.?|CH\.?|PART|PT\.?)\s+'
  r'[IVXLCDM]+\s*[:\-–—.|,]\s*(.+)$',
);

final RegExp _labeledWordChapterRe = RegExp(
  '^(?:chapter|chap\\.?|ch\\.?|part|pt\\.?|section|sec\\.?)\\s+$_numberWordsPattern\\s*[:\\-–—.|,]\\s*(.+)\$',
  caseSensitive: false,
);

final RegExp _compactDiscTrackRe = RegExp(
  r'^(?:D\d{1,2}T\d{1,3}|\d{1,2}-\d{1,3}|\d{1,2}\.0\d{1,2})\s*[:\-–—.|]\s*(.+)$',
  caseSensitive: false,
);

final RegExp _bracketNumberPrefixRe = RegExp(
  r'^(?:\[\s*0*\d{1,3}\s*\]|\(\s*0*\d{1,3}\s*\))(?:\s*[:\-–—.|]\s*|\s+)(.+)$',
);

final RegExp _bareNumberPrefixRe = RegExp(
  r'^#?0*\d{1,3}(?:\s*(?:of|/)\s*\d{1,3})?\s*(?:[:\-–—|]|\.(?=\s))\s*(.+)$',
  caseSensitive: false,
);

final RegExp _bareChapterOnlyRe = RegExp(
  r'^(?:chapter|chap\.?|ch\.?|track|trk\.?)?\s*0*(\d{1,3})(?:\s*(?:of|/)\s*\d{1,3})?$',
  caseSensitive: false,
);

/// Strips redundant chapter/track/disc/book prefixes from [rawTitle] while
/// always preserving a non-empty fallback if no subtitle follows.
String cleanChapterTitle(
  String rawTitle, {
  String? bookTitle,
  String? rawAlbum,
}) {
  var current = rawTitle.trim();
  if (current.isEmpty) return '';

  // Strip a leading book or album name when followed by an explicit separator.
  final seenPrefixes = <String>{};
  for (final candidate in [rawAlbum, bookTitle]) {
    final prefix = candidate?.trim();
    if (prefix == null || prefix.length < 2) continue;
    final lowerPrefix = prefix.toLowerCase();
    if (!seenPrefixes.add(lowerPrefix)) continue;
    if (current.length <= prefix.length ||
        !current.toLowerCase().startsWith(lowerPrefix)) {
      continue;
    }
    var pos = prefix.length;
    while (pos < current.length && current[pos] == ' ') {
      pos++;
    }
    if (pos < current.length && ':-–—.|/'.contains(current[pos])) {
      final rest = current.substring(pos + 1).trim();
      if (rest.isNotEmpty) {
        current = rest;
      }
    }
  }

  for (var pass = 0; pass < 4; pass++) {
    String? next;
    for (final re in [
      _labeledNumericChapterRe,
      _labeledRomanChapterRe,
      _labeledWordChapterRe,
      _compactDiscTrackRe,
      _bracketNumberPrefixRe,
      _bareNumberPrefixRe,
      _labeledSpaceChapterRe,
    ]) {
      final match = re.firstMatch(current);
      if (match != null) {
        final candidate = match.group(1)!.trim();
        if (candidate.isNotEmpty) {
          next = candidate;
          break;
        }
      }
    }
    if (next == null || next == current) break;
    current = next;
  }

  return current;
}

/// Formats a chapter marker label such as `Ch 24 • Occlumency` (or
/// `Ch 24/38 • Occlumency` when [totalChapters] is provided).
///
/// If [rawTitle] has no subtitle beyond the matching chapter number (e.g.,
/// `"Chapter 24"` at index 23), omits the duplicate title.
String formatChapterBadgeTitle({
  required int chapterIndex,
  required String rawTitle,
  int? totalChapters,
  String? bookTitle,
  String? rawAlbum,
}) {
  final chNum = chapterIndex + 1;
  final prefix =
      totalChapters != null ? 'Ch $chNum/$totalChapters' : 'Ch $chNum';
  final cleaned = cleanChapterTitle(
    rawTitle,
    bookTitle: bookTitle,
    rawAlbum: rawAlbum,
  );
  if (cleaned.isEmpty) return prefix;

  final bareMatch = _bareChapterOnlyRe.firstMatch(cleaned);
  if (bareMatch != null && int.tryParse(bareMatch.group(1)!) == chNum) {
    return prefix;
  }

  return '$prefix • $cleaned';
}
