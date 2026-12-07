import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:window_manager/window_manager.dart';
import '../../data/datasources/local_database.dart';
import '../../presentation/providers/player_provider.dart';
import 'single_instance_service.dart';

typedef AsyncCallback = Future<void> Function();

/// Coordinates graceful desktop shutdown when the window is closed.
///
/// Ensures pending player state is persisted, `just_audio` / `libmpv` worker
/// threads are terminated, SQLite is closed, and the single-instance lock is
/// released before the native window/process tears down.
class DesktopShutdownHandler with WindowListener {
  DesktopShutdownHandler({
    required ProviderContainer container,
    Duration stepTimeout = const Duration(seconds: 3),
    AsyncCallback? hideWindow,
    AsyncCallback? shutdownPlayer,
    VoidCallback? disposeContainer,
    AsyncCallback? closeDatabase,
    AsyncCallback? disposeSingleInstance,
    VoidCallback? removeListener,
    AsyncCallback? finishClose,
  }) : _container = container,
       _stepTimeout = stepTimeout,
       _hideWindow = hideWindow,
       _shutdownPlayer = shutdownPlayer,
       _disposeContainer = disposeContainer,
       _closeDatabase = closeDatabase,
       _disposeSingleInstance = disposeSingleInstance,
       _removeListener = removeListener,
       _finishClose = finishClose;

  final ProviderContainer _container;
  final Duration _stepTimeout;
  final AsyncCallback? _hideWindow;
  final AsyncCallback? _shutdownPlayer;
  final VoidCallback? _disposeContainer;
  final AsyncCallback? _closeDatabase;
  final AsyncCallback? _disposeSingleInstance;
  final VoidCallback? _removeListener;
  final AsyncCallback? _finishClose;

  bool _isClosing = false;

  Future<void> _runStep(String label, AsyncCallback action) async {
    try {
      await action().timeout(_stepTimeout);
    } catch (e) {
      debugPrint('Shutdown step "$label" failed: $e');
    }
  }

  Future<void> _defaultShutdownPlayer() async {
    if (_container.exists(playerProvider)) {
      await _container.read(playerProvider.notifier).prepareForShutdown();
    } else if (_container.exists(audioPlayerProvider)) {
      final player = _container.read(audioPlayerProvider);
      try {
        await player.stop();
      } catch (_) {}
      await player.dispose();
    }
  }

  @override
  Future<void> onWindowClose() async {
    if (_isClosing) return;
    _isClosing = true;

    // Hide the window immediately so closing feels instantaneous even while
    // native audio/database handles flush and tear down.
    await _runStep(
      'hideWindow',
      _hideWindow ?? () => windowManager.hide(),
    );

    await _runStep(
      'shutdownPlayer',
      _shutdownPlayer ?? _defaultShutdownPlayer,
    );

    try {
      (_disposeContainer ?? _container.dispose)();
    } catch (e) {
      debugPrint('Shutdown step "disposeContainer" failed: $e');
    }

    await _runStep(
      'closeDatabase',
      _closeDatabase ?? LocalDatabase.close,
    );

    await _runStep(
      'disposeSingleInstance',
      _disposeSingleInstance ?? singleInstanceService.dispose,
    );

    try {
      (_removeListener ?? () => windowManager.removeListener(this))();
    } catch (_) {}

    await _runStep(
      'finishClose',
      _finishClose ?? () => windowManager.destroy(),
    );
  }
}
