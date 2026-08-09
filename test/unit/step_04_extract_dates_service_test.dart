/// Regression tests for the JSON-vs-filename date cross-check added to
/// [ExtractDateService].
///
/// Bug: the JSON date extractor had no plausibility check and was never
/// cross-referenced against the filename-guess extractor, even though the
/// filename-guess extractor already supports exactly the pattern involved
/// (`YYYYMMDD_hhmmss`). Once JSON parsing succeeded, the filename-guess
/// extractor was never even invoked — a corrupted or merely-disagreeing
/// JSON `photoTakenTime` silently won.
library;

import 'dart:io';

import 'package:gpth_neo/gpth_lib_exports.dart';
import 'package:test/test.dart';

import '../setup/test_setup.dart';

Future<MediaEntity> _extractSingle({
  required final TestFixture fixture,
  required final String filename,
  required final String photoTakenTimestamp,
  final DateConflictResolution resolution = DateConflictResolution.json,
}) async {
  final File imageFile = fixture.createImageWithoutExif(filename);
  final File jsonFile = File('${imageFile.path}.json');
  await jsonFile.writeAsString('''
{
  "title": "$filename",
  "photoTakenTime": {
    "timestamp": "$photoTakenTimestamp",
    "formatted": "irrelevant"
  }
}
''');

  final fe = FileEntity(sourcePath: imageFile.path, targetPath: imageFile.path);
  final collection = MediaEntityCollection();
  collection.add(MediaEntity(primaryFile: fe));

  final ctx = ProcessingContext(
    config: ProcessingConfig(
      inputPath: fixture.basePath,
      outputPath: fixture.basePath,
      disableResumeCheck: true,
      dateConflictResolution: resolution,
    ),
    mediaCollection: collection,
    inputDirectory: Directory(fixture.basePath),
    outputDirectory: Directory(fixture.basePath),
  );

  await const ExtractDateService().extractDates(ctx);
  return collection.asList().single;
}

void main() {
  group('ExtractDateService JSON-vs-filename cross-check', () {
    late TestFixture fixture;

    setUp(() async {
      fixture = TestFixture();
      await fixture.setUp();
      await ServiceContainer.instance.initialize();
    });

    tearDown(() async {
      await ServiceContainer.reset();
      await fixture.tearDown();
    });

    test(
      'an implausible (far-future) JSON date falls back to a plausible '
      'filename-derived date, regardless of --date-conflict-resolution',
      () async {
        // 4501-01-01 UTC as a Unix timestamp: clearly implausible.
        final DateTime bogus = DateTime.utc(4501);
        final String bogusTs = (bogus.millisecondsSinceEpoch ~/ 1000)
            .toString();

        final entity = await _extractSingle(
          fixture: fixture,
          filename: '20170407_110300.jpg',
          photoTakenTimestamp: bogusTs,
        );

        expect(entity.dateTimeExtractionMethod, DateTimeExtractionMethod.guess);
        expect(entity.dateTaken, isNotNull);
        expect(entity.dateTaken!.year, 2017);
        expect(entity.dateTaken!.month, 4);
        expect(entity.dateTaken!.day, 7);
      },
    );

    test(
      'a plausible-but-disagreeing JSON date keeps the JSON value and '
      'downgrades accuracy under the default (json) resolution mode',
      () async {
        // 2026-04-01 vs filename 2017-04-07: both individually plausible,
        // disagree by ~9 years (regression: 20170407_110300.jpg).
        final DateTime jsonDate = DateTime.utc(2026, 4, 1, 17, 36, 32);
        final String ts = (jsonDate.millisecondsSinceEpoch ~/ 1000).toString();

        final entity = await _extractSingle(
          fixture: fixture,
          filename: '20170407_110300.jpg',
          photoTakenTimestamp: ts,
        );

        expect(entity.dateTimeExtractionMethod, DateTimeExtractionMethod.json);
        expect(entity.dateTaken, jsonDate);
        expect(entity.dateAccuracy, DateAccuracy.suspect);
      },
    );

    test('a plausible-but-disagreeing JSON date is overridden by the filename '
        'date under --date-conflict-resolution=filename', () async {
      final DateTime jsonDate = DateTime.utc(2026, 4, 1, 17, 36, 32);
      final String ts = (jsonDate.millisecondsSinceEpoch ~/ 1000).toString();

      final entity = await _extractSingle(
        fixture: fixture,
        filename: '20170407_110300.jpg',
        photoTakenTimestamp: ts,
        resolution: DateConflictResolution.filename,
      );

      expect(entity.dateTimeExtractionMethod, DateTimeExtractionMethod.guess);
      expect(entity.dateTaken!.year, 2017);
      expect(entity.dateTaken!.month, 4);
      expect(entity.dateTaken!.day, 7);
    });

    test('a plausible-but-disagreeing JSON date is kept at full accuracy under '
        '--date-conflict-resolution=warn-only', () async {
      final DateTime jsonDate = DateTime.utc(2026, 4, 1, 17, 36, 32);
      final String ts = (jsonDate.millisecondsSinceEpoch ~/ 1000).toString();

      final entity = await _extractSingle(
        fixture: fixture,
        filename: '20170407_110300.jpg',
        photoTakenTimestamp: ts,
        resolution: DateConflictResolution.warnOnly,
      );

      expect(entity.dateTimeExtractionMethod, DateTimeExtractionMethod.json);
      expect(entity.dateTaken, jsonDate);
      expect(entity.dateAccuracy, DateAccuracy.perfect);
    });

    test('agreeing JSON and filename dates are unaffected '
        '(regression guard: majority-case behavior unchanged)', () async {
      final DateTime jsonDate = DateTime.utc(2017, 4, 7, 11, 3);
      final String ts = (jsonDate.millisecondsSinceEpoch ~/ 1000).toString();

      final entity = await _extractSingle(
        fixture: fixture,
        filename: '20170407_110300.jpg',
        photoTakenTimestamp: ts,
      );

      expect(entity.dateTimeExtractionMethod, DateTimeExtractionMethod.json);
      expect(entity.dateTaken, jsonDate);
      expect(entity.dateAccuracy, DateAccuracy.perfect);
    });

    test(
      'a JSON date that disagrees with a filename lacking a recognizable '
      'date pattern is unaffected (no filename signal to cross-check against)',
      () async {
        final DateTime jsonDate = DateTime.utc(2023, 6, 15, 9);
        final String ts = (jsonDate.millisecondsSinceEpoch ~/ 1000).toString();

        final entity = await _extractSingle(
          fixture: fixture,
          filename: 'IMG_9999.jpg',
          photoTakenTimestamp: ts,
        );

        expect(entity.dateTimeExtractionMethod, DateTimeExtractionMethod.json);
        expect(entity.dateTaken, jsonDate);
        expect(entity.dateAccuracy, DateAccuracy.perfect);
      },
    );
  });
}
