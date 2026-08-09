/// Regression tests for the native JPEG EXIF writer's structural validity.
///
/// Bug: `exiftool -validate` on files written via the native (non-ExifTool)
/// JPEG path reported structural warnings — e.g. "missing required tag"
/// warnings (the writer never seeded `ExifVersion`, `ComponentsConfiguration`,
/// `ColorSpace`, `ExifImageWidth`/`ExifImageLength`, `GPSVersionID`,
/// `YCbCrPositioning`), a `DateTimeOriginal overlaps IFD` warning caused by a
/// missing next-IFD trailer in the vendored `image` fork's sub-IFD
/// serializer, and (confirmed while writing these tests) an "IFD0 entries
/// out of order" warning that can surface even for a fresh/empty EXIF block.
/// All of these are pre-existing defects in the native writer/its vendored
/// dependency — external to this repo's control in the general case.
/// Malformed EXIF containers are a known cause of strict readers (e.g.
/// Windows Photos) failing to display or crashing on a file's metadata.
///
/// Fix:
///  - D1: seed several commonly-missing standard companion tags with safe
///    defaults when not already present. This reduces how often validation
///    fails, but — as these tests confirm — is not a guarantee of a clean
///    result on its own, since other structural issues in the underlying
///    serializer are outside this writer's control.
///  - D2 (the actual correctness guarantee): validate the freshly-written
///    bytes via `exiftool -validate` before committing them to disk. On ANY
///    remaining warning, return false instead of writing, so the existing
///    ExifTool-fallback wiring in step_07_write_exif_service.dart takes over
///    and produces a genuinely clean file (already proven elsewhere in this
///    suite — every non-JPEG format goes through ExifTool and validates
///    clean). The net guarantee: a file is never left in a state with
///    unvalidated, potentially-invalid EXIF written by the native path.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:coordinate_converter/coordinate_converter.dart';
import 'package:gpth_neo/gpth_lib_exports.dart';
import 'package:image/image.dart';
import 'package:test/test.dart';

import '../setup/test_setup.dart';

Uint8List _decodeFixture(final String base64Data) =>
    base64Decode(base64Data.replaceAll('\n', ''));

/// Same JFIF-header + embedded-thumbnail shape used by the issue #132 test
/// suite — this is the shape of file confirmed (via `gpth --fix` testing
/// against real Google Takeout data) to trigger the vendored `image` fork's
/// missing-sub-IFD-trailer bug and produce a structurally invalid write.
Uint8List _jpegWithJfifAndThumbnail() {
  final Uint8List base = _decodeFixture(greenImgNoMetaDataBase64);
  final Uint8List thumbBytes = _decodeFixture(greenImgBase64);

  final ExifData exif = ExifData()
    ..thumbnail = thumbBytes
    ..imageIfd['DateTime'] = '2020:01:01 00:00:00';
  final Uint8List? out = injectJpgExif(base, exif);
  if (out == null) {
    throw StateError('Failed to build fixture JPEG with thumbnail');
  }
  return out;
}

Future<bool> _exifToolValidateIsClean(
  final ExifToolService exifTool,
  final File file,
) async {
  final String output = await exifTool.executeExifToolCommand(<String>[
    '-validate',
    '-warning',
    '-a',
    file.path,
  ]);
  return output.trim().isEmpty;
}

/// Asserts the core D2 guarantee: after a native write attempt, either
/// (a) it succeeded and the on-disk file is genuinely clean per a fresh,
/// independent `exiftool -validate` call, or (b) it declined to write
/// (`ok == false`) and the on-disk bytes are byte-for-byte unchanged from
/// before the call — never a partially-written or unvalidated result.
Future<void> _expectNeverCommitsInvalidBytes({
  required final bool ok,
  required final File file,
  required final Uint8List bytesBeforeCall,
  required final ExifToolService exifTool,
}) async {
  final Uint8List onDisk = await file.readAsBytes();
  if (ok) {
    final bool clean = await _exifToolValidateIsClean(exifTool, file);
    expect(
      clean,
      isTrue,
      reason:
          'writeXNativeJpeg returned true (validated internally) but an '
          'independent exiftool -validate still found warnings',
    );
  } else {
    expect(
      onDisk,
      equals(bytesBeforeCall),
      reason:
          'a declined native write must never leave the file partially '
          'modified — the caller\'s ExifTool fallback is what may touch it',
    );
  }
}

void main() {
  group('Native JPEG writer structural validity', () {
    late TestFixture fixture;
    late ExifToolService exifTool;

    setUpAll(() async {
      exifTool = (await ExifToolService.find())!;
      await exifTool.startPersistentProcess();
      ServiceContainer.instance.exifTool = exifTool;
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

    test('a native date write never leaves invalid EXIF on disk '
        '(regression: 20170407_110300.jpg)', () async {
      final service = WriteExifAuxiliaryService(exifTool);
      final file = fixture.createImageWithExif('plain.jpg');
      final before = await file.readAsBytes();

      final ok = await service.writeDateTimeNativeJpeg(
        file,
        DateTime(2024, 6, 15, 10, 30),
      );

      await _expectNeverCommitsInvalidBytes(
        ok: ok,
        file: file,
        bytesBeforeCall: before,
        exifTool: exifTool,
      );
    });

    test(
      'a native combined date+GPS write never leaves invalid EXIF on disk',
      () async {
        final service = WriteExifAuxiliaryService(exifTool);
        final file = fixture.createImageWithExif('combined.jpg');
        final before = await file.readAsBytes();

        final coords = DMSCoordinates.fromDD(
          DDCoordinates(latitude: 30.1792, longitude: -97.9202),
        );
        final ok = await service.writeCombinedNativeJpeg(
          file,
          DateTime(2024, 6, 15, 10, 30),
          coords,
        );

        await _expectNeverCommitsInvalidBytes(
          ok: ok,
          file: file,
          bytesBeforeCall: before,
          exifTool: exifTool,
        );
      },
    );

    test('a thumbnail-bearing fixture that triggers the external sub-IFD bug '
        'never leaves invalid EXIF on disk', () async {
      final service = WriteExifAuxiliaryService(exifTool);
      final fixtureBytes = _jpegWithJfifAndThumbnail();
      final file = fixture.createFile('thumb.jpg', fixtureBytes);

      final ok = await service.writeDateTimeNativeJpeg(
        file,
        DateTime(2024, 6, 15, 10, 30),
      );

      await _expectNeverCommitsInvalidBytes(
        ok: ok,
        file: file,
        bytesBeforeCall: fixtureBytes,
        exifTool: exifTool,
      );
    });

    test('when ExifTool is unavailable, validation is skipped and the native '
        'writer behaves exactly as it did before this fix (no regression for '
        'native-only mode)', () async {
      final service = WriteExifAuxiliaryService(null);
      final file = fixture.createImageWithExif('no_exiftool.jpg');

      final ok = await service.writeDateTimeNativeJpeg(
        file,
        DateTime(2024, 6, 15, 10, 30),
      );
      expect(ok, isTrue);

      final updatedExif = decodeJpgExif(await file.readAsBytes());
      expect(
        updatedExif?.exifIfd['DateTimeOriginal']?.toString(),
        equals('2024:06:15 10:30:00'),
      );
    });
  });
}
