import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import 'package:opentune/core/utils/album_art_cache.dart';
import 'package:opentune/domain/entities/section.dart';
import 'package:opentune/domain/entities/track_settings.dart';
import 'package:opentune/domain/entities/waveform_style.dart';
import 'package:opentune/presentation/providers/player_provider.dart';
import 'package:opentune/presentation/providers/settings_provider.dart';
import 'package:opentune/presentation/screens/player/widgets/bottom_controls.dart';
import 'package:opentune/presentation/screens/player/widgets/top_bar.dart';
import 'package:opentune/presentation/screens/player/widgets/waveform_bars.dart';
import 'package:opentune/presentation/screens/player/widgets/waveform_view.dart';
import 'package:opentune/presentation/screens/settings/settings_screen.dart';

bool _hasFfmpeg() {
  try {
    return Process.runSync('ffmpeg', ['-version']).exitCode == 0;
  } catch (_) {
    return false;
  }
}

void main() {
  group('WaveformStyle enum & persistence', () {
    test('fromKey round-trips all styles and falls back to classic', () {
      for (final style in WaveformStyle.values) {
        expect(WaveformStyle.fromKey(style.key), style);
      }
      expect(WaveformStyle.fromKey(null), WaveformStyle.classic);
      expect(WaveformStyle.fromKey('unknown'), WaveformStyle.classic);
    });

    test('SettingsNotifier persists and restores waveformStyle', () async {
      SharedPreferences.setMockInitialValues({});
      final notifier = SettingsNotifier();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(notifier.state.waveformStyle, WaveformStyle.classic);

      await notifier.setWaveformStyle(WaveformStyle.ribbon);
      expect(notifier.state.waveformStyle, WaveformStyle.ribbon);

      final reloaded = SettingsNotifier();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(reloaded.state.waveformStyle, WaveformStyle.ribbon);
    });
  });

  group('resampleWaveformDual', () {
    test('handles empty, same-length, and downsampled inputs with rms <= peak', () {
      expect(resampleWaveformDual(const [], 10), isEmpty);
      expect(resampleWaveformDual(const [0.5], 0), isEmpty);

      final data = generateDemoWaveform(120);
      final same = resampleWaveformDual(data, 120);
      expect(same.length, 120);
      for (final pair in same) {
        expect(pair.rms, lessThanOrEqualTo(pair.peak));
      }

      final down = resampleWaveformDual(data, 30);
      expect(down.length, 30);
      for (final pair in down) {
        expect(pair.rms, lessThanOrEqualTo(pair.peak));
        expect(pair.peak, inInclusiveRange(0.0, 1.0));
      }
    });
  });

  group('WaveformPainter', () {
    test('paints all 5 styles without throwing and updates shouldRepaint', () {
      final data = generateDemoWaveform(100);
      final section = Section(
        id: 1,
        trackId: 1,
        label: 'Chorus',
        startTime: const Duration(seconds: 30),
        endTime: const Duration(seconds: 70),
        color: Colors.lightBlue,
      );

      for (final style in WaveformStyle.values) {
        for (final hasArt in [false, true]) {
          for (final isDark in [true, false]) {
            final recorder = ui.PictureRecorder();
            final canvas = Canvas(recorder);
            final painter = WaveformPainter(
              waveformData: data,
              progress: 0.62,
              duration: const Duration(minutes: 3),
              sections: [section],
              loopStart: const Duration(seconds: 20),
              loopEnd: const Duration(seconds: 90),
              loopEnabled: true,
              primaryColor: const Color(0xFFFF6C08),
              mutedColor: Colors.grey,
              inactiveColor: Colors.blueGrey,
              style: style,
              hasAlbumArt: hasArt,
              isDark: isDark,
            );
            painter.paint(canvas, const Size(420, 220));
            recorder.endRecording().dispose();
          }
        }
      }

      final base = WaveformPainter(
        waveformData: data,
        progress: 0.5,
        duration: const Duration(minutes: 3),
        sections: const [],
        primaryColor: Colors.orange,
        mutedColor: Colors.grey,
        inactiveColor: Colors.grey,
        style: WaveformStyle.classic,
      );
      final diffStyle = WaveformPainter(
        waveformData: data,
        progress: 0.5,
        duration: const Duration(minutes: 3),
        sections: const [],
        primaryColor: Colors.orange,
        mutedColor: Colors.grey,
        inactiveColor: Colors.grey,
        style: WaveformStyle.reflection,
      );
      expect(diffStyle.shouldRepaint(base), isTrue);
    });
  });

  group('AlbumArtCache', () {
    final hasFfmpeg = _hasFfmpeg();

    test('returns null for missing file or null path', () async {
      expect(await AlbumArtCache.resolveHighResCover(trackFilePath: null), isNull);
      expect(
        await AlbumArtCache.resolveHighResCover(
          trackFilePath: '/nonexistent/song.mp3',
        ),
        isNull,
      );
    });

    test('extracts and caches high-res cover from MP3 and returns null without cover', () async {
      final tmp = await Directory.systemTemp.createTemp('ot_hd_art_test_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      final cacheDir = Directory(p.join(tmp.path, 'cache'));

      final cover = File(p.join(tmp.path, 'cover.png'));
      final plainMp3 = File(p.join(tmp.path, 'plain.mp3'));
      final artMp3 = File(p.join(tmp.path, 'art.mp3'));

      expect(
        Process.runSync('ffmpeg', [
          '-y', '-v', 'error', '-f', 'lavfi', '-i', 'color=c=red:s=64x64:d=0.1',
          '-frames:v', '1', cover.path,
        ]).exitCode,
        0,
      );
      expect(
        Process.runSync('ffmpeg', [
          '-y', '-v', 'error', '-f', 'lavfi', '-i', 'anullsrc=r=44100:cl=stereo',
          '-t', '0.1', plainMp3.path,
        ]).exitCode,
        0,
      );
      expect(
        Process.runSync('ffmpeg', [
          '-y', '-v', 'error', '-i', plainMp3.path, '-i', cover.path,
          '-map', '0:a', '-map', '1:v', '-c', 'copy', '-id3v2_version', '3',
          '-disposition:v:0', 'attached_pic', artMp3.path,
        ]).exitCode,
        0,
      );

      final none = await AlbumArtCache.resolveHighResCover(
        trackFilePath: plainMp3.path,
        cacheDirOverride: cacheDir,
        ffmpegPathOverride: 'ffmpeg',
      );
      expect(none, isNull);

      final extracted = await AlbumArtCache.resolveHighResCover(
        trackFilePath: artMp3.path,
        cacheDirOverride: cacheDir,
        ffmpegPathOverride: 'ffmpeg',
      );
      expect(extracted, isNotNull);
      expect(File(extracted!).lengthSync(), greaterThan(0));

      // Second call hits the cached file directly.
      final again = await AlbumArtCache.resolveHighResCover(
        trackFilePath: artMp3.path,
        cacheDirOverride: cacheDir,
        ffmpegPathOverride: 'ffmpeg',
      );
      expect(again, extracted);
    }, skip: !hasFfmpeg);
  });

  group('SettingsScreen waveform style picker', () {
    testWidgets('opens picker showing all 5 styles and updates settingsProvider', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(1000, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      final container = ProviderContainer();
      addTearDown(container.dispose);

      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: ThemeData.dark(),
            home: const SettingsScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final tile = find.text('Waveform Style');
      await tester.ensureVisible(tile);
      expect(tile, findsOneWidget);

      await tester.tap(tile);
      await tester.pumpAndSettle();

      for (final style in WaveformStyle.values) {
        expect(find.text(style.label), findsWidgets);
      }

      await tester.tap(find.text(WaveformStyle.reflection.description));
      await tester.pumpAndSettle();

      expect(container.read(settingsProvider).waveformStyle, WaveformStyle.reflection);
    });
  });

  group('Player layout polish', () {
    testWidgets('WaveformView quick style button triggers callback without seeking and hover shows tooltip', (tester) async {
      var styleTapped = false;
      var seekCalled = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                height: 200,
                child: WaveformView(
                  waveformData: generateDemoWaveform(60),
                  progress: 0.25,
                  duration: const Duration(minutes: 4),
                  position: const Duration(minutes: 1),
                  onSeek: (_) => seekCalled = true,
                  onStylePickerTap: () => styleTapped = true,
                ),
              ),
            ),
          ),
        ),
      );

      // Hover near center (50% of 4:00 = 02:00)
      final gesture = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await gesture.addPointer(location: Offset.zero);
      addTearDown(gesture.removePointer);
      final center = tester.getCenter(find.byType(WaveformView));
      await gesture.moveTo(center);
      await tester.pump();
      expect(find.text('02:00'), findsOneWidget);

      // Tapping quick style button should not trigger seek
      await tester.tap(find.byIcon(Icons.graphic_eq_rounded));
      await tester.pump();
      expect(styleTapped, isTrue);
      expect(seekCalled, isFalse);
    });

    testWidgets('BottomControls hides Shuffle by default and omits noisy OFF labels', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          home: const Scaffold(
            body: BottomControls(
              tempo: 1.0,
              pitch: 0.0,
              loopEnabled: false,
              hasLoop: false,
            ),
          ),
        ),
      );

      expect(find.text('Tempo'), findsOneWidget);
      expect(find.text('Pitch'), findsOneWidget);
      expect(find.text('Sections'), findsOneWidget);
      expect(find.text('Loop'), findsOneWidget);
      expect(find.text('Shuffle'), findsNothing);
      expect(find.text('OFF'), findsNothing);
    });

    testWidgets(
      'WaveformView settles with no idle repeating ticker, no ImageFiltered blur, and isolates WaveformPainter in RepaintBoundary',
      (tester) async {
        final tmpDir = Directory.systemTemp.createTempSync('opentune_art_');
        addTearDown(() => tmpDir.deleteSync(recursive: true));
        // Minimal valid 1x1 PNG so File.existsSync() is true and album art mounts.
        final artFile = File(p.join(tmpDir.path, 'cover.png'));
        artFile.writeAsBytesSync(const <int>[
          0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00,
          0x0D, 0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00,
          0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89,
          0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63,
          0x00, 0x01, 0x00, 0x00, 0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4,
          0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60,
          0x82,
        ]);

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: SizedBox(
                width: 400,
                height: 200,
                child: WaveformView(
                  waveformData: generateDemoWaveform(60),
                  progress: 0.4,
                  duration: const Duration(minutes: 3),
                  position: const Duration(seconds: 72),
                  albumArtPath: artFile.path,
                  style: WaveformStyle.classic,
                ),
              ),
            ),
          ),
        );

        // Previously an unused AnimationController..repeat() prevented settling.
        await tester.pumpAndSettle(const Duration(milliseconds: 100));
        expect(SchedulerBinding.instance.hasScheduledFrame, isFalse);

        // Background cover must not stack an offscreen ImageFiltered blur layer.
        expect(find.byType(ImageFiltered), findsNothing);

        // WaveformPainter CustomPaint must be isolated inside a RepaintBoundary.
        final waveformPaint = find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is WaveformPainter,
        );
        expect(waveformPaint, findsOneWidget);
        expect(
          find.ancestor(
            of: waveformPaint,
            matching: find.byType(RepaintBoundary),
          ),
          findsAtLeastNWidgets(1),
        );
      },
    );

    testWidgets(
      'TopBar section timeline aligns horizontally with WaveformView and handles tap to seek/select',
      (tester) async {
        Section? tappedSection;
        Duration? soughtTo;
        final section = Section(
          id: 1,
          trackId: 1,
          label: 'Verse',
          startTime: const Duration(seconds: 10),
          endTime: const Duration(seconds: 30),
          color: Colors.green,
          orderIndex: 0,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData.dark(),
            home: Scaffold(
              body: SizedBox(
                width: 800,
                height: 400,
                child: Column(
                  children: [
                    TopBar(
                      trackTitle: 'Song',
                      trackArtist: 'Artist',
                      duration: const Duration(seconds: 100),
                      position: const Duration(microseconds: -1),
                      sections: [section],
                      onSectionTap: (s) => tappedSection = s,
                      onSeek: (d) => soughtTo = d,
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: WaveformView(
                          waveformData: generateDemoWaveform(60),
                          progress: 0.0,
                          duration: const Duration(seconds: 100),
                          position: Duration.zero,
                          sections: [section],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final waveformPaint = find.byWidgetPredicate(
          (w) => w is CustomPaint && w.painter is WaveformPainter,
        );
        final waveformRect = tester.getRect(waveformPaint);
        expect(waveformRect.left, closeTo(16.0, 0.01));
        expect(waveformRect.width, closeTo(768.0, 0.01));

        final pillFinder = find.ancestor(
          of: find.text('Verse'),
          matching: find.byType(AnimatedContainer),
        );
        final pillRect = tester.getRect(pillFinder);
        expect(
          pillRect.left,
          closeTo(waveformRect.left + waveformRect.width * 0.10, 0.01),
        );
        expect(
          pillRect.right,
          closeTo(waveformRect.left + waveformRect.width * 0.30, 0.01),
        );

        // Tapping the pill selects the section.
        await tester.tap(find.text('Verse'));
        await tester.pump();
        expect(tappedSection?.id, 1);

        // Tapping empty area at 75% of the timeline seeks to ~75s.
        await tester.tapAt(
          Offset(
            waveformRect.left + waveformRect.width * 0.75,
            pillRect.center.dy,
          ),
        );
        await tester.pump();
        expect(soughtTo, isNotNull);
        expect(soughtTo!.inSeconds, closeTo(75, 1));
      },
    );

    test('shouldClearLoopAfterDeletingSection clears only loops bound to the deleted section', () {
      const verse = Section(
        id: 1,
        trackId: 1,
        label: 'Verse',
        startTime: Duration(seconds: 10),
        endTime: Duration(seconds: 30),
        color: Colors.green,
        orderIndex: 0,
      );
      const chorus = Section(
        id: 2,
        trackId: 1,
        label: 'Chorus',
        startTime: Duration(seconds: 30),
        endTime: Duration(seconds: 60),
        color: Colors.blue,
        orderIndex: 1,
      );
      const duplicateBounds = Section(
        id: 3,
        trackId: 1,
        label: 'Verse copy',
        startTime: Duration(seconds: 10),
        endTime: Duration(seconds: 30),
        color: Colors.orange,
        orderIndex: 2,
      );
      const boundActive = TrackSettings(
        trackId: 1,
        loopStart: Duration(seconds: 10),
        loopEnd: Duration(seconds: 30),
        loopEnabled: true,
      );
      const boundInactive = TrackSettings(
        trackId: 1,
        loopStart: Duration(seconds: 10),
        loopEnd: Duration(seconds: 30),
        loopEnabled: false,
      );
      const customLoop = TrackSettings(
        trackId: 1,
        loopStart: Duration(seconds: 15),
        loopEnd: Duration(seconds: 45),
        loopEnabled: true,
      );

      expect(
        PlayerNotifier.shouldClearLoopAfterDeletingSection(
          deletedSection: verse,
          settings: boundActive,
          remainingSections: const [chorus],
        ),
        isTrue,
      );
      expect(
        PlayerNotifier.shouldClearLoopAfterDeletingSection(
          deletedSection: verse,
          settings: boundInactive,
          remainingSections: const [],
        ),
        isTrue,
      );
      expect(
        PlayerNotifier.shouldClearLoopAfterDeletingSection(
          deletedSection: verse,
          settings: customLoop,
          remainingSections: const [chorus],
        ),
        isFalse,
      );
      expect(
        PlayerNotifier.shouldClearLoopAfterDeletingSection(
          deletedSection: verse,
          settings: boundActive,
          remainingSections: const [chorus, duplicateBounds],
        ),
        isFalse,
      );
    });

    test('WaveformPainter adapts unplayedBaseColor for light, dark, and album-art surfaces', () {
      const paleInactive = Color(0xFFE2E8F0);
      final lightPlain = WaveformPainter(
        waveformData: const [0.2, 0.8],
        progress: 0.5,
        duration: const Duration(minutes: 1),
        sections: const [],
        primaryColor: Colors.purple,
        mutedColor: Colors.grey,
        inactiveColor: paleInactive,
        isDark: false,
        hasAlbumArt: false,
      );
      final lightOverArt = WaveformPainter(
        waveformData: const [0.2, 0.8],
        progress: 0.5,
        duration: const Duration(minutes: 1),
        sections: const [],
        primaryColor: Colors.purple,
        mutedColor: Colors.grey,
        inactiveColor: paleInactive,
        isDark: false,
        hasAlbumArt: true,
      );
      final darkPlain = WaveformPainter(
        waveformData: const [0.2, 0.8],
        progress: 0.5,
        duration: const Duration(minutes: 1),
        sections: const [],
        primaryColor: Colors.purple,
        mutedColor: Colors.grey,
        inactiveColor: paleInactive,
        isDark: true,
        hasAlbumArt: false,
      );

      expect(lightPlain.unplayedBaseColor.computeLuminance(), lessThan(0.15));
      expect(lightOverArt.unplayedBaseColor, Colors.white);
      expect(darkPlain.unplayedBaseColor, Colors.white);
    });
  });
}
