import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_colors.dart';
import '../../core/utils/track_metadata_service.dart';
import '../../data/datasources/local_database.dart';
import '../../domain/entities/track.dart';
import '../providers/player_provider.dart';
import 'copy_metadata_dialog.dart';
import 'edit_track_dialog.dart';

/// Opens [EditTrackDialog], persists library changes, optionally writes tags
/// into the audio file on disk, refreshes UI via [onReload], and notifies the
/// user via SnackBar.
Future<void> editTrackMetadataFlow({
  required BuildContext context,
  required WidgetRef ref,
  required Track track,
  required Future<void> Function() onReload,
}) async {
  final result = await showDialog<EditTrackResult>(
    context: context,
    builder: (ctx) => EditTrackDialog(track: track),
  );
  if (result == null) return;

  final updatedTrack = result.updatedTrack;
  await LocalDatabase.updateTrack(updatedTrack);

  MetadataWriteResult? writeResult;
  if (result.writeToFile) {
    Future<MetadataWriteResult> writeAction() => ref
        .read(playerProvider.notifier)
        .runWithTrackReleased(
          track,
          () => TrackMetadataService.writeFileMetadata(
            filePath: updatedTrack.filePath,
            tagsToSet: result.tagsToSet,
            tagsToRemove: result.tagsToRemove,
            originalKeys: result.fileMetadata?.originalKeys ?? const {},
            bookmarkData: updatedTrack.bookmarkData,
          ),
          getUpdatedTrack: () => updatedTrack,
        );
    writeResult = context.mounted
        ? await _runWithProgressDialog(
            context: context,
            message: 'Writing metadata to audio file...',
            action: writeAction,
          )
        : await writeAction();
  }

  await onReload();
  ref.read(playerProvider.notifier).updateCurrentTrackMetadata(updatedTrack);

  if (!context.mounted) return;
  final colors = context.colors;
  final (String text, Color bg) = _feedbackForWrite(
    baseSuccess: 'Track metadata updated',
    fileSuccess: 'Track metadata updated (saved to file)',
    writeResult: writeResult,
    colors: colors,
  );
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(text), backgroundColor: bg),
  );
}

/// Opens [CopyMetadataDialog], copies selected metadata (and optional cover art
/// and extra file tags) into [targetTrack], refreshes UI via [onReload], and
/// notifies the user via SnackBar.
Future<void> copyMetadataFromTrackFlow({
  required BuildContext context,
  required WidgetRef ref,
  required Track targetTrack,
  required List<Track> allTracks,
  required Future<void> Function() onReload,
}) async {
  final result = await showDialog<CopyMetadataResult>(
    context: context,
    builder: (ctx) => CopyMetadataDialog(
      targetTrack: targetTrack,
      allTracks: allTracks,
    ),
  );
  if (result == null) return;

  final sourceTrack = result.sourceTrack;

  String? newAlbumArtPath;
  var coverCopied = false;
  if (result.copyCoverArt) {
    newAlbumArtPath = await TrackMetadataService.saveAlbumArtCopy(
      targetFilePath: targetTrack.filePath,
      sourceAlbumArtPath: sourceTrack.albumArtPath,
      sourceAudioPath: sourceTrack.filePath,
      sourceBookmarkData: sourceTrack.bookmarkData,
    );
    coverCopied = newAlbumArtPath != null;
  }

  final updatedTrack = targetTrack.copyWith(
    title: result.copyTitle ? sourceTrack.title : null,
    artist: result.copyArtist ? sourceTrack.artist : null,
    album: result.copyAlbum ? sourceTrack.album : null,
    albumArtPath: newAlbumArtPath,
    updatedAt: DateTime.now(),
  );

  await LocalDatabase.updateTrack(updatedTrack);

  MetadataWriteResult? writeResult;
  if (result.writeToFile) {
    final tagsToSet = <String, String>{
      if (result.copyTitle) 'title': sourceTrack.title,
      if (result.copyArtist) 'artist': sourceTrack.artist,
      if (result.copyAlbum) 'album': sourceTrack.album,
      ...result.extraTagsToCopy,
    };

    Future<MetadataWriteResult> writeAction() async {
      Directory? coverTempDir;
      File? coverToEmbed;
      try {
        if (result.copyCoverArt) {
          coverTempDir =
              await Directory.systemTemp.createTemp('opentune_cover_');
          // Prefer full-resolution embedded cover from the source audio file,
          // falling back to the cached library thumbnail if absent.
          coverToEmbed = await TrackMetadataService.extractEmbeddedCover(
            sourceTrack.filePath,
            coverTempDir,
            bookmarkData: sourceTrack.bookmarkData,
          );
          if (coverToEmbed == null && newAlbumArtPath != null) {
            final f = File(newAlbumArtPath);
            if (await f.exists()) coverToEmbed = f;
          }
        }

        return await ref
            .read(playerProvider.notifier)
            .runWithTrackReleased(
              targetTrack,
              () => TrackMetadataService.writeFileMetadata(
                filePath: updatedTrack.filePath,
                tagsToSet: tagsToSet,
                originalKeys:
                    result.targetFileMetadata?.originalKeys ?? const {},
                coverImageFile: coverToEmbed,
                bookmarkData: updatedTrack.bookmarkData,
              ),
              getUpdatedTrack: () => updatedTrack,
            );
      } finally {
        if (coverTempDir != null && await coverTempDir.exists()) {
          try {
            await coverTempDir.delete(recursive: true);
          } catch (_) {}
        }
      }
    }

    writeResult = context.mounted
        ? await _runWithProgressDialog(
            context: context,
            message: 'Writing metadata to audio file...',
            action: writeAction,
          )
        : await writeAction();
  }

  await onReload();
  ref.read(playerProvider.notifier).updateCurrentTrackMetadata(updatedTrack);

  if (!context.mounted) return;
  final colors = context.colors;
  final labels = <String>[
    if (result.copyTitle) 'title',
    if (result.copyArtist) 'artist',
    if (result.copyAlbum) 'album',
    if (result.copyCoverArt && coverCopied) 'cover art',
    if (result.writeToFile && result.extraTagsToCopy.isNotEmpty)
      '${result.extraTagsToCopy.length} extra tag${result.extraTagsToCopy.length == 1 ? '' : 's'}',
  ];

  final missingCoverNote = result.copyCoverArt && !coverCopied
      ? ' (source track has no cover art)'
      : '';
  final baseLabel = labels.isEmpty
      ? 'No metadata copied$missingCoverNote'
      : 'Copied ${labels.join(', ')} from "${sourceTrack.title}"$missingCoverNote';
  final fileLabel = labels.isEmpty
      ? 'No metadata copied$missingCoverNote'
      : 'Copied ${labels.join(', ')} from "${sourceTrack.title}" (saved to file)$missingCoverNote';

  final (String text, Color bg) = _feedbackForWrite(
    baseSuccess: baseLabel,
    fileSuccess: fileLabel,
    writeResult: writeResult,
    colors: colors,
    isWarningWhenNoWrite: result.copyCoverArt && !coverCopied,
  );
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(text), backgroundColor: bg),
  );
}

(String, Color) _feedbackForWrite({
  required String baseSuccess,
  required String fileSuccess,
  required MetadataWriteResult? writeResult,
  required ThemeColors colors,
  bool isWarningWhenNoWrite = false,
}) {
  if (writeResult == null) {
    return (
      baseSuccess,
      isWarningWhenNoWrite ? colors.warning : colors.success,
    );
  }
  if (!writeResult.success) {
    return (
      '$baseSuccess in library, but could not write file: ${writeResult.error ?? "unknown error"}',
      colors.warning,
    );
  }
  if (writeResult.warning != null && writeResult.warning!.isNotEmpty) {
    return ('$baseSuccess. ${writeResult.warning}', colors.warning);
  }
  return (fileSuccess, colors.success);
}

Future<T> _runWithProgressDialog<T>({
  required BuildContext context,
  required String message,
  required Future<T> Function() action,
}) async {
  var dialogShown = false;
  if (context.mounted) {
    dialogShown = true;
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PopScope(
        canPop: false,
        child: AlertDialog(
          backgroundColor: ctx.colors.bgCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
          content: Row(
            children: [
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2.2,
                  color: Theme.of(ctx).colorScheme.primary,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  message,
                  style: TextStyle(
                    color: ctx.colors.textPrimary,
                    fontSize: 14,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  try {
    return await action();
  } finally {
    if (dialogShown && context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
    }
  }
}
