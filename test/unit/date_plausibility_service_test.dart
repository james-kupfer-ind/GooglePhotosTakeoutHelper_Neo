/// # Date Plausibility Service Test Suite
///
/// Tests for the shared plausibility bounds-checks used to reject dates
/// that are structurally present (in EXIF or JSON) but obviously wrong —
/// e.g. a corrupted year like 4501, or an implausible future date.
library;

import 'package:gpth_neo/gpth_lib_exports.dart';
import 'package:test/test.dart';

void main() {
  group('isImplausibleDate', () {
    final DateTime fixedNow = DateTime.utc(2026, 8, 8);

    test('rejects a corrupted far-future year (regression: image31.jpg)', () {
      final DateTime bogus = DateTime.utc(4501);
      expect(isImplausibleDate(bogus, nowUtc: fixedNow), isTrue);
    });

    test('rejects a date more than 1 day in the future', () {
      final DateTime future = fixedNow.add(const Duration(days: 3));
      expect(isImplausibleDate(future, nowUtc: fixedNow), isTrue);
    });

    test('accepts a date within 1 day of "now"', () {
      final DateTime almostNow = fixedNow.add(const Duration(hours: 12));
      expect(isImplausibleDate(almostNow, nowUtc: fixedNow), isFalse);
    });

    test('accepts an ordinary past date that merely looks similar to "now" '
        '(regression: 20170407_110300.jpg JSON date of 2026-04-01 is NOT '
        'implausible on its own, since it is before today)', () {
      final DateTime pastLookingSimilar = DateTime.utc(2026, 4, 1, 17, 36, 32);
      expect(isImplausibleDate(pastLookingSimilar, nowUtc: fixedNow), isFalse);
    });

    test('accepts a genuine historical date', () {
      expect(
        isImplausibleDate(
          DateTime.utc(1972, 7, 13, 16, 17, 45),
          nowUtc: fixedNow,
        ),
        isFalse,
      );
    });

    test('rejects years before 1901', () {
      expect(isImplausibleDate(DateTime.utc(1850), nowUtc: fixedNow), isTrue);
    });

    test('rejects the HFS epoch placeholder (1904-01-01)', () {
      expect(isImplausibleDate(DateTime.utc(1904), nowUtc: fixedNow), isTrue);
    });

    test('rejects the exact Unix epoch (1970-01-01T00:00:00)', () {
      expect(isImplausibleDate(DateTime.utc(1970), nowUtc: fixedNow), isTrue);
    });

    test("rejects ExifTool's 2036-01-01T23:59:59Z sentinel", () {
      expect(
        isImplausibleDate(
          DateTime.parse('2036-01-01T23:59:59Z'),
          nowUtc: fixedNow,
        ),
        isTrue,
      );
    });
  });

  group('isImplausibleDateString', () {
    final DateTime fixedNow = DateTime.utc(2026, 8, 8);

    test('rejects a corrupted far-future year string (regression)', () {
      expect(
        isImplausibleDateString('4501:01:01 00:00:00', nowUtc: fixedNow),
        isTrue,
      );
    });

    test('accepts a genuine historical date string', () {
      expect(
        isImplausibleDateString('1972:07:13 16:17:45', nowUtc: fixedNow),
        isFalse,
      );
    });

    test('rejects legacy bogus-year prefixes', () {
      for (final bogus in [
        '0000:00:00 00:00:00',
        '0001:01:01 00:00:00',
        '1899:12:31 00:00:00',
        '1900:01:01 00:00:00',
      ]) {
        expect(
          isImplausibleDateString(bogus, nowUtc: fixedNow),
          isTrue,
          reason: bogus,
        );
      }
    });

    test('rejects empty string', () {
      expect(isImplausibleDateString('', nowUtc: fixedNow), isTrue);
    });
  });

  group('checkDateAgreement', () {
    test(
      'flags disagreement beyond tolerance (regression: 20170407_110300.jpg)',
      () {
        final DateTime jsonDate = DateTime.utc(2026, 4, 1, 17, 36, 32);
        final DateTime filenameDate = DateTime(2017, 4, 7, 11, 3);

        final DateDisagreement? result = checkDateAgreement(
          jsonDate,
          filenameDate,
        );

        expect(result, isNotNull);
        expect(result!.a, jsonDate);
        expect(result.b, filenameDate);
      },
    );

    test('does not flag dates within tolerance', () {
      final DateTime a = DateTime.utc(2023, 7, 23, 18, 48, 48);
      final DateTime b = a.add(const Duration(hours: 6));

      expect(checkDateAgreement(a, b), isNull);
    });

    test('respects a custom tolerance', () {
      final DateTime a = DateTime.utc(2023, 7, 23);
      final DateTime b = a.add(const Duration(hours: 2));

      expect(
        checkDateAgreement(a, b, tolerance: const Duration(hours: 1)),
        isNotNull,
      );
      expect(
        checkDateAgreement(a, b, tolerance: const Duration(hours: 3)),
        isNull,
      );
    });
  });
}
