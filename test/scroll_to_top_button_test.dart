import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:opentune/data/datasources/local_database.dart';
import 'package:opentune/domain/entities/track.dart';
import 'package:opentune/presentation/providers/favorites_provider.dart';
import 'package:opentune/presentation/screens/library/library_screen.dart';
import 'package:opentune/presentation/shared/scroll_to_top_button.dart';

class _FakeFavoritesNotifier extends FavoritesNotifier {
  _FakeFavoritesNotifier() : super();

  @override
  Future<void> refresh() async {
    state = {};
  }
}

void main() {
  testWidgets('ScrollToTopButton hides and ignores taps when not visible', (
    tester,
  ) async {
    var tapped = 0;

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: Scaffold(
          body: Center(
            child: ScrollToTopButton(
              visible: false,
              onPressed: () => tapped++,
            ),
          ),
        ),
      ),
    );

    final opacityHidden = tester.widget<AnimatedOpacity>(
      find.byType(AnimatedOpacity),
    );
    expect(opacityHidden.opacity, 0.0);
    await tester.tap(find.byType(ScrollToTopButton), warnIfMissed: false);
    expect(tapped, 0);

    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.light(),
        home: Scaffold(
          body: Center(
            child: ScrollToTopButton(
              visible: true,
              onPressed: () => tapped++,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final opacityShown = tester.widget<AnimatedOpacity>(
      find.byType(AnimatedOpacity),
    );
    expect(opacityShown.opacity, 1.0);
    await tester.tap(find.byTooltip('Back to top'));
    expect(tapped, 1);
  });

  group('LibraryScreen scroll-to-top integration', () {
    late Directory tempDir;

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      tempDir = await Directory.systemTemp.createTemp('ot_scroll_top_test_');
      await databaseFactory.setDatabasesPath(tempDir.path);

      final now = DateTime(2026, 3, 1);
      for (var i = 1; i <= 40; i++) {
        final f = File('${tempDir.path}/t_$i.mp3')..writeAsBytesSync([i]);
        await LocalDatabase.insertTrack(
          Track(
            title: 'Song ${i.toString().padLeft(2, '0')}',
            artist: 'Artist $i',
            filePath: f.path,
            duration: const Duration(minutes: 3),
            createdAt: now.add(Duration(seconds: i)),
            updatedAt: now.add(Duration(seconds: i)),
          ),
        );
      }
    });

    tearDownAll(() async {
      await LocalDatabase.close();
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    testWidgets('appears after scrolling down and returns to top on tap', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(900, 600);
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

      for (var i = 0; i < 30; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (find.byType(CustomScrollView).evaluate().isNotEmpty &&
            find.textContaining('Song ').evaluate().isNotEmpty) {
          break;
        }
      }
      await tester.pumpAndSettle();

      // Hidden initially at top
      expect(
        tester.widget<ScrollToTopButton>(find.byType(ScrollToTopButton)).visible,
        isFalse,
      );

      // Scroll down well past threshold (300px)
      await tester.drag(find.byType(CustomScrollView), const Offset(0, -1200));
      await tester.pumpAndSettle();

      expect(
        tester.widget<ScrollToTopButton>(find.byType(ScrollToTopButton)).visible,
        isTrue,
      );

      // Tap back-to-top button
      await tester.tap(find.byTooltip('Back to top'));
      await tester.pumpAndSettle();

      final scrollView = tester.widget<CustomScrollView>(
        find.byType(CustomScrollView),
      );
      expect(scrollView.controller!.offset, 0.0);
      expect(
        tester.widget<ScrollToTopButton>(find.byType(ScrollToTopButton)).visible,
        isFalse,
      );
    });
  });
}
