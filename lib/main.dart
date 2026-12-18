import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider/path_provider.dart';
import 'package:window_manager/window_manager.dart';
import 'app.dart';
import 'core/utils/desktop_shutdown_handler.dart';
import 'core/utils/mpris_service.dart';
import 'core/utils/single_instance_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Initialize FFI database factory for desktop platforms
  if (!kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;

    // Configure a writable Application Support directory for SQLite on desktop.
    // By default, sqflite_common_ffi uses a relative '.dart_tool/...' path based
    // on Directory.current, which fails when the installed app is launched from
    // '/Applications' on macOS (cwd = '/') or 'C:\Program Files' on Windows.
    try {
      final appSupportDir = await getApplicationSupportDirectory();
      if (!await appSupportDir.exists()) {
        await appSupportDir.create(recursive: true);
      }
      await databaseFactory.setDatabasesPath(appSupportDir.path);
    } catch (e) {
      debugPrint('Failed to configure desktop databases path: $e');
    }

    // Ensure cache and temp directories exist for MPV (fixes file cache errors and segfaults)
    try {
      final cacheDir = await getApplicationCacheDirectory();
      final mpvCacheDir = Directory('${cacheDir.path}/mpv');
      if (!await mpvCacheDir.exists()) {
        await mpvCacheDir.create(recursive: true);
      }
    } catch (_) {
      // Ignore directory creation failures
    }
  }

  // Initialize MediaKit for desktop audio playback
  // macOS needs explicit opt-in for MediaKit (enables pitch shifting via mpv)
  JustAudioMediaKit.ensureInitialized(macOS: Platform.isMacOS);
  // Set buffer size and ignore minor lavf cache errors in logs
  JustAudioMediaKit.bufferSize = 1 * 1024 * 1024;
  JustAudioMediaKit.mpvLogLevel = MPVLogLevel.warn;

  final container = ProviderContainer();

  // Initialize window manager for desktop (custom titlebar)
  if (!kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS)) {
    final isFirstInstance = await singleInstanceService.acquire();
    if (!isFirstInstance) {
      await singleInstanceService.requestExistingInstanceToShow();
      container.dispose();
      return;
    }

    await windowManager.ensureInitialized();
    final windowOptions = WindowOptions(
      size: Size(1280, 720),
      minimumSize: Size(800, 500),
      center: true,
      titleBarStyle: TitleBarStyle.hidden,
      title: 'OpenTune',
    );
    await windowManager.waitUntilReadyToShow(windowOptions, () async {
      await windowManager.show();
      await windowManager.focus();
    });
    MprisService? mprisService;
    if (Platform.isLinux) {
      mprisService = MprisService()..attach(container);
    }

    await windowManager.setPreventClose(true);
    windowManager.addListener(
      DesktopShutdownHandler(
        container: container,
        disposeContainer: () {
          mprisService?.dispose();
          container.dispose();
        },
        // On Linux, after all state is flushed, exit directly via the native
        // runner (_exit) instead of calling windowManager.destroy(), avoiding
        // Flutter Linux embedder's FlTaskRunner teardown use-after-free.
        finishClose: Platform.isLinux
            ? () async {
                try {
                  await const MethodChannel(
                    'opentune/lifecycle',
                  ).invokeMethod<void>('terminate');
                } catch (_) {
                  await windowManager.destroy();
                }
              }
            : null,
      ),
    );
  }

  singleInstanceService.setOnShowRequested(() async {
    await windowManager.show();
    await windowManager.restore();
    await windowManager.focus();
  });
  singleInstanceService.markWindowReady();

  runApp(UncontrolledProviderScope(container: container, child: const OpenTuneApp()));
}
