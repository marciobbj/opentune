import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:opentune/core/utils/desktop_shutdown_handler.dart';

void main() {
  group('DesktopShutdownHandler', () {
    test('runs shutdown steps in order and guards against re-entrancy', () async {
      final events = <String>[];
      final container = ProviderContainer();

      final handler = DesktopShutdownHandler(
        container: container,
        hideWindow: () async => events.add('hide'),
        shutdownPlayer: () async => events.add('player'),
        disposeContainer: () {
          events.add('container');
          container.dispose();
        },
        closeDatabase: () async => events.add('db'),
        disposeSingleInstance: () async => events.add('singleInstance'),
        removeListener: () => events.add('removeListener'),
        finishClose: () async => events.add('finishClose'),
      );

      await Future.wait([
        handler.onWindowClose(),
        handler.onWindowClose(),
      ]);

      expect(events, [
        'hide',
        'player',
        'container',
        'db',
        'singleInstance',
        'removeListener',
        'finishClose',
      ]);
    });

    test('still finishes closing even if an earlier step throws or times out', () async {
      final events = <String>[];
      final container = ProviderContainer();

      final handler = DesktopShutdownHandler(
        container: container,
        stepTimeout: const Duration(milliseconds: 50),
        hideWindow: () async => events.add('hide'),
        shutdownPlayer: () async => throw StateError('mpv failure'),
        disposeContainer: () {
          events.add('container');
          container.dispose();
        },
        closeDatabase: () async {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          events.add('db_late');
        },
        disposeSingleInstance: () async => events.add('singleInstance'),
        removeListener: () => events.add('removeListener'),
        finishClose: () async => events.add('finishClose'),
      );

      await handler.onWindowClose();

      expect(events, [
        'hide',
        'container',
        'singleInstance',
        'removeListener',
        'finishClose',
      ]);
    });
  });
}
