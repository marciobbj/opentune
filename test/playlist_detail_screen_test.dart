import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:opentune/data/datasources/local_database.dart';
import 'package:opentune/domain/entities/playlist.dart';
import 'package:opentune/domain/entities/track.dart';
import 'package:opentune/presentation/providers/favorites_provider.dart';
import 'package:opentune/presentation/screens/library/playlist_detail_screen.dart';

// Valid 1x1 transparent PNG
final _tinyPngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg==',
);

class _FakeFavoritesNotifier extends FavoritesNotifier {
  _FakeFavoritesNotifier() : super();

  @override
  Future<void> refresh() async {
    state = {};
  }
}

void main() {
  late Directory tempDir;
  late Playlist seededPlaylist;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempDir = await Directory.systemTemp.createTemp('opentune_pl_art_test_');
    await databaseFactory.setDatabasesPath(tempDir.path);

    final artFile = File('${tempDir.path}/cover.png')
      ..writeAsBytesSync(_tinyPngBytes);
    final now = DateTime(2026, 1, 1);

    final playlistId = await LocalDatabase.insertPlaylist(
      Playlist(
        name: 'Rehearsal Set',
        createdAt: now,
        updatedAt: now,
      ),
    );

    final trackWithArtId = await LocalDatabase.insertTrack(
      Track(
        title: 'Track With Cover',
        artist: 'Artist One',
        filePath: '${tempDir.path}/t1.mp3',
        albumArtPath: artFile.path,
        duration: const Duration(minutes: 3),
        createdAt: now,
        updatedAt: now,
      ),
    );

    final trackWithoutArtId = await LocalDatabase.insertTrack(
      Track(
        title: 'Track Without Cover',
        artist: 'Artist Two',
        filePath: '${tempDir.path}/t2.mp3',
        duration: const Duration(minutes: 4),
        createdAt: now,
        updatedAt: now,
      ),
    );

    await LocalDatabase.addTrackToPlaylist(playlistId, trackWithArtId);
    await LocalDatabase.addTrackToPlaylist(playlistId, trackWithoutArtId);

    final allPlaylists = await LocalDatabase.getAllPlaylists();
    seededPlaylist = allPlaylists.firstWhere((p) => p.id == playlistId);
  });

  tearDownAll(() async {
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets(
    'displays album art thumbnail for tracks with artwork and fallback icon otherwise',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            favoritesProvider.overrideWith((ref) => _FakeFavoritesNotifier()),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: PlaylistDetailScreen(playlist: seededPlaylist),
          ),
        ),
      );

      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (find.text('Track With Cover').evaluate().isNotEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();

      expect(find.text('Track With Cover'), findsOneWidget);
      expect(find.text('Track Without Cover'), findsOneWidget);

      // Track with album art renders an Image widget
      expect(find.byType(Image), findsOneWidget);
      // Track without album art renders the fallback music note icon inside the tile
      // (in addition to the track count header icon)
      expect(find.byIcon(Icons.music_note_rounded), findsNWidgets(2));
    },
  );
}
