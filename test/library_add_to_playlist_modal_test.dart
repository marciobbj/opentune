import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:opentune/data/datasources/local_database.dart';
import 'package:opentune/domain/entities/track.dart';
import 'package:opentune/presentation/providers/favorites_provider.dart';
import 'package:opentune/presentation/screens/library/library_screen.dart';

class _FakeFavoritesNotifier extends FavoritesNotifier {
  _FakeFavoritesNotifier() : super();

  @override
  Future<void> refresh() async {
    state = {};
  }
}

Future<void> _pumpUntilFound(
  WidgetTester tester,
  Finder finder, {
  int maxTries = 30,
}) async {
  for (var i = 0; i < maxTries; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pump();
    if (finder.evaluate().isNotEmpty) {
      return;
    }
  }
}

void main() {
  late Directory tempDir;
  late int track1Id;
  late int track2Id;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempDir = await Directory.systemTemp.createTemp(
      'opentune_add_to_pl_modal_test_',
    );
    await databaseFactory.setDatabasesPath(tempDir.path);

    final file1 = File('${tempDir.path}/song1.mp3')..writeAsBytesSync([0, 1]);
    final file2 = File('${tempDir.path}/song2.mp3')..writeAsBytesSync([0, 2]);
    final now = DateTime(2026, 2, 1);

    track1Id = await LocalDatabase.insertTrack(
      Track(
        title: 'Acoustic Intro',
        artist: 'Band One',
        album: 'First Album',
        filePath: file1.path,
        duration: const Duration(minutes: 3),
        createdAt: now,
        updatedAt: now,
      ),
    );
    track2Id = await LocalDatabase.insertTrack(
      Track(
        title: 'Electric Outro',
        artist: 'Band One',
        album: 'First Album',
        filePath: file2.path,
        duration: const Duration(minutes: 4),
        createdAt: now,
        updatedAt: now,
      ),
    );
  });

  tearDownAll(() async {
    await LocalDatabase.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets(
    'creates a new playlist directly from single-track Add to Playlist modal and adds the track',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            favoritesProvider.overrideWith((ref) => _FakeFavoritesNotifier()),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const LibraryScreen(),
          ),
        ),
      );

      await _pumpUntilFound(tester, find.text('Acoustic Intro'));
      await tester.pumpAndSettle();

      // Open the 3-dot menu of the first track and pick "Add to playlist"
      final moreButtons = find.byIcon(Icons.more_vert_rounded);
      await tester.tap(moreButtons.first);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add to playlist'));
      await tester.pumpAndSettle();

      expect(find.text('Add to Playlist'), findsOneWidget);
      final sheetNewPlaylist = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('New Playlist'),
      );
      expect(sheetNewPlaylist, findsOneWidget);

      // Create a new playlist right inside the modal
      await tester.tap(sheetNewPlaylist);
      await tester.pumpAndSettle();

      expect(find.text('Create & Add'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Playlist Name'),
        'Warmup Set',
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'Create & Add'));
      await tester.pump();
      await _pumpUntilFound(tester, find.text('Added to "Warmup Set"'));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();

      final playlists = await tester.runAsync(
        () => LocalDatabase.getAllPlaylists(),
      );
      final created = playlists!.firstWhere((p) => p.name == 'Warmup Set');
      expect(created.trackIds, contains(track1Id));
    },
  );

  testWidgets(
    'creates a new playlist directly from bulk Add to Playlist modal and adds all selected tracks',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            favoritesProvider.overrideWith((ref) => _FakeFavoritesNotifier()),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const LibraryScreen(),
          ),
        ),
      );

      await _pumpUntilFound(tester, find.text('Acoustic Intro'));
      await tester.pumpAndSettle();

      // Enter multi-selection mode via long-press on first track, then tap second
      await tester.longPress(find.text('Acoustic Intro'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Electric Outro'));
      await tester.pumpAndSettle();

      expect(find.text('2 selected'), findsOneWidget);

      // Tap "Playlist" in the floating selection action bar
      await tester.tap(find.text('Playlist'));
      await tester.pumpAndSettle();

      expect(find.text('Add 2 tracks to playlist'), findsOneWidget);
      final sheetNewPlaylist = find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('New Playlist'),
      );
      expect(sheetNewPlaylist, findsOneWidget);

      await tester.tap(sheetNewPlaylist);
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextField, 'Playlist Name'),
        'Full Show',
      );
      await tester.tap(find.widgetWithText(ElevatedButton, 'Create & Add'));
      await tester.pump();
      await _pumpUntilFound(
        tester,
        find.text('Added 2 tracks to "Full Show"'),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pump();

      // Selection mode should exit cleanly
      expect(find.text('2 selected'), findsNothing);

      final playlists = await tester.runAsync(
        () => LocalDatabase.getAllPlaylists(),
      );
      final created = playlists!.firstWhere((p) => p.name == 'Full Show');
      expect(created.trackIds, containsAll([track1Id, track2Id]));
    },
  );
}
