import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../presentation/providers/player_provider.dart';

/// Callbacks invoked when an external MPRIS client (media keys, Omarchy bar,
/// `playerctl`, etc.) sends a command to OpenTune.
class MprisCommandHandler {
  final Future<void> Function() onPlay;
  final Future<void> Function() onPause;
  final Future<void> Function() onPlayPause;
  final Future<void> Function() onStop;
  final Future<void> Function() onNext;
  final Future<void> Function() onPrevious;
  final Future<void> Function(Duration offset) onSeek;
  final Future<void> Function(Duration position) onSetPosition;
  final Future<void> Function(double volume) onSetVolume;
  final Future<void> Function(double rate) onSetRate;
  final Future<void> Function(bool shuffle) onSetShuffle;
  final Future<void> Function(String loopStatus) onSetLoopStatus;

  const MprisCommandHandler({
    required this.onPlay,
    required this.onPause,
    required this.onPlayPause,
    required this.onStop,
    required this.onNext,
    required this.onPrevious,
    required this.onSeek,
    required this.onSetPosition,
    required this.onSetVolume,
    required this.onSetRate,
    required this.onSetShuffle,
    required this.onSetLoopStatus,
  });
}

/// Bridges OpenTune's [PlayerState] / [PlayerNotifier] with the native Linux
/// MPRIS2 D-Bus service (`org.mpris.MediaPlayer2.opentune`) via [MethodChannel].
class MprisService {
  static const String channelName = 'opentune/mpris';
  static const Duration _seekDetectionThreshold = Duration(milliseconds: 1500);

  final MethodChannel _channel;
  final DateTime Function() _now;

  MprisCommandHandler? _commandHandler;
  ProviderSubscription<PlayerState>? _playerSub;

  Map<String, Object?>? _lastSyncedSnapshot;
  Duration _lastSyncedPosition = Duration.zero;
  DateTime? _lastPositionTimestamp;
  bool _lastWasPlaying = false;
  double _lastRate = 1.0;
  bool _disposed = false;

  MprisService({
    MethodChannel? channel,
    DateTime Function()? now,
  }) : _channel = channel ?? const MethodChannel(channelName),
       _now = now ?? DateTime.now;

  /// Attaches this service to [container]'s [playerProvider] and begins
  /// handling incoming MPRIS commands.
  void attach(ProviderContainer container) {
    if (_disposed) return;

    attachWithHandler(
      MprisCommandHandler(
        onPlay: () async {
          final state = container.read(playerProvider);
          if (state.currentTrack == null || state.isPlaying) return;
          await container.read(playerProvider.notifier).togglePlayPause();
        },
        onPause: () async {
          await container.read(playerProvider.notifier).pause();
        },
        onPlayPause: () async {
          final state = container.read(playerProvider);
          if (state.currentTrack == null) return;
          await container.read(playerProvider.notifier).togglePlayPause();
        },
        onStop: () async {
          final notifier = container.read(playerProvider.notifier);
          await notifier.pause();
          await notifier.seek(Duration.zero);
        },
        onNext: () async {
          await container.read(playerProvider.notifier).skipToNextTrack();
        },
        onPrevious: () async {
          await container.read(playerProvider.notifier).skipToPreviousTrack();
        },
        onSeek: (offset) async {
          final state = container.read(playerProvider);
          if (state.currentTrack == null) return;
          var target = state.position + offset;
          if (target < Duration.zero) target = Duration.zero;
          if (state.duration > Duration.zero && target > state.duration) {
            target = state.duration;
          }
          await container.read(playerProvider.notifier).seek(target);
          await emitSeeked(target);
        },
        onSetPosition: (position) async {
          final state = container.read(playerProvider);
          if (state.currentTrack == null) return;
          var target = position;
          if (target < Duration.zero) target = Duration.zero;
          if (state.duration > Duration.zero && target > state.duration) {
            target = state.duration;
          }
          await container.read(playerProvider.notifier).seek(target);
          await emitSeeked(target);
        },
        onSetVolume: (volume) async {
          await container.read(playerProvider.notifier).setVolume(volume);
        },
        onSetRate: (rate) async {
          await container.read(playerProvider.notifier).setTempo(rate);
        },
        onSetShuffle: (shuffle) async {
          final state = container.read(playerProvider);
          if (state.isShuffled != shuffle) {
            container.read(playerProvider.notifier).toggleShuffle();
          }
        },
        onSetLoopStatus: (loopStatus) async {
          final state = container.read(playerProvider);
          final wantsLoop = loopStatus != 'None';
          if (state.settings.loopEnabled != wantsLoop) {
            container.read(playerProvider.notifier).toggleLoop();
          }
        },
      ),
    );

    _playerSub?.close();
    _playerSub = container.listen<PlayerState>(
      playerProvider,
      (previous, next) {
        unawaited(syncState(next));
      },
      fireImmediately: true,
    );
  }

  /// Registers [handler] on the method channel (separated for unit testing).
  @visibleForTesting
  void attachWithHandler(MprisCommandHandler handler) {
    _commandHandler = handler;
    _channel.setMethodCallHandler(_handleNativeCall);
  }

  /// Builds the wire map sent to native `updateState` (excluding `positionUs`
  /// so callers can diff non-position metadata/playback fields cleanly).
  static Map<String, Object?> buildStateSnapshot(PlayerState state) {
    final track = state.currentTrack;
    final hasTrack = track != null;
    final playbackStatus = !hasTrack
        ? 'Stopped'
        : (state.isPlaying ? 'Playing' : 'Paused');
    final loopStatus = state.settings.loopEnabled ? 'Track' : 'None';
    final trackId = hasTrack ? '/org/opentune/track/${track.id ?? 0}' : '';

    return <String, Object?>{
      'hasTrack': hasTrack,
      'trackId': trackId,
      'title': track?.title ?? '',
      'artist': track?.artist ?? '',
      'album': track?.album ?? '',
      'artPath': track?.albumArtPath ?? '',
      'durationUs': state.duration.inMicroseconds,
      'playbackStatus': playbackStatus,
      'loopStatus': loopStatus,
      'rate': state.settings.tempo,
      'volume': state.volume,
      'shuffle': state.isShuffled,
      'canGoNext': state.hasNext,
      'canGoPrevious': state.hasPrevious || hasTrack,
    };
  }

  static bool _snapshotsEqual(
    Map<String, Object?>? a,
    Map<String, Object?> b,
  ) {
    if (a == null || a.length != b.length) return false;
    for (final entry in b.entries) {
      if (a[entry.key] != entry.value) return false;
    }
    return true;
  }

  /// Syncs [state] to the native MPRIS service.
  ///
  /// Regular position ticks are ignored (native computes live `Position`
  /// smoothly from the last synced anchor + monotonic clock), while property
  /// changes send `updateState` and discontinuous jumps (seeks / loop wraps)
  /// send `emitSeeked`.
  Future<void> syncState(PlayerState state) async {
    if (_disposed) return;

    final now = _now();
    final snapshot = buildStateSnapshot(state);
    final snapshotChanged = !_snapshotsEqual(_lastSyncedSnapshot, snapshot);

    if (snapshotChanged) {
      _lastSyncedSnapshot = snapshot;
      _lastSyncedPosition = state.position;
      _lastPositionTimestamp = now;
      _lastWasPlaying = state.isPlaying;
      _lastRate = state.settings.tempo;

      final payload = <String, Object?>{
        ...snapshot,
        'positionUs': state.position.inMicroseconds,
      };
      await _safeInvoke('updateState', payload);
      return;
    }

    // No metadata/status change — check if position jumped discontinuously
    // (manual seek, section jump, or A-B loop wrap).
    if (state.currentTrack != null && _lastPositionTimestamp != null) {
      final elapsedUs = now.difference(_lastPositionTimestamp!).inMicroseconds;
      final expectedUs = _lastWasPlaying
          ? _lastSyncedPosition.inMicroseconds + (elapsedUs * _lastRate).round()
          : _lastSyncedPosition.inMicroseconds;
      final actualUs = state.position.inMicroseconds;
      final deltaUs = (actualUs - expectedUs).abs();

      if (deltaUs >= _seekDetectionThreshold.inMicroseconds) {
        _lastSyncedPosition = state.position;
        _lastPositionTimestamp = now;
        await _safeInvoke('emitSeeked', {'positionUs': actualUs});
      }
    }
  }

  /// Explicitly emits an MPRIS `Seeked` signal for [position].
  Future<void> emitSeeked(Duration position) async {
    if (_disposed) return;
    _lastSyncedPosition = position;
    _lastPositionTimestamp = _now();
    await _safeInvoke('emitSeeked', {'positionUs': position.inMicroseconds});
  }

  Future<void> _safeInvoke(String method, Map<String, Object?> args) async {
    try {
      await _channel.invokeMethod<void>(method, args);
    } on MissingPluginException {
      // Running on a platform without the native Linux MPRIS runner (e.g. tests).
    } catch (e) {
      debugPrint('MprisService: failed to invoke "$method": $e');
    }
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    final handler = _commandHandler;
    if (_disposed || handler == null) return null;

    final args = call.arguments is Map ? call.arguments as Map : const {};
    switch (call.method) {
      case 'play':
        await handler.onPlay();
        return null;
      case 'pause':
        await handler.onPause();
        return null;
      case 'playPause':
        await handler.onPlayPause();
        return null;
      case 'stop':
        await handler.onStop();
        return null;
      case 'next':
        await handler.onNext();
        return null;
      case 'previous':
        await handler.onPrevious();
        return null;
      case 'seek':
        final offsetUs = (args['offsetUs'] as num?)?.toInt() ?? 0;
        await handler.onSeek(Duration(microseconds: offsetUs));
        return null;
      case 'setPosition':
        final positionUs = (args['positionUs'] as num?)?.toInt() ?? 0;
        await handler.onSetPosition(Duration(microseconds: positionUs));
        return null;
      case 'setVolume':
        final volume = (args['volume'] as num?)?.toDouble();
        if (volume != null) {
          await handler.onSetVolume(volume.clamp(0.0, 1.0));
        }
        return null;
      case 'setRate':
        final rate = (args['rate'] as num?)?.toDouble();
        if (rate != null) {
          await handler.onSetRate(rate.clamp(0.25, 2.0));
        }
        return null;
      case 'setShuffle':
        final shuffle = args['shuffle'] as bool?;
        if (shuffle != null) {
          await handler.onSetShuffle(shuffle);
        }
        return null;
      case 'setLoopStatus':
        final loopStatus = args['loopStatus'] as String?;
        if (loopStatus != null) {
          await handler.onSetLoopStatus(loopStatus);
        }
        return null;
      default:
        return null;
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _playerSub?.close();
    _playerSub = null;
    _commandHandler = null;
    _channel.setMethodCallHandler(null);
  }
}
