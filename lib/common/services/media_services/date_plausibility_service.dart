/// Shared plausibility checks for dates extracted or read from EXIF/JSON
/// metadata. Used to reject dates that are structurally present but
/// obviously wrong (e.g. sentinel values, corrupted years) without
/// requiring callers to duplicate the bounds-checking logic.
library;

/// Result of comparing two candidate dates that disagree by more than
/// [DateDisagreement.difference]'s implied tolerance.
class DateDisagreement {
  const DateDisagreement({
    required this.a,
    required this.b,
    required this.difference,
  });

  /// The first candidate date (order is caller-defined, e.g. "JSON date").
  final DateTime a;

  /// The second candidate date (e.g. "filename-guessed date").
  final DateTime b;

  /// Absolute difference between [a] and [b].
  final Duration difference;
}

/// Returns true if [dtUtc] is a known-invalid/sentinel/implausible date.
///
/// Rejects:
///  - ExifTool's `2036-01-01T23:59:59Z` sentinel
///  - years before 1901
///  - the HFS epoch placeholder (1904-01-01)
///  - the exact Unix epoch (1970-01-01T00:00:00)
///  - dates more than 1 day in the future relative to [nowUtc] (defaults to
///    `DateTime.now().toUtc()`)
bool isImplausibleDate(final DateTime dtUtc, {final DateTime? nowUtc}) {
  final DateTime sentinelUtc = DateTime.parse('2036-01-01T23:59:59Z');
  if (dtUtc.isAtSameMomentAs(sentinelUtc)) return true;

  if (dtUtc.year < 1901) return true;

  if (dtUtc.year == 1904 && dtUtc.month == 1 && dtUtc.day == 1) return true;

  if (dtUtc.year == 1970 &&
      dtUtc.month == 1 &&
      dtUtc.day == 1 &&
      dtUtc.hour == 0 &&
      dtUtc.minute == 0 &&
      dtUtc.second == 0) {
    return true;
  }

  final DateTime now = nowUtc ?? DateTime.now().toUtc();
  if (dtUtc.isAfter(now.add(const Duration(days: 1)))) return true;

  return false;
}

/// String-level counterpart to [isImplausibleDate] for callers that only
/// have a raw EXIF-style date string (e.g. `"4501:01:01 00:00:00"`) and
/// want to reject obvious garbage without fully parsing it first.
///
/// Rejects the same low-end bogus prefixes as the EXIF extractor's
/// historical guard (`0000-00-00`, `0001`, `1899`, `1900-01-01`, ...) plus
/// a leading 4-digit year that is out of the [1901, currentYear + 1] range
/// (this is what catches values like `4501`, which no prefix-based guard
/// would).
bool isImplausibleDateString(final String raw, {final DateTime? nowUtc}) {
  final String trimmed = raw.trim();
  if (trimmed.isEmpty) return true;

  final String low = trimmed.toLowerCase();
  if (low.startsWith('0000:00:00') ||
      low.startsWith('0000-00-00') ||
      low.startsWith('0000/00/00') ||
      low.startsWith('0001') ||
      low.startsWith('1899') ||
      low.startsWith('1900-01-01') ||
      low.startsWith('1900:01:01')) {
    return true;
  }

  final RegExpMatch? yearMatch = RegExp(r'^(\d{4})').firstMatch(trimmed);
  if (yearMatch != null) {
    final int? year = int.tryParse(yearMatch.group(1)!);
    if (year != null) {
      final int maxYear = (nowUtc ?? DateTime.now().toUtc()).year + 1;
      if (year < 1901 || year > maxYear) return true;
    }
  }

  return false;
}

/// Compares two candidate dates and reports disagreement beyond
/// [tolerance] (default 1 day, which absorbs legitimate UTC/local
/// timezone skew between sources like JSON (UTC) and filename-guessed
/// dates (naive/local)).
///
/// Returns null if the dates agree within [tolerance].
DateDisagreement? checkDateAgreement(
  final DateTime a,
  final DateTime b, {
  final Duration tolerance = const Duration(days: 1),
}) {
  final Duration diff = a.difference(b).abs();
  if (diff > tolerance) {
    return DateDisagreement(a: a, b: b, difference: diff);
  }
  return null;
}
