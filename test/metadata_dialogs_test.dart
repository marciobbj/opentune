import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:opentune/core/utils/track_metadata_service.dart';
import 'package:opentune/domain/entities/track.dart';
import 'package:opentune/presentation/shared/copy_metadata_dialog.dart';
import 'package:opentune/presentation/shared/edit_track_dialog.dart';

Track _makeTrack({
  required int id,
  required String title,
  String artist = 'Artist',
  String album = 'Album',
  int? trackNumber,
  int? discNumber,
}) {
  final now = DateTime(2026, 1, 1);
  return Track(
    id: id,
    title: title,
    artist: artist,
    album: album,
    trackNumber: trackNumber,
    discNumber: discNumber,
    filePath: '/music/track_$id.mp3',
    duration: const Duration(minutes: 3),
    createdAt: now,
    updatedAt: now,
  );
}

Widget _wrap(Widget child) {
  return MaterialApp(
    theme: ThemeData.dark(),
    home: Scaffold(body: child),
  );
}

void main() {
  group('CopyMetadataDialog', () {
    testWidgets('does not load file metadata until expanded and returns cover art selection', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final target = _makeTrack(id: 1, title: 'Target Song', artist: 'Old', album: 'OldAlb');
      final source = _makeTrack(id: 2, title: 'Source Song', artist: 'New', album: 'NewAlb');
      var loadCalls = 0;
      CopyMetadataResult? result;

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                result = await showDialog<CopyMetadataResult>(
                  context: ctx,
                  builder: (_) => CopyMetadataDialog(
                    targetTrack: target,
                    allTracks: [target, source],
                    writeAvailabilityLoader: () async => const FileWriteAvailability(
                      supportedOnPlatform: true,
                      ffmpegAvailable: true,
                      ffmpegPath: 'ffmpeg',
                    ),
                    metadataLoader: (t) async {
                      loadCalls++;
                      return TrackFileMetadata(
                        tags: t.id == 1
                            ? const {'title': 'Target Song', 'genre': 'Rock'}
                            : const {'title': 'Source Song', 'genre': 'Jazz', 'date': '2024'},
                        format: 'mp3',
                        bitrate: 320000,
                        sampleRate: 44100,
                        hasEmbeddedCover: t.id == 2,
                      );
                    },
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Collapsed by default -> zero metadata loads.
      expect(loadCalls, 0);
      expect(find.text('Cover art'), findsOneWidget);

      // Copy button disabled until source track is selected.
      final copyBtnBefore = tester.widget<ElevatedButton>(
        find.widgetWithText(ElevatedButton, 'Copy'),
      );
      expect(copyBtnBefore.onPressed, isNull);

      // Enable Cover art chip and pick source track.
      await tester.tap(find.text('Cover art'));
      await tester.tap(find.text('Source Song'));
      await tester.pumpAndSettle();
      expect(loadCalls, 0);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Copy'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.sourceTrack.id, 2);
      expect(result!.copyArtist, isTrue);
      expect(result!.copyAlbum, isTrue);
      expect(result!.copyTitle, isFalse);
      expect(result!.copyCoverArt, isTrue);
      expect(result!.writeToFile, isFalse);
    });

    testWidgets('expands all file metadata and allows selecting extra tags when writeToFile is on', (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final target = _makeTrack(id: 1, title: 'Target Song');
      final source = _makeTrack(id: 2, title: 'Source Song');
      CopyMetadataResult? result;

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                result = await showDialog<CopyMetadataResult>(
                  context: ctx,
                  builder: (_) => CopyMetadataDialog(
                    targetTrack: target,
                    allTracks: [target, source],
                    writeAvailabilityLoader: () async => const FileWriteAvailability(
                      supportedOnPlatform: true,
                      ffmpegAvailable: true,
                      ffmpegPath: 'ffmpeg',
                    ),
                    metadataLoader: (t) async => TrackFileMetadata(
                      tags: t.id == 1
                          ? const {'title': 'Target Song', 'genre': 'Rock'}
                          : const {'title': 'Source Song', 'genre': 'Jazz', 'date': '2024'},
                      format: 'mp3',
                      bitrate: 320000,
                      sampleRate: 44100,
                      hasEmbeddedCover: t.id == 2,
                    ),
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Source Song'));
      await tester.tap(find.text('All file metadata'));
      await tester.pumpAndSettle();

      // Read-only while writeToFile is off (no checkboxes yet).
      expect(find.byType(Checkbox), findsNothing);
      expect(find.text('Genre'), findsOneWidget);

      // Enable "Also update audio file".
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      // Checkboxes appear for extra tags (date and genre).
      expect(find.byType(Checkbox), findsNWidgets(2));
      await tester.tap(find.text('Select all'));
      await tester.pumpAndSettle();

      await tester.tap(find.widgetWithText(ElevatedButton, 'Copy & write file'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.writeToFile, isTrue);
      expect(result!.extraTagsToCopy, {'date': '2024', 'genre': 'Jazz'});
    });

    testWidgets('disables write-to-file switch when unsupported on platform', (tester) async {
      final target = _makeTrack(id: 1, title: 'Target');
      final source = _makeTrack(id: 2, title: 'Source');

      await tester.pumpWidget(
        _wrap(
          CopyMetadataDialog(
            targetTrack: target,
            allTracks: [target, source],
            writeAvailabilityLoader: () async => const FileWriteAvailability(
              supportedOnPlatform: false,
              ffmpegAvailable: false,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final sw = tester.widget<Switch>(find.byType(Switch));
      expect(sw.onChanged, isNull);
      expect(find.textContaining('Not supported on this platform'), findsOneWidget);
    });
  });

  group('EditTrackDialog', () {
    testWidgets('lazy-loads metadata, shows library diff, and tracks edited/cleared extra tags', (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final track = _makeTrack(id: 1, title: 'DB Title', artist: 'Artist', album: 'Album');
      var loadCalls = 0;
      EditTrackResult? result;

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                result = await showDialog<EditTrackResult>(
                  context: ctx,
                  builder: (_) => EditTrackDialog(
                    track: track,
                    writeAvailabilityLoader: () async => const FileWriteAvailability(
                      supportedOnPlatform: true,
                      ffmpegAvailable: true,
                      ffmpegPath: 'ffmpeg',
                    ),
                    metadataLoader: (_) async {
                      loadCalls++;
                      return const TrackFileMetadata(
                        tags: {
                          'title': 'File Title',
                          'artist': 'Artist',
                          'album': 'Album',
                          'genre': 'Rock',
                          'bpm': '120',
                          'isrc': 'US12345',
                        },
                        originalKeys: {'bpm': 'TBPM', 'isrc': 'TSRC'},
                        format: 'mp3',
                        bitrate: 256000,
                        sampleRate: 44100,
                      );
                    },
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(loadCalls, 0);

      await tester.tap(find.text('All file metadata'));
      await tester.pumpAndSettle();
      expect(loadCalls, 1);

      expect(find.text('Differs from library:'), findsOneWidget);
      expect(find.textContaining('Title (in file): File Title'), findsOneWidget);
      expect(find.text('US12345'), findsOneWidget);

      // Enable write-to-file to unlock editing.
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      // Clear Genre and change BPM.
      final genreField = find.widgetWithText(TextField, 'Genre');
      await tester.ensureVisible(genreField);
      await tester.enterText(genreField, '');

      final bpmField = find.widgetWithText(TextField, 'BPM');
      await tester.ensureVisible(bpmField);
      await tester.enterText(bpmField, '140');

      await tester.tap(find.widgetWithText(ElevatedButton, 'Save & write file'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.writeToFile, isTrue);
      expect(result!.tagsToSet['title'], 'DB Title');
      expect(result!.tagsToSet['bpm'], '140');
      expect(result!.tagsToSet.containsKey('genre'), isFalse);
      expect(result!.tagsToRemove, contains('genre'));
    });

    testWidgets('allows manually setting and clearing Track # and Disc # without writing file', (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final track = _makeTrack(id: 1, title: 'Untagged Song', album: 'My Album');
      EditTrackResult? result;

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                result = await showDialog<EditTrackResult>(
                  context: ctx,
                  builder: (_) => EditTrackDialog(
                    track: track,
                    writeAvailabilityLoader: () async => const FileWriteAvailability(
                      supportedOnPlatform: false,
                      ffmpegAvailable: false,
                    ),
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextField, 'Track #'), '5');
      await tester.enterText(find.widgetWithText(TextField, 'Disc #'), '2');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.writeToFile, isFalse);
      expect(result!.updatedTrack.trackNumber, 5);
      expect(result!.updatedTrack.discNumber, 2);

      // Re-open with saved numbers and clear Track # back to null.
      final savedTrack = result!.updatedTrack;
      EditTrackResult? clearedResult;
      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                clearedResult = await showDialog<EditTrackResult>(
                  context: ctx,
                  builder: (_) => EditTrackDialog(
                    track: savedTrack,
                    writeAvailabilityLoader: () async => const FileWriteAvailability(
                      supportedOnPlatform: false,
                      ffmpegAvailable: false,
                    ),
                  ),
                );
              },
              child: const Text('Open2'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open2'));
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextField, 'Track #'), '');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Save'));
      await tester.pumpAndSettle();

      expect(clearedResult, isNotNull);
      expect(clearedResult!.updatedTrack.trackNumber, isNull);
      expect(clearedResult!.updatedTrack.discNumber, 2);
    });

    testWidgets('preserves /total when writing edited Track # to audio file', (tester) async {
      tester.view.physicalSize = const Size(1280, 1000);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final track = _makeTrack(
        id: 1,
        title: 'Song',
        trackNumber: 3,
        discNumber: 1,
      );
      EditTrackResult? result;

      await tester.pumpWidget(
        _wrap(
          Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () async {
                result = await showDialog<EditTrackResult>(
                  context: ctx,
                  builder: (_) => EditTrackDialog(
                    track: track,
                    writeAvailabilityLoader: () async => const FileWriteAvailability(
                      supportedOnPlatform: true,
                      ffmpegAvailable: true,
                      ffmpegPath: 'ffmpeg',
                    ),
                    metadataLoader: (_) async => const TrackFileMetadata(
                      tags: {
                        'title': 'Song',
                        'artist': 'Artist',
                        'album': 'Album',
                        'track': '3/12',
                        'disc': '1/2',
                      },
                      format: 'mp3',
                    ),
                  ),
                );
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();

      await tester.enterText(find.widgetWithText(TextField, 'Track #'), '7');
      await tester.enterText(find.widgetWithText(TextField, 'Disc #'), '');
      await tester.tap(find.widgetWithText(ElevatedButton, 'Save & write file'));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.updatedTrack.trackNumber, 7);
      expect(result!.updatedTrack.discNumber, isNull);
      expect(result!.tagsToSet['track'], '7/12');
      expect(result!.tagsToSet.containsKey('disc'), isFalse);
      expect(result!.tagsToRemove, contains('disc'));
    });
  });
}
