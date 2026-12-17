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
import 'package:opentune/presentation/shared/playlist_art_mosaic.dart';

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

      // Track with album art renders an Image widget (plus one inside the full-bleed banner)
      expect(find.byType(PlaylistArtMosaic), findsOneWidget);
      expect(find.byType(Image), findsNWidgets(2));
      // Track without album art renders the fallback music note icon inside the tile
      expect(find.byIcon(Icons.music_note_rounded), findsOneWidget);
      // Banner shows eyebrow label, track count, and formatted total duration
      expect(find.text('PLAYLIST'), findsOneWidget);
      expect(find.text('2 tracks \u00b7 7m'), findsOneWidget);
      expect(find.byIcon(Icons.folder_rounded), findsNothing);
    },
  );

  testWidgets(
    'uses dark ink text and back button over playlist banner in light mode',
    (tester) async {
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            favoritesProvider.overrideWith((ref) => _FakeFavoritesNotifier()),
          ],
          child: MaterialApp(
            theme: ThemeData.light(useMaterial3: true),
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

      final titleWidget = tester.widget<Text>(find.text('Rehearsal Set').first);
      expect(titleWidget.style?.color, const Color(0xFF0F172A));

      final backIcon = tester.widget<Icon>(find.byIcon(Icons.arrow_back_rounded));
      expect(backIcon.color, const Color(0xFF0F172A));
    },
  );

  testWidgets(
    'supports multi-selecting tracks and removing them in bulk while keeping them in library',
    (tester) async {
      final now = DateTime(2026, 1, 2);
      late int t1;
      late int t2;
      late int t3;
      late Playlist bulkPlaylist;

      await tester.runAsync(() async {
        final bulkPlaylistId = await LocalDatabase.insertPlaylist(
          Playlist(
            name: 'Bulk Remove Set',
            createdAt: now,
            updatedAt: now,
          ),
        );

        t1 = await LocalDatabase.insertTrack(
          Track(
            title: 'Bulk Track A',
            artist: 'Artist A',
            filePath: '${tempDir.path}/bulk_a.mp3',
            duration: const Duration(minutes: 2),
            createdAt: now,
            updatedAt: now,
          ),
        );
        t2 = await LocalDatabase.insertTrack(
          Track(
            title: 'Bulk Track B',
            artist: 'Artist B',
            filePath: '${tempDir.path}/bulk_b.mp3',
            duration: const Duration(minutes: 2),
            createdAt: now,
            updatedAt: now,
          ),
        );
        t3 = await LocalDatabase.insertTrack(
          Track(
            title: 'Bulk Track C',
            artist: 'Artist C',
            filePath: '${tempDir.path}/bulk_c.mp3',
            duration: const Duration(minutes: 2),
            createdAt: now,
            updatedAt: now,
          ),
        );

        await LocalDatabase.addTrackToPlaylist(bulkPlaylistId, t1);
        await LocalDatabase.addTrackToPlaylist(bulkPlaylistId, t2);
        await LocalDatabase.addTrackToPlaylist(bulkPlaylistId, t3);

        final playlists = await LocalDatabase.getAllPlaylists();
        bulkPlaylist = playlists.firstWhere((p) => p.id == bulkPlaylistId);
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            favoritesProvider.overrideWith((ref) => _FakeFavoritesNotifier()),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: PlaylistDetailScreen(playlist: bulkPlaylist),
          ),
        ),
      );

      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (find.text('Bulk Track A').evaluate().isNotEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();

      // Enter selection mode via the Select button
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      expect(find.text('0 selected'), findsOneWidget);

      // Select two tracks
      await tester.tap(find.text('Bulk Track A'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bulk Track C'));
      await tester.pumpAndSettle();

      expect(find.text('2 selected'), findsOneWidget);
      expect(find.text('Remove from playlist (2)'), findsOneWidget);

      // Tap bulk remove and confirm in dialog
      await tester.tap(find.text('Remove from playlist (2)'));
      await tester.pumpAndSettle();
      expect(find.text('Remove 2 tracks?'), findsOneWidget);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Remove'));
      await tester.pump();
      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (find.text('Bulk Track A').evaluate().isEmpty &&
            find.text('Bulk Track B').evaluate().isNotEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();

      // Only Track B should remain in the playlist
      expect(find.text('Bulk Track A'), findsNothing);
      expect(find.text('Bulk Track C'), findsNothing);
      expect(find.text('Bulk Track B'), findsOneWidget);

      // Selection mode exited automatically
      expect(find.text('2 selected'), findsNothing);

      // Removed tracks must still exist in the library database
      final allLibraryTracks = await tester.runAsync(
        () => LocalDatabase.getAllTracks(),
      );
      final libraryIds = allLibraryTracks!.map((t) => t.id).toSet();
      expect(libraryIds.containsAll([t1, t2, t3]), isTrue);

      // And long-press also enters selection mode directly with that track selected
      await tester.longPress(find.text('Bulk Track B'));
      await tester.pumpAndSettle();
      expect(find.text('1 selected'), findsOneWidget);
    },
  );
}
