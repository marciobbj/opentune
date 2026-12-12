import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opentune/core/utils/mpris_service.dart';
import 'package:opentune/domain/entities/track.dart';
import 'package:opentune/domain/entities/track_settings.dart';
import 'package:opentune/presentation/providers/player_provider.dart';

Track _sampleTrack({int id = 42, String title = 'Blackbird'}) {
  final now = DateTime(2026, 1, 1);
  return Track(
    id: id,
    title: title,
    artist: 'The Beatles',
    album: 'White Album',
    filePath: '/music/blackbird.flac',
    albumArtPath: '/cache/art/42.jpg',
    duration: const Duration(minutes: 2, seconds: 18),
    createdAt: now,
    updatedAt: now,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('MprisService', () {
    const channel = MethodChannel(MprisService.channelName);
    late List<MethodCall> outgoingCalls;
    late DateTime fakeNow;
    late MprisService service;

    setUp(() {
      outgoingCalls = [];
      fakeNow = DateTime(2026, 12, 12, 15, 0, 0);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (call) async {
            outgoingCalls.add(call);
            return null;
          });
      service = MprisService(channel: channel, now: () => fakeNow);
    });

    tearDown(() {
      service.dispose();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    test('syncs track metadata and skips redundant position ticks', () async {
      final track = _sampleTrack();
      final state1 = PlayerState(
        currentTrack: track,
        settings: const TrackSettings(trackId: 42, tempo: 0.85, loopEnabled: true),
        isPlaying: true,
        position: const Duration(seconds: 10),
        duration: const Duration(minutes: 2, seconds: 18),
        queue: [track, _sampleTrack(id: 43, title: 'Julia')],
        queueIndex: 0,
        volume: 0.75,
        isShuffled: true,
      );

      await service.syncState(state1);
      expect(outgoingCalls, hasLength(1));
      expect(outgoingCalls.single.method, 'updateState');

      final args = Map<String, Object?>.from(
        outgoingCalls.single.arguments as Map,
      );
      expect(args['hasTrack'], isTrue);
      expect(args['trackId'], '/org/opentune/track/42');
      expect(args['title'], 'Blackbird');
      expect(args['artist'], 'The Beatles');
      expect(args['album'], 'White Album');
      expect(args['artPath'], '/cache/art/42.jpg');
      expect(args['durationUs'], const Duration(minutes: 2, seconds: 18).inMicroseconds);
      expect(args['positionUs'], const Duration(seconds: 10).inMicroseconds);
      expect(args['playbackStatus'], 'Playing');
      expect(args['loopStatus'], 'Track');
      expect(args['rate'], 0.85);
      expect(args['volume'], 0.75);
      expect(args['shuffle'], isTrue);
      expect(args['canGoNext'], isTrue);
      expect(args['canGoPrevious'], isTrue);

      // Normal playback tick (~500ms elapsed * 0.85 rate = 425ms advance) should NOT spam channel
      fakeNow = fakeNow.add(const Duration(milliseconds: 500));
      await service.syncState(
        state1.copyWith(position: const Duration(milliseconds: 10425)),
      );
      expect(outgoingCalls, hasLength(1));

      // Discontinuous seek (+20s jump) SHOULD emit Seeked
      fakeNow = fakeNow.add(const Duration(milliseconds: 100));
      await service.syncState(
        state1.copyWith(position: const Duration(seconds: 30)),
      );
      expect(outgoingCalls, hasLength(2));
      expect(outgoingCalls.last.method, 'emitSeeked');
      expect(
        (outgoingCalls.last.arguments as Map)['positionUs'],
        const Duration(seconds: 30).inMicroseconds,
      );

      // Pausing triggers updateState with Paused
      await service.syncState(
        state1.copyWith(isPlaying: false, position: const Duration(seconds: 30)),
      );
      expect(outgoingCalls, hasLength(3));
      expect(outgoingCalls.last.method, 'updateState');
      expect((outgoingCalls.last.arguments as Map)['playbackStatus'], 'Paused');
    });

    test('dispatches incoming native MPRIS commands to handler', () async {
      final events = <String>[];
      service.attachWithHandler(
        MprisCommandHandler(
          onPlay: () async => events.add('play'),
          onPause: () async => events.add('pause'),
          onPlayPause: () async => events.add('playPause'),
          onStop: () async => events.add('stop'),
          onNext: () async => events.add('next'),
          onPrevious: () async => events.add('previous'),
          onSeek: (offset) async => events.add('seek:${offset.inSeconds}'),
          onSetPosition: (pos) async => events.add('pos:${pos.inSeconds}'),
          onSetVolume: (v) async => events.add('vol:${v.toStringAsFixed(2)}'),
          onSetRate: (r) async => events.add('rate:${r.toStringAsFixed(2)}'),
          onSetShuffle: (s) async => events.add('shuffle:$s'),
          onSetLoopStatus: (l) async => events.add('loop:$l'),
        ),
      );

      Future<void> sendFromNative(String method, [Object? arguments]) async {
        final codec = const StandardMethodCodec();
        final data = codec.encodeMethodCall(MethodCall(method, arguments));
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(MprisService.channelName, data, (_) {});
      }

      await sendFromNative('play');
      await sendFromNative('pause');
      await sendFromNative('playPause');
      await sendFromNative('stop');
      await sendFromNative('next');
      await sendFromNative('previous');
      await sendFromNative('seek', {'offsetUs': -5000000});
      await sendFromNative('setPosition', {'positionUs': 45000000});
      await sendFromNative('setVolume', {'volume': 1.5});
      await sendFromNative('setRate', {'rate': 0.5});
      await sendFromNative('setShuffle', {'shuffle': true});
      await sendFromNative('setLoopStatus', {'loopStatus': 'Track'});

      expect(events, [
        'play',
        'pause',
        'playPause',
        'stop',
        'next',
        'previous',
        'seek:-5',
        'pos:45',
        'vol:1.00',
        'rate:0.50',
        'shuffle:true',
        'loop:Track',
      ]);
    });
  });
}
