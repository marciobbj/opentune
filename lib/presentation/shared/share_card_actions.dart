import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/utils/share_image_generator.dart';
import '../../domain/entities/album_group.dart';
import '../../domain/entities/track.dart';

/// Generates and exports/shares a story card for [track].
Future<void> shareTrackCard(
  BuildContext context, {
  required Track track,
  required Color primaryColor,
  List<double>? waveformData,
  Duration? duration,
  Duration? position,
}) {
  return _runShareCardFlow(
    context,
    primaryColor: primaryColor,
    fileLabel: track.title,
    shareText: 'Listening to ${track.title} on OpenTune',
    generate: () => ShareImageGenerator.generate(
      trackTitle: track.title,
      artistName: track.artist,
      albumName: track.album,
      albumArtPath: track.albumArtPath,
      trackFilePath: track.filePath,
      trackBookmarkData: track.bookmarkData,
      waveformData: waveformData,
      duration: duration ?? track.duration,
      position: position,
      primaryColor: primaryColor,
    ),
  );
}

/// Generates and exports/shares a story card for [album].
Future<void> shareAlbumCard(
  BuildContext context, {
  required AlbumGroup album,
  required Color primaryColor,
}) {
  final representativeTrack = album.tracks.firstWhere(
    (t) => t.albumArtPath != null && t.albumArtPath!.isNotEmpty,
    orElse: () => album.tracks.first,
  );
  return _runShareCardFlow(
    context,
    primaryColor: primaryColor,
    fileLabel: album.name,
    shareText: 'Listening to ${album.name} by ${album.artist} on OpenTune',
    generate: () => ShareImageGenerator.generateAlbum(
      albumName: album.name,
      artistName: album.artist,
      trackCount: album.trackCount,
      totalDuration: album.totalDuration,
      albumArtPath: album.albumArtPath,
      representativeTrackFilePath: representativeTrack.filePath,
      representativeTrackBookmarkData: representativeTrack.bookmarkData,
      primaryColor: primaryColor,
    ),
  );
}

Future<void> _runShareCardFlow(
  BuildContext context, {
  required Color primaryColor,
  required String fileLabel,
  required String shareText,
  required Future<File?> Function() generate,
}) async {
  final messenger = ScaffoldMessenger.of(context);
  final surfaceColor = Theme.of(context).colorScheme.surface;

  messenger.showSnackBar(
    SnackBar(
      content: Row(
        children: [
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: primaryColor,
            ),
          ),
          const SizedBox(width: 12),
          const Text('Generating share image...'),
        ],
      ),
      duration: const Duration(seconds: 10),
      backgroundColor: surfaceColor,
    ),
  );

  final imageFile = await generate();

  messenger.hideCurrentSnackBar();

  if (imageFile == null) {
    messenger.showSnackBar(
      const SnackBar(
        content: Text('Failed to generate share image'),
        duration: Duration(seconds: 2),
      ),
    );
    return;
  }

  final isDesktop =
      !kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS);

  if (isDesktop) {
    final home =
        Platform.environment['HOME'] ??
        Platform.environment['USERPROFILE'] ??
        '/tmp';
    final saveDir = Directory('$home/Pictures/OpenTune');
    if (!await saveDir.exists()) {
      await saveDir.create(recursive: true);
    }
    final sanitized = fileLabel
        .replaceAll(RegExp(r'[^\w\s\-]'), '')
        .trim()
        .replaceAll(RegExp(r'\s+'), '_');
    final safeBase = sanitized.isNotEmpty ? sanitized : 'OpenTune';
    final savedPath =
        '${saveDir.path}/${safeBase}_${DateTime.now().millisecondsSinceEpoch}.png';
    await imageFile.copy(savedPath);

    try {
      if (Platform.isLinux) {
        await Process.run('xdg-open', [savedPath]);
      } else if (Platform.isMacOS) {
        await Process.run('open', [savedPath]);
      } else if (Platform.isWindows) {
        await Process.run('explorer', [savedPath]);
      }
    } catch (_) {}

    messenger.showSnackBar(
      SnackBar(
        content: Text('Image saved to $savedPath'),
        duration: const Duration(seconds: 4),
        action: SnackBarAction(label: 'OK', onPressed: () {}),
      ),
    );
  } else {
    await SharePlus.instance.share(
      ShareParams(files: [XFile(imageFile.path)], text: shareText),
    );
  }
}
