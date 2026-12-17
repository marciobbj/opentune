import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:opentune/data/datasources/local_database.dart';
import 'package:opentune/presentation/providers/favorites_provider.dart';
import 'package:opentune/presentation/screens/library/library_screen.dart';
import 'package:opentune/presentation/screens/library/widgets/library_track_tile.dart';

class _FakeFavoritesNotifier extends FavoritesNotifier {
  _FakeFavoritesNotifier() : super();

  @override
  Future<void> refresh() async {
    state = {};
  }
}

void main() {
  late Directory tempDir;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempDir = await Directory.systemTemp.createTemp('ot_scroll_perf_test_');
    await databaseFactory.setDatabasesPath(tempDir.path);

    final db = await LocalDatabase.database;
    final batch = db.batch();
    final now = DateTime(2026, 4, 1);
    for (var i = 0; i < 1200; i++) {
      final padded = i.toString().padLeft(4, '0');
      final filePath = '${tempDir.path}/t_$padded.mp3';
      File(filePath).createSync();
      batch.insert('tracks', {
        'title': 'Track $padded',
        'artist': 'Artist $padded',
        'album': 'Album ${i % 20}',
        'filePath': filePath,
        'durationMs': 180000,
        'originalBpm': 120.0,
        'createdAt': now.add(Duration(seconds: i)).toIso8601String(),
        'updatedAt': now.add(Duration(seconds: i)).toIso8601String(),
      });
    }
    await batch.commit(noResult: true);
  });

  tearDownAll(() async {
    await LocalDatabase.close();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('LibraryScreen uses SliverFixedExtentList and stays O(1) when jumping across 1200 tracks', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1000, 700);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          favoritesProvider.overrideWith((ref) => _FakeFavoritesNotifier()),
        ],
        child: MaterialApp(
          theme: ThemeData.dark(),
          home: const LibraryScreen(),
        ),
      ),
    );

    for (var i = 0; i < 40; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      if (find.byType(SliverFixedExtentList).evaluate().isNotEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle();

    expect(find.byType(SliverFixedExtentList), findsOneWidget);
    final initialCount = find.byType(LibraryTrackTile).evaluate().length;
    expect(initialCount, greaterThan(0));
    expect(initialCount, lessThan(30));

    // Jump straight to near the bottom (index ~1100), mimicking scrollbar drag.
    final scrollView = tester.widget<CustomScrollView>(
      find.byType(CustomScrollView),
    );
    scrollView.controller!.jumpTo(LibraryTrackTile.itemExtent * 1100);
    await tester.pumpAndSettle();

    final afterJumpCount = find.byType(LibraryTrackTile).evaluate().length;
    expect(afterJumpCount, greaterThan(0));
    expect(afterJumpCount, lessThan(30));
  });
}
