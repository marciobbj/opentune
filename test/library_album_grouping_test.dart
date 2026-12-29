import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:opentune/data/datasources/local_database.dart';
import 'package:opentune/domain/entities/album_group.dart';
import 'package:opentune/domain/entities/track.dart';
import 'package:opentune/presentation/providers/favorites_provider.dart';
import 'package:opentune/presentation/providers/navigation_provider.dart';
import 'package:opentune/presentation/providers/player_provider.dart';
import 'package:opentune/presentation/screens/library/album_detail_screen.dart';
import 'package:opentune/presentation/screens/library/library_screen.dart';
import 'package:opentune/presentation/screens/library/playlist_detail_screen.dart';

class _FakePlayerNotifier extends StateNotifier<PlayerState>
    implements PlayerNotifier {
  final List<Track> loadTrackCalls = [];
  final List<(List<Track>, bool)> addToQueueCalls = [];
  final List<(List<Track>, int)> loadQueueCalls = [];

  _FakePlayerNotifier([super.initial = const PlayerState()]);

  @override
  Future<void> loadTrack(Track track, {bool startFromBeginning = false}) async {
    loadTrackCalls.add(track);
    state = state.copyWith(currentTrack: track);
  }

  @override
  Future<void> loadQueue(
    List<Track> queue, {
    int initialIndex = 0,
    int? playlistId,
    bool isFavoritesQueue = false,
    bool autoPlay = true,
  }) async {
    loadQueueCalls.add((List<Track>.from(queue), initialIndex));
    state = state.copyWith(
      queue: List<Track>.from(queue),
      queueIndex: initialIndex,
      originalQueue: List<Track>.from(queue),
      currentTrack: queue.isNotEmpty ? queue[initialIndex] : null,
    );
  }

  @override
  Future<void> addToQueue(List<Track> tracks, {bool autoPlay = true}) async {
    addToQueueCalls.add((List<Track>.from(tracks), autoPlay));
    state = state.copyWith(
      queue: [...state.queue, ...tracks],
      originalQueue: [...state.originalQueue, ...tracks],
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

/// Minimal host mirroring HomeScreen's IndexedStack + persistent NavigationBar.
class _TabHost extends ConsumerWidget {
  const _TabHost();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final currentIndex = ref.watch(navigationProvider);
    return Scaffold(
      body: IndexedStack(
        index: currentIndex,
        children: [
          const LibraryScreen(),
          Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () =>
                    ref.read(navigationProvider.notifier).state = 0,
                child: const Text('Back to Library'),
              ),
            ),
          ),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: currentIndex,
        onDestinationSelected: (i) =>
            ref.read(navigationProvider.notifier).state = i,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.library_music_outlined),
            label: 'Library',
          ),
          NavigationDestination(
            icon: Icon(Icons.play_circle_outline_rounded),
            label: 'Player',
          ),
        ],
      ),
    );
  }
}

void main() {
  group('AlbumGroup.groupTracks', () {
    final baseTime = DateTime(2026, 1, 1);

    Track makeTrack({
      required int id,
      required String title,
      required String artist,
      String album = '',
      int? trackNumber,
      int? discNumber,
      Duration duration = const Duration(minutes: 3),
      DateTime? createdAt,
    }) {
      final ts = createdAt ?? baseTime;
      return Track(
        id: id,
        title: title,
        artist: artist,
        album: album,
        trackNumber: trackNumber,
        discNumber: discNumber,
        filePath: '/tmp/track_$id.mp3',
        duration: duration,
        createdAt: ts,
        updatedAt: ts,
      );
    }

    test('groups tracks case-insensitively and places Unknown Album last', () {
      final tracks = [
        makeTrack(id: 1, title: 'Loose Track', artist: 'Solo', album: ''),
        makeTrack(
          id: 2,
          title: 'Bohemian Rhapsody',
          artist: 'Queen',
          album: 'A Night at the Opera',
        ),
        makeTrack(
          id: 3,
          title: 'Love of My Life',
          artist: 'Queen',
          album: ' a night at the opera ',
        ),
        makeTrack(
          id: 4,
          title: 'Come Together',
          artist: 'The Beatles',
          album: 'Abbey Road',
        ),
      ];

      final groups = AlbumGroup.groupTracks(tracks);
      expect(groups, hasLength(3));
      expect(groups[0].name, 'A Night at the Opera');
      expect(groups[0].trackCount, 2);
      expect(groups[0].artist, 'Queen');
      expect(groups[1].name, 'Abbey Road');
      expect(groups[1].trackCount, 1);
      expect(groups[2].name, AlbumGroup.unknownAlbumName);
      expect(groups[2].isUnknownAlbum, isTrue);
    });

    test('uses Various Artists only for true compilations without a main artist', () {
      final tracks = [
        makeTrack(
          id: 1,
          title: 'Hooked on a Feeling',
          artist: 'Blue Swede',
          album: 'Awesome Mix Vol. 1',
        ),
        makeTrack(
          id: 2,
          title: 'Come and Get Your Love',
          artist: 'Redbone',
          album: 'Awesome Mix Vol. 1',
        ),
        makeTrack(
          id: 3,
          title: 'Moonage Daydream',
          artist: 'David Bowie',
          album: 'Awesome Mix Vol. 1',
        ),
      ];

      final groups = AlbumGroup.groupTracks(tracks);
      expect(groups.single.artist, 'Various Artists');
      expect(groups.single.totalDuration, const Duration(minutes: 9));
    });

    test('resolves primary artist across featuring and collaboration tags', () {
      final tracks = [
        makeTrack(
          id: 1,
          title: 'HUMBLE.',
          artist: 'Kendrick Lamar',
          album: 'DAMN.',
        ),
        makeTrack(
          id: 2,
          title: 'LOYALTY.',
          artist: 'Kendrick Lamar feat. Rihanna',
          album: 'DAMN.',
        ),
        makeTrack(
          id: 3,
          title: 'XXX.',
          artist: 'Kendrick Lamar, U2',
          album: 'DAMN.',
        ),
        makeTrack(
          id: 4,
          title: 'One Kiss',
          artist: 'Calvin Harris, Dua Lipa',
          album: 'Funk Wav Bounces',
        ),
        makeTrack(
          id: 5,
          title: 'Promises',
          artist: 'Calvin Harris & Sam Smith',
          album: 'Funk Wav Bounces',
        ),
        makeTrack(
          id: 6,
          title: 'Bridge over Troubled Water',
          artist: 'Simon & Garfunkel',
          album: 'Bridge over Troubled Water',
        ),
        makeTrack(
          id: 7,
          title: 'The Boxer',
          artist: 'Simon & Garfunkel',
          album: 'Bridge over Troubled Water',
        ),
      ];

      final groups = AlbumGroup.groupTracks(
        tracks,
        sortField: AlbumSortField.title,
        ascending: true,
      );
      expect(groups, hasLength(3));
      expect(groups[0].name, 'Bridge over Troubled Water');
      expect(groups[0].artist, 'Simon & Garfunkel');
      expect(groups[1].name, 'DAMN.');
      expect(groups[1].artist, 'Kendrick Lamar');
      expect(groups[2].name, 'Funk Wav Bounces');
      expect(groups[2].artist, 'Calvin Harris');
    });

    test('resolves dominant main artist when most tracks belong to one artist', () {
      final tracks = [
        makeTrack(
          id: 1,
          title: 'Give Life Back to Music',
          artist: 'Daft Punk',
          album: 'Random Access Memories',
        ),
        makeTrack(
          id: 2,
          title: 'Instant Crush',
          artist: 'Daft Punk',
          album: 'Random Access Memories',
        ),
        makeTrack(
          id: 3,
          title: 'Giorgio by Moroder',
          artist: 'Giorgio Moroder',
          album: 'Random Access Memories',
        ),
      ];

      final groups = AlbumGroup.groupTracks(tracks);
      expect(groups.single.artist, 'Daft Punk');
    });

    test('sorts albums alphabetically by title keeping Unknown Album last', () {
      final tracks = [
        makeTrack(id: 1, title: 'Loose', artist: 'X', album: ''),
        makeTrack(id: 2, title: 'Z Track', artist: 'A', album: 'Zebra'),
        makeTrack(id: 3, title: 'A Track', artist: 'Z', album: 'Alpha'),
      ];

      final asc = AlbumGroup.groupTracks(
        tracks,
        sortField: AlbumSortField.title,
        ascending: true,
      );
      expect(asc.map((g) => g.name).toList(), [
        'Alpha',
        'Zebra',
        AlbumGroup.unknownAlbumName,
      ]);

      final desc = AlbumGroup.groupTracks(
        tracks,
        sortField: AlbumSortField.title,
        ascending: false,
      );
      expect(desc.map((g) => g.name).toList(), [
        'Zebra',
        'Alpha',
        AlbumGroup.unknownAlbumName,
      ]);
    });

    test('sorts by dateAdded descending using latest track timestamp', () {
      final tracks = [
        makeTrack(
          id: 1,
          title: 'Older Track',
          artist: 'Artist A',
          album: 'Older Album',
          createdAt: DateTime(2026, 1, 1),
        ),
        makeTrack(
          id: 2,
          title: 'Newer Track',
          artist: 'Artist B',
          album: 'Newer Album',
          createdAt: DateTime(2026, 5, 1),
        ),
      ];

      final groups = AlbumGroup.groupTracks(
        tracks,
        sortField: AlbumSortField.dateAdded,
        ascending: false,
      );
      expect(groups.first.name, 'Newer Album');
      expect(groups.last.name, 'Older Album');
    });

    test('orders album tracks by discNumber then trackNumber with unnumbered tracks last', () {
      final tracks = [
        makeTrack(
          id: 1,
          title: 'Zebra Opening',
          artist: 'Band',
          album: 'Concept',
          trackNumber: 1,
        ),
        makeTrack(
          id: 2,
          title: 'Alpha Finale',
          artist: 'Band',
          album: 'Concept',
          trackNumber: 3,
        ),
        makeTrack(
          id: 3,
          title: 'Middle Song',
          artist: 'Band',
          album: 'Concept',
          trackNumber: 2,
        ),
        makeTrack(
          id: 4,
          title: 'Bonus Track',
          artist: 'Band',
          album: 'Concept',
        ),
      ];

      final group = AlbumGroup.groupTracks(tracks).single;
      expect(group.hasTrackNumbers, isTrue);
      expect(group.isMultiDisc, isFalse);
      expect(group.tracks.map((t) => t.title).toList(), [
        'Zebra Opening',
        'Middle Song',
        'Alpha Finale',
        'Bonus Track',
      ]);
      expect(group.formatTrackNumberLabel(group.tracks[0]), '1');
      expect(group.formatTrackNumberLabel(group.tracks[1]), '2');
      expect(group.formatTrackNumberLabel(group.tracks[2]), '3');
      expect(group.formatTrackNumberLabel(group.tracks[3]), isNull);
    });

    test('orders multi-disc albums by disc then track and formats disc.track labels', () {
      final tracks = [
        makeTrack(
          id: 1,
          title: 'Disc 2 Track 1',
          artist: 'Pink Floyd',
          album: 'The Wall',
          discNumber: 2,
          trackNumber: 1,
        ),
        makeTrack(
          id: 2,
          title: 'Disc 1 Track 2',
          artist: 'Pink Floyd',
          album: 'The Wall',
          discNumber: 1,
          trackNumber: 2,
        ),
        makeTrack(
          id: 3,
          title: 'Disc 1 Track 1',
          artist: 'Pink Floyd',
          album: 'The Wall',
          trackNumber: 1,
        ),
      ];

      final group = AlbumGroup.groupTracks(tracks).single;
      expect(group.isMultiDisc, isTrue);
      expect(group.tracks.map((t) => t.title).toList(), [
        'Disc 1 Track 1',
        'Disc 1 Track 2',
        'Disc 2 Track 1',
      ]);
      expect(group.formatTrackNumberLabel(group.tracks[0]), '1.1');
      expect(group.formatTrackNumberLabel(group.tracks[1]), '1.2');
      expect(group.formatTrackNumberLabel(group.tracks[2]), '2.1');
    });

    test('formats total duration cleanly', () {
      expect(AlbumGroup.formatTotalDuration(Duration.zero), '');
      expect(
        AlbumGroup.formatTotalDuration(const Duration(seconds: 45)),
        '45s',
      );
      expect(
        AlbumGroup.formatTotalDuration(const Duration(minutes: 42)),
        '42m',
      );
      expect(
        AlbumGroup.formatTotalDuration(const Duration(hours: 1, minutes: 15)),
        '1h 15m',
      );
    });

    test('collectDistinctAlbumArtPaths deduplicates by album across per-track art files', () {
      final tracks = [
        makeTrack(id: 1, title: 'A1', artist: 'Art1', album: 'Album A')
            .copyWith(albumArtPath: '/art/hash_a1.jpg'),
        makeTrack(id: 2, title: 'A2', artist: 'Art1', album: 'Album A')
            .copyWith(albumArtPath: '/art/hash_a2.jpg'),
        makeTrack(id: 3, title: 'B1', artist: 'Art2', album: 'Album B'),
        makeTrack(id: 4, title: 'B2', artist: 'Art2', album: ' album b ')
            .copyWith(albumArtPath: '/art/hash_b2.jpg'),
        makeTrack(id: 5, title: 'C1', artist: 'Art3', album: 'Album C')
            .copyWith(albumArtPath: '/art/hash_c1.jpg'),
        makeTrack(id: 6, title: 'D1', artist: 'Art4', album: 'Album D')
            .copyWith(albumArtPath: '/art/hash_d1.jpg'),
        makeTrack(id: 7, title: 'E1', artist: 'Art5', album: 'Album E')
            .copyWith(albumArtPath: '/art/hash_e1.jpg'),
      ];

      final paths = AlbumGroup.collectDistinctAlbumArtPaths(
        tracks,
        fileExists: (_) => true,
      );

      expect(paths, [
        '/art/hash_a1.jpg',
        '/art/hash_b2.jpg',
        '/art/hash_c1.jpg',
        '/art/hash_d1.jpg',
      ]);
    });

    test('collectDistinctAlbumArtPaths deduplicates identical image files across different albums', () async {
      final dir = await Directory.systemTemp.createTemp('opentune_art_fp_');
      try {
        final cover1a = File('${dir.path}/cover1a.png')
          ..writeAsBytesSync([1, 2, 3, 4, 5]);
        final cover1b = File('${dir.path}/cover1b.png')
          ..writeAsBytesSync([1, 2, 3, 4, 5]);
        final cover2 = File('${dir.path}/cover2.png')
          ..writeAsBytesSync([9, 8, 7, 6, 5]);

        final tracks = [
          makeTrack(id: 1, title: 'T1', artist: 'A1', album: 'Primary Colours')
              .copyWith(albumArtPath: cover1a.path),
          makeTrack(
            id: 2,
            title: 'T2',
            artist: 'A2',
            album: 'Primary Colours (Deluxe)',
          ).copyWith(albumArtPath: cover1b.path),
          makeTrack(id: 3, title: 'T3', artist: 'A3', album: 'Another Album')
              .copyWith(albumArtPath: cover2.path),
        ];

        final paths = AlbumGroup.collectDistinctAlbumArtPaths(tracks);
        expect(paths, [cover1a.path, cover2.path]);
      } finally {
        await dir.delete(recursive: true);
      }
    });

    test('collectVisuallyDistinctAlbumArtPaths deduplicates visually similar re-encoded covers', () async {
      // Simulate two re-encoded versions of the same white cover (diff <= 3/255)
      // vs a completely different dark red cover.
      final whiteCoverA = Uint8List.fromList(
        List<int>.generate(8 * 8 * 4, (i) => i % 4 == 3 ? 255 : 240),
      );
      final whiteCoverB = Uint8List.fromList(
        List<int>.generate(8 * 8 * 4, (i) => i % 4 == 3 ? 255 : 237),
      );
      final darkRedCover = Uint8List.fromList(
        List<int>.generate(8 * 8 * 4, (i) {
          return switch (i % 4) {
            0 => 140,
            1 => 20,
            2 => 20,
            _ => 255,
          };
        }),
      );

      final sigs = <String, Uint8List>{
        '/art/white_a.png': whiteCoverA,
        '/art/white_b.png': whiteCoverB,
        '/art/red.png': darkRedCover,
      };

      final tracks = [
        makeTrack(id: 1, title: 'T1', artist: 'A1', album: 'Alb 1')
            .copyWith(albumArtPath: '/art/white_a.png'),
        makeTrack(id: 2, title: 'T2', artist: 'A2', album: 'Alb 2')
            .copyWith(albumArtPath: '/art/white_b.png'),
        makeTrack(id: 3, title: 'T3', artist: 'A3', album: 'Alb 3')
            .copyWith(albumArtPath: '/art/red.png'),
      ];

      final paths = await AlbumGroup.collectVisuallyDistinctAlbumArtPaths(
        tracks,
        signatureLoader: (path) async => sigs[path],
      );

      expect(paths, ['/art/white_a.png', '/art/red.png']);
    });
  });

  group('LibraryScreen album grouping UI', () {
    late Directory tempDbDir;

    setUpAll(() async {
      sqfliteFfiInit();
      databaseFactory = databaseFactoryFfi;
      tempDbDir = await Directory.systemTemp.createTemp(
        'opentune_album_group_test_',
      );
      await databaseFactory.setDatabasesPath(tempDbDir.path);

      final now = DateTime(2026, 1, 1);
      final files = [
        (
          'bohemian.mp3',
          'Bohemian Rhapsody',
          'Queen',
          'A Night at the Opera',
          11,
        ),
        ('love.mp3', 'Love of My Life', 'Queen', 'A Night at the Opera', 9),
        ('abbey.mp3', 'Come Together', 'The Beatles', 'Abbey Road', null),
      ];
      for (final (filename, title, artist, album, trackNum) in files) {
        final f = File('${tempDbDir.path}/$filename')..writeAsBytesSync([0]);
        await LocalDatabase.insertTrack(
          Track(
            title: title,
            artist: artist,
            album: album,
            trackNumber: trackNum,
            filePath: f.path,
            duration: const Duration(minutes: 4),
            createdAt: now,
            updatedAt: now,
          ),
        );
      }
    });

    setUp(() {
      SharedPreferences.setMockInitialValues({});
    });

    tearDownAll(() async {
      if (await tempDbDir.exists()) {
        await tempDbDir.delete(recursive: true);
      }
    });

    Future<void> pumpHost(
      WidgetTester tester,
      _FakePlayerNotifier fakePlayer,
    ) async {
      tester.view.physicalSize = const Size(900, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            playerProvider.overrideWith((ref) => fakePlayer),
            favoritesProvider.overrideWith((ref) => _FakeFavoritesNotifier()),
          ],
          child: MaterialApp(
            theme: ThemeData.dark(useMaterial3: true),
            home: const _TabHost(),
          ),
        ),
      );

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

    testWidgets(
      'shows Date Added, Title, and Artist sort chips in Albums mode, keeps bottom nav visible, and preserves opened album when returning from Player',
      (tester) async {
        final fakePlayer = _FakePlayerNotifier();
        await pumpHost(tester, fakePlayer);

        // Initially in Tracks mode: all 4 track sort chips are shown
        expect(find.text('ALL TRACKS'), findsOneWidget);
        // Track numbers are NOT shown in the flat Tracks list
        expect(find.text('11'), findsNothing);
        expect(find.text('9'), findsNothing);
        expect(find.widgetWithText(ChoiceChip, 'Date Added'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Title'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Artist'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Album'), findsOneWidget);

        // Switch to Albums mode
        await tester.tap(find.text('Albums'));
        await tester.pumpAndSettle();

        expect(find.text('ALBUMS'), findsOneWidget);
        // Date Added, Title, and Artist sort chips exist in Albums mode
        expect(find.widgetWithText(ChoiceChip, 'Date Added'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Title'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Artist'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Album'), findsNothing);

        expect(find.text('A Night at the Opera'), findsOneWidget);
        expect(find.text('Abbey Road'), findsOneWidget);
        expect(find.text('2 tracks · 8m'), findsOneWidget);

        // Open "A Night at the Opera" album in-tab
        await tester.ensureVisible(find.text('A Night at the Opera'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('A Night at the Opera'));
        await tester.pumpAndSettle();

        expect(find.byType(AlbumDetailView), findsOneWidget);
        // Bottom NavigationBar stays visible (not covered by a full-screen route)
        expect(find.byType(NavigationBar), findsOneWidget);
        expect(find.text('Bohemian Rhapsody'), findsOneWidget);
        expect(find.text('Love of My Life'), findsOneWidget);
        // Track numbers ARE shown in AlbumDetailView and ordered 9 -> 11
        expect(find.text('9'), findsOneWidget);
        expect(find.text('11'), findsOneWidget);
        expect(
          tester.getTopLeft(find.text('Love of My Life')).dy,
          lessThan(tester.getTopLeft(find.text('Bohemian Rhapsody')).dy),
        );
        expect(find.text('Come Together'), findsNothing);

        // Swipe right on a track inside AlbumDetailView adds it to queue
        await tester.drag(find.text('Bohemian Rhapsody'), const Offset(300, 0));
        await tester.pumpAndSettle();

        expect(fakePlayer.addToQueueCalls, hasLength(1));
        expect(
          fakePlayer.addToQueueCalls.first.$1.single.title,
          'Bohemian Rhapsody',
        );
        expect(fakePlayer.addToQueueCalls.first.$2, isFalse);

        // Tap "Add to Queue" button in album header
        await tester.tap(find.text('Add to Queue').first);
        await tester.pumpAndSettle();

        expect(fakePlayer.addToQueueCalls, hasLength(2));
        expect(fakePlayer.addToQueueCalls.last.$1, hasLength(2));

        // Tap a track -> opens track in Player WITHOUT modifying the queue
        await tester.tap(find.text('Love of My Life'));
        await tester.pumpAndSettle();

        expect(fakePlayer.loadTrackCalls, hasLength(1));
        expect(fakePlayer.loadTrackCalls.single.title, 'Love of My Life');
        expect(fakePlayer.loadQueueCalls, isEmpty);
        expect(fakePlayer.addToQueueCalls, hasLength(2));
        expect(find.text('Back to Library'), findsOneWidget);

        // Press Back in Player -> returns to the EXACT same opened album!
        await tester.tap(find.text('Back to Library'));
        await tester.pumpAndSettle();

        expect(find.byType(AlbumDetailView), findsOneWidget);
        expect(find.text('Bohemian Rhapsody'), findsOneWidget);
        expect(find.text('Love of My Life'), findsOneWidget);

        // Explicit "Play" button loads the full album queue
        await tester.tap(find.text('Play'));
        await tester.pumpAndSettle();

        expect(fakePlayer.loadQueueCalls, hasLength(1));
        expect(fakePlayer.loadQueueCalls.first.$1, hasLength(2));
        expect(fakePlayer.loadQueueCalls.first.$2, 0);

        await tester.tap(find.text('Back to Library'));
        await tester.pumpAndSettle();

        // Tap "Albums" back button inside AlbumDetailView -> slides back to albums list
        await tester.tap(find.text('Albums'));
        await tester.pumpAndSettle();

        expect(find.byType(AlbumDetailView), findsNothing);
        expect(find.text('A Night at the Opera'), findsOneWidget);
        expect(find.text('Abbey Road'), findsOneWidget);
      },
    );

    testWidgets('switching back from Albums to Tracks restores flat list', (
      tester,
    ) async {
      final fakePlayer = _FakePlayerNotifier();
      await pumpHost(tester, fakePlayer);

      await tester.tap(find.text('Albums'));
      await tester.pumpAndSettle();
      expect(find.text('A Night at the Opera'), findsOneWidget);

      await tester.tap(find.text('Tracks'));
      await tester.pumpAndSettle();
      expect(find.text('ALL TRACKS'), findsOneWidget);
      expect(find.text('Bohemian Rhapsody'), findsOneWidget);
    });

    testWidgets(
      'supports multi-selection inside an album and bulk adding to a playlist',
      (tester) async {
        final fakePlayer = _FakePlayerNotifier();
        await pumpHost(tester, fakePlayer);

        await tester.tap(find.text('Albums'));
        await tester.pumpAndSettle();

        await tester.tap(find.text('A Night at the Opera'));
        await tester.pumpAndSettle();

        // Long-press a track to enter multi-selection mode
        await tester.longPress(find.text('Bohemian Rhapsody'));
        await tester.pumpAndSettle();

        expect(find.text('1 selected'), findsOneWidget);
        expect(find.text('Playlist'), findsOneWidget);

        // "All" selects only the 2 tracks of this album (not Abbey Road's track)
        await tester.tap(find.text('All'));
        await tester.pumpAndSettle();

        expect(find.text('2 selected'), findsOneWidget);
        expect(find.text('None'), findsOneWidget);

        // Open bulk "Playlist" sheet
        await tester.tap(find.text('Playlist'));
        await tester.pumpAndSettle();

        expect(find.text('Add 2 tracks to playlist'), findsOneWidget);
      },
    );

    testWidgets(
      'Playlists tab lists playlists with search/sort and opens PlaylistDetailScreen in-tab',
      (tester) async {
        final fakePlayer = _FakePlayerNotifier();
        await pumpHost(tester, fakePlayer);

        // Switch to Playlists mode
        await tester.tap(find.text('Playlists'));
        await tester.pumpAndSettle();

        expect(find.text('PLAYLISTS'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Recent'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Title'), findsOneWidget);
        expect(find.widgetWithText(ChoiceChip, 'Track Count'), findsOneWidget);
        expect(find.text('Favorites'), findsOneWidget);

        // Open Favorites playlist in-tab (bottom NavigationBar stays visible)
        await tester.tap(find.text('Favorites'));
        await tester.pump();
        for (var i = 0; i < 20; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pump();
          if (find.byType(CircularProgressIndicator).evaluate().isEmpty) {
            break;
          }
        }
        await tester.pumpAndSettle();

        expect(find.byType(PlaylistDetailScreen), findsOneWidget);
        expect(find.byType(NavigationBar), findsOneWidget);
      },
    );
  });
}
