/// Regression test for hasExistingExifDateTag's plausibility gate.
///
/// Bug: hasExistingExifDateTag only checked whether a DateTimeOriginal-style
/// tag was present and non-empty, never whether the value was actually
/// plausible. A corrupted pre-existing value (e.g. "4501:01:01 00:00:00")
/// satisfied "present and non-empty" and permanently blocked gpth from
/// writing the correct, already-extracted JSON-derived date.
///
/// Fix: hasExistingExifDateTag now also requires the tag value to pass
/// isImplausibleDateString before treating it as "a real existing date".
library;

import 'dart:io';

import 'package:gpth_neo/gpth_lib_exports.dart';
import 'package:test/test.dart';

import '../setup/test_setup.dart';

/// ExifTool mock whose readExifData is controlled per-file via [existingTags]
/// and which records every tag map it's asked to write.
class _ScriptedExifToolService extends ExifToolService {
  _ScriptedExifToolService() : super('/mock/path/exiftool');

  /// file path -> tags to return from readExifData (simulates a
  /// pre-existing EXIF date already embedded in the file).
  final Map<String, Map<String, dynamic>> existingTags = {};

  /// Every tag map this mock was asked to write, in call order.
  final List<Map<String, dynamic>> writtenTagSets = [];

  @override
  Future<Map<String, dynamic>> readExifData(final File file) async =>
      existingTags[file.path] ?? {};

  @override
  Future<void> writeExifDataSingle(
    final File file,
    final Map<String, dynamic> exifData,
  ) async {
    writtenTagSets.add(exifData);
  }

  @override
  Future<void> writeExifDataBatch(
    final List<MapEntry<File, Map<String, dynamic>>> batch,
  ) async {
    for (final entry in batch) {
      writtenTagSets.add(entry.value);
    }
  }

  @override
  Future<void> writeExifDataBatchViaArgFile(
    final List<MapEntry<File, Map<String, dynamic>>> batch,
  ) async {
    for (final entry in batch) {
      writtenTagSets.add(entry.value);
    }
  }

  @override
  Future<void> startPersistentProcess() async {}

  @override
  Future<String> executeExifToolCommand(
    final List<String> args, {
    final Duration? timeout,
  }) async => '';

  @override
  Future<void> dispose() async {}
}

Future<bool> _runSingleFileScenario({
  required final TestFixture fixture,
  required final Map<String, dynamic> existingTags,
}) async {
  final tracking = _ScriptedExifToolService();
  final service = WriteExifProcessingService(exifTool: tracking);

  // PNG bypasses the native-JPEG write path and goes straight through
  // hasExistingExifDateTag's ExifTool-read branch — the simplest way to
  // exercise the gate in isolation.
  final file = fixture.createFile('photo.png', [0x89, 0x50, 0x4E, 0x47]);
  tracking.existingTags[file.path] = existingTags;

  final fe = FileEntity(sourcePath: file.path, targetPath: file.path);
  final collection = MediaEntityCollection();
  collection.add(
    MediaEntity(
      primaryFile: fe,
      dateTaken: DateTime.utc(1972, 7, 13, 16, 17, 45),
      dateTimeExtractionMethod: DateTimeExtractionMethod.json,
    ),
  );

  final ctx = ProcessingContext(
    config: ProcessingConfig(
      inputPath: fixture.basePath,
      outputPath: fixture.basePath,
      disableResumeCheck: true,
    ),
    mediaCollection: collection,
    inputDirectory: Directory(fixture.basePath),
    outputDirectory: Directory(fixture.basePath),
  );

  await service.processCollection(context: ctx);

  // The JSON date was written if any recorded tag set carries the new
  // (correct) date value.
  return tracking.writtenTagSets.any(
    (final tags) =>
        tags.values.any((final v) => v.toString().contains('1972:07:13')),
  );
}

void main() {
  group('hasExistingExifDateTag plausibility gate', () {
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
      'a corrupted pre-existing date (year 4501) no longer blocks the '
      'correct JSON-derived date from being written (regression: image31.jpg)',
      () async {
        final wrote = await _runSingleFileScenario(
          fixture: fixture,
          existingTags: {'DateTimeOriginal': '4501:01:01 00:00:00'},
        );

        expect(
          wrote,
          isTrue,
          reason:
              'A garbage existing date must not block the correct JSON date',
        );
      },
    );

    test(
      'a genuinely valid pre-existing date still blocks the JSON-derived '
      'write (regression guard: no behavior change for real dates)',
      () async {
        final wrote = await _runSingleFileScenario(
          fixture: fixture,
          existingTags: {'DateTimeOriginal': '1999:05:20 10:00:00'},
        );

        expect(
          wrote,
          isFalse,
          reason: 'A real existing date should still be respected/skipped',
        );
      },
    );

    test('a missing/empty existing date tag does not block the write '
        '(unchanged baseline behavior)', () async {
      final wrote = await _runSingleFileScenario(
        fixture: fixture,
        existingTags: {},
      );

      expect(wrote, isTrue);
    });
  });
}
