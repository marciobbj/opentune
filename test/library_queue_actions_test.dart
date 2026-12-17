import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:opentune/data/datasources/local_database.dart';
import 'package:opentune/domain/entities/track.dart';
import 'package:opentune/presentation/providers/favorites_provider.dart';
import 'package:opentune/presentation/providers/navigation_provider.dart';
import 'package:opentune/presentation/providers/player_provider.dart';
import 'package:opentune/presentation/screens/library/library_screen.dart';
import 'package:opentune/presentation/screens/player/widgets/queue_panel.dart';

class _FakePlayerNotifier extends StateNotifier<PlayerState>
    implements PlayerNotifier {
  final List<(List<Track>, bool)> addToQueueCalls = [];

  _FakePlayerNotifier([super.initial = const PlayerState()]);

  @override
  Future<void> addToQueue(List<Track> tracks, {bool autoPlay = true}) async {
    addToQueueCalls.add((List<Track>.from(tracks), autoPlay));
    if (tracks.isEmpty) return;

    if (state.queue.isEmpty) {
      if (state.currentTrack != null && state.isPlaying) {
        final combined = [state.currentTrack!, ...tracks];
        state = state.copyWith(
          queue: combined,
          queueIndex: 0,
          originalQueue: combined,
          isShuffled: false,
        );
        return;
      }
      state = state.copyWith(
        queue: List<Track>.from(tracks),
        queueIndex: 0,
        originalQueue: List<Track>.from(tracks),
        currentTrack: tracks.first,
      );
      return;
    }

    final baseOriginal = state.originalQueue.isEmpty
        ? List<Track>.from(state.queue)
        : List<Track>.from(state.originalQueue);
    state = state.copyWith(
      queue: [...state.queue, ...tracks],
      originalQueue: [...baseOriginal, ...tracks],
    );
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeFavoritesNotifier extends FavoritesNotifier {
  _FakeFavoritesNotifier() : super();

  @override
  Future<void> refresh() async {
    state = {};
  }
}

void main() {
  late Directory tempDbDir;
  late Track seededTrack;

  setUpAll(() async {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
    tempDbDir = await Directory.systemTemp.createTemp('opentune_queue_test_');
    await databaseFactory.setDatabasesPath(tempDbDir.path);

    final now = DateTime(2026, 1, 1);
    final audioFile = File('${tempDbDir.path}/bohemian_rhapsody.mp3')
      ..writeAsBytesSync([0]);
    final id = await LocalDatabase.insertTrack(
      Track(
        title: 'Bohemian Rhapsody',
        artist: 'Queen',
        album: 'A Night at the Opera',
        filePath: audioFile.path,
        duration: const Duration(minutes: 5, seconds: 55),
        createdAt: now,
        updatedAt: now,
      ),
    );
    seededTrack = (await LocalDatabase.getTrackById(id))!;
  });

  tearDownAll(() async {
    if (await tempDbDir.exists()) {
      await tempDbDir.delete(recursive: true);
    }
  });

  Widget buildLibraryTestApp(_FakePlayerNotifier fakePlayer) {
    return ProviderScope(
      overrides: [
        playerProvider.overrideWith((ref) => fakePlayer),
        favoritesProvider.overrideWith((ref) => _FakeFavoritesNotifier()),
      ],
      child: MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: const LibraryScreen(),
      ),
    );
  }

  Future<void> pumpLibraryScreen(
    WidgetTester tester,
    _FakePlayerNotifier fakePlayer,
  ) async {
    await tester.pumpWidget(buildLibraryTestApp(fakePlayer));
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      if (find.text('Bohemian Rhapsody').evaluate().isNotEmpty) {
        break;
      }
    }
    await tester.pumpAndSettle();
  }

  testWidgets('Show menu includes "Add to queue" and queues track without leaving Library', (
    tester,
  ) async {
    final fakePlayer = _FakePlayerNotifier();
    await pumpLibraryScreen(tester, fakePlayer);

    expect(find.text('Bohemian Rhapsody'), findsOneWidget);

    // Open the track's "Show menu" popup button
    final menuButton = find.byIcon(Icons.more_vert_rounded).last;
    await tester.tap(menuButton);
    await tester.pumpAndSettle();

    expect(find.text('Add to queue'), findsOneWidget);

    await tester.tap(find.text('Add to queue'));
    await tester.pumpAndSettle();

    expect(fakePlayer.addToQueueCalls, hasLength(1));
    expect(fakePlayer.addToQueueCalls.first.$1.single.id, seededTrack.id);
    expect(fakePlayer.addToQueueCalls.first.$2, isFalse);
    expect(find.text('Added "Bohemian Rhapsody" to queue'), findsOneWidget);

    // Stays on Library tab (index 0)
    final element = tester.element(find.byType(LibraryScreen));
    final container = ProviderScope.containerOf(element);
    expect(container.read(navigationProvider), 0);
  });

  testWidgets('Swiping right on a library track adds it to queue and keeps track in list', (
    tester,
  ) async {
    final fakePlayer = _FakePlayerNotifier();
    await pumpLibraryScreen(tester, fakePlayer);

    final trackFinder = find.text('Bohemian Rhapsody');
    expect(trackFinder, findsOneWidget);

    // Swipe right past threshold
    await tester.drag(trackFinder, const Offset(300, 0));
    await tester.pumpAndSettle();

    expect(fakePlayer.addToQueueCalls, hasLength(1));
    expect(fakePlayer.addToQueueCalls.first.$1.single.id, seededTrack.id);
    expect(fakePlayer.addToQueueCalls.first.$2, isFalse);

    // Track must remain in the library list after sliding back
    expect(find.text('Bohemian Rhapsody'), findsOneWidget);
    expect(find.text('Added "Bohemian Rhapsody" to queue'), findsOneWidget);
  });

  testWidgets('Swiping left on a library track does not add it to queue', (
    tester,
  ) async {
    final fakePlayer = _FakePlayerNotifier();
    await pumpLibraryScreen(tester, fakePlayer);

    final trackFinder = find.text('Bohemian Rhapsody');
    await tester.drag(trackFinder, const Offset(-300, 0));
    await tester.pumpAndSettle();

    expect(fakePlayer.addToQueueCalls, isEmpty);
  });

  testWidgets('Swiping right is disabled while in multi-selection mode', (
    tester,
  ) async {
    final fakePlayer = _FakePlayerNotifier();
    await pumpLibraryScreen(tester, fakePlayer);

    final trackFinder = find.text('Bohemian Rhapsody');
    await tester.longPress(trackFinder);
    await tester.pumpAndSettle();

    expect(find.text('1 selected'), findsOneWidget);

    await tester.drag(trackFinder, const Offset(300, 0));
    await tester.pumpAndSettle();

    expect(fakePlayer.addToQueueCalls, isEmpty);
  });

  testWidgets('QueuePanel renders cleanly when the same track is queued multiple times', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: SizedBox(
            width: 320,
            height: 600,
            child: QueuePanel(
              queue: [seededTrack, seededTrack],
              currentIndex: 0,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Bohemian Rhapsody'), findsNWidgets(2));
    expect(find.text('2 tracks'), findsOneWidget);
  });

  testWidgets('QueuePanel keeps title on a single line at narrow width (200px)', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(useMaterial3: true),
        home: Scaffold(
          body: SizedBox(
            width: 200,
            height: 600,
            child: QueuePanel(
              queue: List.filled(18, seededTrack),
              currentIndex: 0,
              isShuffled: true,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final titleFinder = find.text('Queue');
    final subtitleFinder = find.text('18 tracks · Shuffled');
    expect(titleFinder, findsOneWidget);
    expect(subtitleFinder, findsOneWidget);

    // At 200px compact mode puts actions on a second row so title stays single-line
    expect(tester.getSize(titleFinder).height, lessThan(28));
    expect(tester.getSize(subtitleFinder).height, lessThan(20));

    final titleY = tester.getCenter(titleFinder).dy;
    final shuffleY = tester.getCenter(find.byIcon(Icons.shuffle_rounded)).dy;
    expect(shuffleY, greaterThan(titleY));
  });
}
