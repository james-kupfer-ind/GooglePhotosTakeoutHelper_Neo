/// Regression test for ExifTool batch-write cross-file value bleeding.
///
/// Bug: `ExifToolService.writeExifDataBatch` (and the argfile-flavored
/// `writeExifDataBatchViaArgFile`) combined every file in a batch into one
/// ExifTool command, e.g. `-DateTimeOriginal=val1 file1 -DateTimeOriginal=val2
/// file2`. ExifTool does not scope a repeated tag assignment to the file that
/// precedes it — verified empirically by running ExifTool directly with this
/// exact argument shape — it applies the *last* value of each named tag to
/// *every* file processed in that command. Two files given different dates in
/// one combined invocation both silently ended up with the second file's
/// date, no error or warning reported.
///
/// This was effectively dormant for a long time because most callers wrote
/// via the native (non-ExifTool) JPEG path, which almost always succeeded
/// directly; batching with genuinely different per-file values for the SAME
/// tag names was rarely exercised end-to-end.
///
/// Fix: `writeExifDataBatch` now issues one isolated ExifTool round-trip per
/// file (reusing the persistent stay-open process, so no new process is
/// spawned per file) instead of combining files into a single command.
library;

import 'dart:io';

import 'package:gpth_neo/gpth_lib_exports.dart';
import 'package:test/test.dart';

import '../setup/test_setup.dart';

void main() {
  group('ExifToolService.writeExifDataBatch value isolation', () {
    late TestFixture fixture;
    late ExifToolService exifTool;

    setUpAll(() async {
      exifTool = (await ExifToolService.find())!;
      await exifTool.startPersistentProcess();
    });

    tearDownAll(() async {
      await exifTool.dispose();
    });

    setUp(() async {
      fixture = TestFixture();
      await fixture.setUp();
    });

    tearDown(() async {
      await fixture.tearDown();
    });

    test(
      'each file in a batch keeps its own distinct DateTimeOriginal value '
      '(regression: exif_wins/filename_fallback getting swapped dates)',
      () async {
        final fileA = fixture.createImageWithoutExif('batch_a.jpg');
        final fileB = fixture.createImageWithoutExif('batch_b.jpg');
        final fileC = fixture.createImageWithoutExif('batch_c.jpg');

        final batch = <MapEntry<File, Map<String, dynamic>>>[
          MapEntry(fileA, {'DateTimeOriginal': '2022:01:01 00:00:00'}),
          MapEntry(fileB, {'DateTimeOriginal': '2021:06:15 12:00:00'}),
          MapEntry(fileC, {'DateTimeOriginal': '2023:12:31 23:59:59'}),
        ];

        await exifTool.writeExifDataBatch(batch);

        final tagsA = await exifTool.readExifData(fileA);
        final tagsB = await exifTool.readExifData(fileB);
        final tagsC = await exifTool.readExifData(fileC);

        expect(
          tagsA['DateTimeOriginal'].toString(),
          startsWith('2022:01:01'),
          reason: 'file A must keep its own date, not the last file\'s',
        );
        expect(
          tagsB['DateTimeOriginal'].toString(),
          startsWith('2021:06:15'),
          reason: 'file B must keep its own date, not the last file\'s',
        );
        expect(tagsC['DateTimeOriginal'].toString(), startsWith('2023:12:31'));
      },
    );

    test(
      'writeExifDataBatchViaArgFile also keeps each file\'s value isolated',
      () async {
        final fileA = fixture.createImageWithoutExif('argfile_a.jpg');
        final fileB = fixture.createImageWithoutExif('argfile_b.jpg');

        final batch = <MapEntry<File, Map<String, dynamic>>>[
          MapEntry(fileA, {'DateTimeOriginal': '2019:03:03 03:03:03'}),
          MapEntry(fileB, {'DateTimeOriginal': '2024:07:07 07:07:07'}),
        ];

        await exifTool.writeExifDataBatchViaArgFile(batch);

        final tagsA = await exifTool.readExifData(fileA);
        final tagsB = await exifTool.readExifData(fileB);

        expect(tagsA['DateTimeOriginal'].toString(), startsWith('2019:03:03'));
        expect(tagsB['DateTimeOriginal'].toString(), startsWith('2024:07:07'));
      },
    );
  });
}
