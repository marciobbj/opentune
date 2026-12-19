import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;

import 'package:opentune/core/utils/share_image_generator.dart';
import 'package:opentune/domain/entities/album_group.dart';
import 'package:opentune/domain/entities/track.dart';
import 'package:opentune/presentation/screens/library/album_detail_screen.dart';

/// Minimal valid 1x1 PNG bytes for offline test artwork.
const _png1x1 = <int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x60, 0x60, 0xF8, 0x0F,
  0x00, 0x01, 0x04, 0x01, 0x00, 0x18, 0xDD, 0x8D, 0xB4, 0x00, 0x00, 0x00,
  0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];

Future<(int, int)> _readPngSize(File file) async {
  final bytes = file.readAsBytesSync();
  final codec = await ui.instantiateImageCodec(bytes);
  try {
    final frame = await codec.getNextFrame();
    try {
      return (frame.image.width, frame.image.height);
    } finally {
      frame.image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ShareImageGenerator', () {
    late Directory tmpDir;
    late File sampleArt;

    setUp(() {
      tmpDir = Directory.systemTemp.createTempSync('opentune_share_test_');
      sampleArt = File(p.join(tmpDir.path, 'cover.png'))
        ..writeAsBytesSync(_png1x1);
    });

    tearDown(() {
      if (tmpDir.existsSync()) {
        tmpDir.deleteSync(recursive: true);
      }
    });

    test('generate exports 1080x1920 PNG with art, album, waveform, and progress', () async {
      final out = await ShareImageGenerator.generate(
        trackTitle: 'A Urgência',
        artistName: 'Dead Fish',
        albumName: 'Zero e Um',
        albumArtPath: sampleArt.path,
        waveformData: const [0.2, 0.5, 0.9, 0.4, 0.7, 0.85, 0.3],
        duration: const Duration(minutes: 3, seconds: 4),
        position: const Duration(minutes: 1, seconds: 54),
        primaryColor: const Color(0xFF8B5CF6),
        outputDirOverride: tmpDir,
      );

      expect(out, isNotNull);
      expect(out!.existsSync(), isTrue);
      expect(out.lengthSync(), greaterThan(1000));
      final size = await _readPngSize(out);
      expect(size, (1080, 1920));
    });

    test('generate exports 1080x1920 PNG fallback without album art or waveform', () async {
      final out = await ShareImageGenerator.generate(
        trackTitle: 'Untitled Jam',
        artistName: 'Unknown Artist',
        outputDirOverride: tmpDir,
      );

      expect(out, isNotNull);
      expect(out!.existsSync(), isTrue);
      final size = await _readPngSize(out);
      expect(size, (1080, 1920));
    });

    test('generateAlbum exports 1080x1920 PNG with and without cover art', () async {
      final withArt = await ShareImageGenerator.generateAlbum(
        albumName: 'Malibu',
        artistName: 'Anderson .Paak',
        trackCount: 16,
        totalDuration: const Duration(hours: 1, minutes: 1),
        albumArtPath: sampleArt.path,
        primaryColor: const Color(0xFFFF6C08),
        outputDirOverride: tmpDir,
      );

      expect(withArt, isNotNull);
      expect(withArt!.existsSync(), isTrue);
      expect(await _readPngSize(withArt), (1080, 1920));

      final withoutArt = await ShareImageGenerator.generateAlbum(
        albumName: 'Acoustic Sessions',
        artistName: 'Studio Band',
        trackCount: 1,
        totalDuration: const Duration(minutes: 4),
        outputDirOverride: tmpDir,
      );

      expect(withoutArt, isNotNull);
      expect(withoutArt!.existsSync(), isTrue);
      expect(await _readPngSize(withoutArt), (1080, 1920));
    });
  });

  group('AlbumDetailView share button', () {
    AlbumGroup buildAlbum() {
      final now = DateTime(2026, 1, 1);
      final track = Track(
        id: 1,
        title: 'The Bird',
        artist: 'Anderson .Paak',
        album: 'Malibu',
        filePath: '/tmp/the_bird.flac',
        duration: const Duration(minutes: 3, seconds: 37),
        createdAt: now,
        updatedAt: now,
      );
      return AlbumGroup(
        key: 'malibu',
        name: 'Malibu',
        artist: 'Anderson .Paak',
        albumArtPath: null,
        tracks: [track],
        isUnknownAlbum: false,
      );
    }

    testWidgets('renders Share Album button and triggers callback', (tester) async {
      var shared = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: AlbumDetailView(
              album: buildAlbum(),
              favorites: const {},
              onBack: () {},
              onPlayAlbum: () {},
              onAddAlbumToQueue: () {},
              onShareAlbum: () => shared = true,
              onTapTrack: (_) {},
              onEnterSelectionMode: (_) {},
              onToggleTrackSelection: (_) {},
              onExitSelectionMode: () {},
              onSelectAll: () {},
              onDeselectAll: () {},
              onToggleFavorite: (_) {},
              onAddTrackToQueue: (_) {},
              onAddTrackToPlaylist: (_) {},
              onEditTrack: (_) {},
              onCopyMetadata: (_) {},
              onRemoveTrack: (_) {},
            ),
          ),
        ),
      );

      final shareBtn = find.byTooltip('Share Album');
      expect(shareBtn, findsOneWidget);

      await tester.tap(shareBtn);
      await tester.pump();
      expect(shared, isTrue);
    });

    testWidgets('hides Share Album button while in selection mode', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: AlbumDetailView(
              album: buildAlbum(),
              favorites: const {},
              isSelectionMode: true,
              selectedTrackIds: const {1},
              onBack: () {},
              onPlayAlbum: () {},
              onAddAlbumToQueue: () {},
              onShareAlbum: () {},
              onTapTrack: (_) {},
              onEnterSelectionMode: (_) {},
              onToggleTrackSelection: (_) {},
              onExitSelectionMode: () {},
              onSelectAll: () {},
              onDeselectAll: () {},
              onToggleFavorite: (_) {},
              onAddTrackToQueue: (_) {},
              onAddTrackToPlaylist: (_) {},
              onEditTrack: (_) {},
              onCopyMetadata: (_) {},
              onRemoveTrack: (_) {},
            ),
          ),
        ),
      );

      expect(find.byTooltip('Share Album'), findsNothing);
    });
  });
}
