import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:opentune/core/utils/track_metadata_service.dart';

bool _hasFfmpeg() {
  try {
    final res = Process.runSync('ffmpeg', ['-version']);
    return res.exitCode == 0;
  } catch (_) {
    return false;
  }
}

void main() {
  group('TrackMetadataService pure helpers', () {
    test('parseFfmetadata parses escapes, multiline values, and stops at chapters', () {
      const sample = '''
;FFMETADATA1
# comment line
title=Song \\= One \\; Part \\#2
artist=A \\\\ B
lyrics=Line 1\\
Line 2\\
Line 3
TBPM=124

[CHAPTER]
TIMEBASE=1/1000
START=0
END=1000
title=Chapter Should Be Ignored
''';

      final parsed = TrackMetadataService.parseFfmetadata(sample);
      expect(parsed['title'], 'Song = One ; Part #2');
      expect(parsed['artist'], r'A \ B');
      expect(parsed['lyrics'], 'Line 1\nLine 2\nLine 3');
      expect(parsed['TBPM'], '124');
      expect(parsed.containsKey('TIMEBASE'), isFalse);
    });

    test('parseFfmpegStderrInfo extracts duration, bitrate, sampleRate, and cover', () {
      const stderr = '''
Input #0, mp3, from 'song.mp3':
  Duration: 00:03:42.50, start: 0.025056, bitrate: 320 kb/s
  Stream #0:0: Audio: mp3 (mp3float), 44100 Hz, stereo, fltp, 320 kb/s
  Stream #0:1: Video: mjpeg (Baseline), yuvj444p, 600x600, 90k tbr (attached pic)
''';

      final info = TrackMetadataService.parseFfmpegStderrInfo(stderr);
      expect(
        info.duration,
        const Duration(minutes: 3, seconds: 42, milliseconds: 500),
      );
      expect(info.bitrate, 320000);
      expect(info.sampleRate, 44100);
      expect(info.hasEmbeddedCover, isTrue);
      expect(info.coverCodec, 'mjpeg');
    });

    test('canonicalizeKey normalizes common aliases', () {
      expect(TrackMetadataService.canonicalizeKey('TBPM'), 'bpm');
      expect(TrackMetadataService.canonicalizeKey('ALBUMARTIST'), 'album_artist');
      expect(TrackMetadataService.canonicalizeKey('TYER'), 'date');
      expect(TrackMetadataService.canonicalizeKey('lyrics-eng'), 'lyrics');
      expect(TrackMetadataService.canonicalizeKey('TRACKNUMBER'), 'track');
      expect(TrackMetadataService.canonicalizeKey('custom_tag'), 'custom_tag');
    });

    test('detectImageExtension inspects magic bytes', () {
      final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]);
      final jpg = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]);
      final webp = Uint8List.fromList([
        0x52, 0x49, 0x46, 0x46, 0, 0, 0, 0, 0x57, 0x45, 0x42, 0x50,
      ]);
      expect(TrackMetadataService.detectImageExtension(png), 'png');
      expect(TrackMetadataService.detectImageExtension(jpg), 'jpg');
      expect(TrackMetadataService.detectImageExtension(webp), 'webp');
      expect(
        TrackMetadataService.detectImageExtension(Uint8List.fromList([1, 2, 3]), fallback: 'png'),
        'png',
      );
    });

    test('saveAlbumArtCopy writes a distinct file using detected magic-byte extension', () async {
      final tmp = await Directory.systemTemp.createTemp('ot_art_copy_test_');
      addTearDown(() => tmp.deleteSync(recursive: true));

      final pngBytes = Uint8List.fromList([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3, 4,
      ]);
      // Simulate _importAudioFile saving PNG bytes with a .jpg extension.
      final src = File(p.join(tmp.path, 'src.jpg'))..writeAsBytesSync(pngBytes);
      final artDir = Directory(p.join(tmp.path, 'art'));

      final copied1 = await TrackMetadataService.saveAlbumArtCopy(
        targetFilePath: '/music/target.mp3',
        sourceAlbumArtPath: src.path,
        artDirOverride: artDir,
      );
      final copied2 = await TrackMetadataService.saveAlbumArtCopy(
        targetFilePath: '/music/target.mp3',
        sourceAlbumArtPath: src.path,
        artDirOverride: artDir,
      );

      expect(copied1, isNotNull);
      expect(copied2, isNotNull);
      expect(copied1, isNot(equals(copied2)));
      expect(p.extension(copied1!), '.png');
      expect(File(copied1).readAsBytesSync(), pngBytes);
    });
  });

  group('TrackMetadataService FFmpeg integration', () {
    final ffmpegAvailable = _hasFfmpeg();
    late Directory tmpDir;
    late File coverPng;

    setUpAll(() {
      if (!ffmpegAvailable) return;
      tmpDir = Directory.systemTemp.createTempSync('ot_meta_ff_test_');
      coverPng = File(p.join(tmpDir.path, 'cover.png'));
      Process.runSync('ffmpeg', [
        '-y',
        '-v',
        'error',
        '-f',
        'lavfi',
        '-i',
        'color=c=orange:s=16x16:d=0.1',
        '-frames:v',
        '1',
        coverPng.path,
      ]);
    });

    tearDownAll(() {
      if (ffmpegAvailable && tmpDir.existsSync()) {
        tmpDir.deleteSync(recursive: true);
      }
    });

    test('MP3 read/write updates TBPM without duplicates, removes tag, embeds cover', () async {
      final mp3 = File(p.join(tmpDir.path, 'track.mp3'));
      final mk = await Process.run('ffmpeg', [
        '-y',
        '-v',
        'error',
        '-f',
        'lavfi',
        '-i',
        'anullsrc=r=44100:cl=stereo',
        '-t',
        '0.2',
        '-metadata',
        'title=Old Title',
        '-metadata',
        'artist=Old Artist',
        '-metadata',
        'genre=Rock',
        '-metadata',
        'TBPM=120',
        mp3.path,
      ]);
      expect(mk.exitCode, 0, reason: mk.stderr.toString());

      final before = await TrackMetadataService.readFileMetadata(
        mp3.path,
        ffmpegPathOverride: 'ffmpeg',
      );
      expect(before.valueOf('title'), 'Old Title');
      expect(before.valueOf('bpm'), '120');
      expect(before.originalKeys['bpm'], 'TBPM');
      expect(before.hasEmbeddedCover, isFalse);

      final writeRes = await TrackMetadataService.writeFileMetadata(
        filePath: mp3.path,
        tagsToSet: const {'title': 'New Title', 'bpm': '136', 'album_artist': 'Various'},
        tagsToRemove: const {'genre'},
        originalKeys: before.originalKeys,
        coverImageFile: coverPng,
        ffmpegPathOverride: 'ffmpeg',
      );
      expect(writeRes.success, isTrue, reason: writeRes.error);
      expect(writeRes.warning, isNull);

      final after = await TrackMetadataService.readFileMetadata(
        mp3.path,
        ffmpegPathOverride: 'ffmpeg',
      );
      expect(after.valueOf('title'), 'New Title');
      expect(after.valueOf('artist'), 'Old Artist'); // preserved
      expect(after.valueOf('bpm'), '136');
      expect(after.valueOf('genre'), isNull); // removed
      expect(after.valueOf('album_artist'), 'Various');
      expect(after.hasEmbeddedCover, isTrue);

      // Verify extraction works on the embedded cover.
      final extractDir = await Directory.systemTemp.createTemp('ot_extract_');
      addTearDown(() => extractDir.deleteSync(recursive: true));
      final extracted = await TrackMetadataService.extractEmbeddedCover(
        mp3.path,
        extractDir,
        ffmpegPathOverride: 'ffmpeg',
      );
      expect(extracted, isNotNull);
      expect(await extracted!.length(), greaterThan(0));
    }, skip: !ffmpegAvailable);

    test('FLAC read/write tags and embed cover', () async {
      final flac = File(p.join(tmpDir.path, 'track.flac'));
      final mk = await Process.run('ffmpeg', [
        '-y',
        '-v',
        'error',
        '-f',
        'lavfi',
        '-i',
        'anullsrc=r=44100:cl=stereo',
        '-t',
        '0.2',
        '-metadata',
        'title=Flac Orig',
        flac.path,
      ]);
      expect(mk.exitCode, 0);

      final writeRes = await TrackMetadataService.writeFileMetadata(
        filePath: flac.path,
        tagsToSet: const {'title': 'Flac Updated', 'date': '2025'},
        coverImageFile: coverPng,
        ffmpegPathOverride: 'ffmpeg',
      );
      expect(writeRes.success, isTrue, reason: writeRes.error);

      final after = await TrackMetadataService.readFileMetadata(
        flac.path,
        ffmpegPathOverride: 'ffmpeg',
      );
      expect(after.valueOf('title'), 'Flac Updated');
      expect(after.valueOf('date'), '2025');
      expect(after.hasEmbeddedCover, isTrue);
    }, skip: !ffmpegAvailable);

    test('OGG writes stream metadata and warns when cover art is requested', () async {
      final ogg = File(p.join(tmpDir.path, 'track.ogg'));
      final mk = await Process.run('ffmpeg', [
        '-y',
        '-v',
        'error',
        '-f',
        'lavfi',
        '-i',
        'anullsrc=r=48000:cl=stereo',
        '-t',
        '0.2',
        '-c:a',
        'libvorbis',
        '-metadata:s:a:0',
        'title=Ogg Orig',
        ogg.path,
      ]);
      if (mk.exitCode != 0) return; // Skip if libvorbis not compiled in.

      final writeRes = await TrackMetadataService.writeFileMetadata(
        filePath: ogg.path,
        tagsToSet: const {'title': 'Ogg Updated', 'genre': 'Jazz'},
        coverImageFile: coverPng,
        ffmpegPathOverride: 'ffmpeg',
      );
      expect(writeRes.success, isTrue, reason: writeRes.error);
      expect(writeRes.warning, isNotNull);

      final after = await TrackMetadataService.readFileMetadata(
        ogg.path,
        ffmpegPathOverride: 'ffmpeg',
      );
      expect(after.valueOf('title'), 'Ogg Updated');
      expect(after.valueOf('genre'), 'Jazz');
    }, skip: !ffmpegAvailable);

    test('Raw AAC fails cleanly without modifying the file', () async {
      final aac = File(p.join(tmpDir.path, 'raw.aac'))..writeAsBytesSync([1, 2, 3]);
      final res = await TrackMetadataService.writeFileMetadata(
        filePath: aac.path,
        tagsToSet: const {'title': 'Nope'},
        ffmpegPathOverride: 'ffmpeg',
      );
      expect(res.success, isFalse);
      expect(res.error, contains('.aac'));
      expect(aac.readAsBytesSync(), [1, 2, 3]);
    });
  });
}
