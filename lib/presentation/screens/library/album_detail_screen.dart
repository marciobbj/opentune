import 'dart:io';

import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../domain/entities/album_group.dart';
import '../../../domain/entities/track.dart';
import 'widgets/library_track_tile.dart';

class AlbumDetailView extends StatelessWidget {
  final AlbumGroup album;
  final Set<int> favorites;
  final bool isSelectionMode;
  final Set<int> selectedTrackIds;
  final VoidCallback onBack;
  final VoidCallback onPlayAlbum;
  final VoidCallback onAddAlbumToQueue;
  final VoidCallback? onShareAlbum;
  final void Function(Track track) onTapTrack;
  final void Function(Track track) onEnterSelectionMode;
  final void Function(Track track) onToggleTrackSelection;
  final VoidCallback onExitSelectionMode;
  final VoidCallback onSelectAll;
  final VoidCallback onDeselectAll;
  final Widget? selectionActionBar;
  final void Function(Track track) onToggleFavorite;
  final void Function(Track track) onAddTrackToQueue;
  final void Function(Track track) onAddTrackToPlaylist;
  final void Function(Track track) onEditTrack;
  final void Function(Track track) onCopyMetadata;
  final void Function(Track track) onRemoveTrack;

  const AlbumDetailView({
    super.key,
    required this.album,
    required this.favorites,
    this.isSelectionMode = false,
    this.selectedTrackIds = const {},
    required this.onBack,
    required this.onPlayAlbum,
    required this.onAddAlbumToQueue,
    this.onShareAlbum,
    required this.onTapTrack,
    required this.onEnterSelectionMode,
    required this.onToggleTrackSelection,
    required this.onExitSelectionMode,
    required this.onSelectAll,
    required this.onDeselectAll,
    this.selectionActionBar,
    required this.onToggleFavorite,
    required this.onAddTrackToQueue,
    required this.onAddTrackToPlaylist,
    required this.onEditTrack,
    required this.onCopyMetadata,
    required this.onRemoveTrack,
  });

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final durationLabel = AlbumGroup.formatTotalDuration(album.totalDuration);
    final swipeThreshold = LibraryTrackTile.swipeThresholdForWidth(
      MediaQuery.sizeOf(context).width,
    );
    final artPath = album.albumArtPath;
    final hasArt = artPath != null && artPath.isNotEmpty;
    final allAlbumSelected =
        album.tracks.isNotEmpty &&
        album.tracks.every((t) => selectedTrackIds.contains(t.id));

    return ColoredBox(
      color: context.colors.bgDarkest,
      child: Column(
        children: [
          // Top bar — switches cleanly between back navigation and selection header
          if (isSelectionMode)
            Container(
              padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
              margin: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              decoration: BoxDecoration(
                color: primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: primary.withValues(alpha: 0.2)),
              ),
              child: Row(
                children: [
                  IconButton(
                    onPressed: onExitSelectionMode,
                    icon: Icon(
                      Icons.close_rounded,
                      color: context.colors.textPrimary,
                      size: 22,
                    ),
                    tooltip: 'Cancel selection',
                  ),
                  const SizedBox(width: 4),
                  Text(
                    '${selectedTrackIds.length} selected',
                    style: TextStyle(
                      color: context.colors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: allAlbumSelected ? onDeselectAll : onSelectAll,
                    icon: Icon(
                      allAlbumSelected
                          ? Icons.deselect_rounded
                          : Icons.select_all_rounded,
                      size: 18,
                    ),
                    label: Text(allAlbumSelected ? 'None' : 'All'),
                    style: TextButton.styleFrom(
                      foregroundColor: primary,
                      textStyle: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ),
            )
          else
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 20, 4),
              child: Row(
                children: [
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: onBack,
                      borderRadius: BorderRadius.circular(10),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 8,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.arrow_back_ios_new_rounded,
                              color: context.colors.textSecondary,
                              size: 16,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Albums',
                              style: TextStyle(
                                color: context.colors.textSecondary,
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if (onShareAlbum != null) ...[
                    const Spacer(),
                    IconButton(
                      icon: const Icon(Icons.ios_share_rounded, size: 20),
                      color: context.colors.textSecondary,
                      onPressed: onShareAlbum,
                      tooltip: 'Share Album',
                    ),
                  ],
                ],
              ),
            ),

          Expanded(
            child: Stack(
              children: [
                CustomScrollView(
                  cacheExtent: 300.0,
                  slivers: [
                    // Album hero header + full-width balanced action buttons
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.center,
                              children: [
                                Container(
                                  width: 96,
                                  height: 96,
                                  decoration: BoxDecoration(
                                    color: primary.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(14),
                                    border: Border.all(
                                      color: context.colors.surfaceBorder
                                          .withValues(alpha: 0.3),
                                    ),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: hasArt
                                      ? Image.file(
                                          File(album.albumArtPath!),
                                          width: 96,
                                          height: 96,
                                          fit: BoxFit.cover,
                                          cacheWidth: 192,
                                          cacheHeight: 192,
                                          errorBuilder: (_, _, _) => Icon(
                                            Icons.album_rounded,
                                            color: primary.withValues(
                                              alpha: 0.7,
                                            ),
                                            size: 42,
                                          ),
                                        )
                                      : Icon(
                                          Icons.album_rounded,
                                          color: primary.withValues(alpha: 0.7),
                                          size: 42,
                                        ),
                                ),
                                const SizedBox(width: 16),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        album.name,
                                        style: TextStyle(
                                          color: context.colors.textPrimary,
                                          fontSize: 20,
                                          fontWeight: FontWeight.w700,
                                        ),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        album.artist,
                                        style: TextStyle(
                                          color: context.colors.textSecondary,
                                          fontSize: 14,
                                          fontWeight: FontWeight.w500,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        '${album.trackCount} track${album.trackCount != 1 ? "s" : ""}${durationLabel.isNotEmpty ? " \u00b7 $durationLabel" : ""}',
                                        style: TextStyle(
                                          color: context.colors.textMuted,
                                          fontSize: 12,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            if (!isSelectionMode) ...[
                              const SizedBox(height: 18),
                              Align(
                                alignment: Alignment.centerLeft,
                                child: ConstrainedBox(
                                  constraints: const BoxConstraints(
                                    maxWidth: 440,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: SizedBox(
                                          height: 44,
                                          child: ElevatedButton.icon(
                                            onPressed: onPlayAlbum,
                                            icon: const Icon(
                                              Icons.play_arrow_rounded,
                                              size: 20,
                                            ),
                                            label: const Text(
                                              'Play',
                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor: primary,
                                              foregroundColor:
                                                  context.colors.bgDarkest,
                                              elevation: 0,
                                              shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: SizedBox(
                                          height: 44,
                                          child: ElevatedButton.icon(
                                            onPressed: onAddAlbumToQueue,
                                            icon: const Icon(
                                              Icons.queue_music_rounded,
                                              size: 19,
                                            ),
                                            label: const Text(
                                              'Add to Queue',
                                              style: TextStyle(
                                                fontSize: 14,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                            style: ElevatedButton.styleFrom(
                                              backgroundColor:
                                                  context.colors.bgCard,
                                              foregroundColor:
                                                  context.colors.textPrimary,
                                              elevation: 0,
                                              side: BorderSide(
                                                color: context
                                                    .colors
                                                    .surfaceBorder
                                                    .withValues(alpha: 0.45),
                                              ),
                                              shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),

                    // Tracks section header
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                        child: Row(
                          children: [
                            Text(
                              'TRACKS',
                              style: TextStyle(
                                color: context.colors.textMuted,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                letterSpacing: 1.5,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              '${album.trackCount}',
                              style: TextStyle(
                                color: context.colors.textMuted.withValues(
                                  alpha: 0.6,
                                ),
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    // Track list
                    SliverPadding(
                      padding: EdgeInsets.fromLTRB(
                        16,
                        0,
                        16,
                        isSelectionMode ? 100 : 28,
                      ),
                      sliver: SliverFixedExtentList(
                        itemExtent: LibraryTrackTile.itemExtent,
                        delegate: SliverChildBuilderDelegate(
                          (context, index) {
                            final track = album.tracks[index];
                            final isSelected = selectedTrackIds.contains(
                              track.id,
                            );
                            return LibraryTrackTile(
                              key: ValueKey(
                                'album_track_${track.id ?? track.filePath}',
                              ),
                              track: track,
                              isSelectionMode: isSelectionMode,
                              isSelected: isSelected,
                              isFavorite: favorites.contains(track.id),
                              swipeThreshold: swipeThreshold,
                              leadingNumberLabel: album.formatTrackNumberLabel(
                                track,
                              ),
                              reserveLeadingNumberSpace: album.hasTrackNumbers,
                              leadingNumberWidth: album.isMultiDisc ? 34.0 : 24.0,
                              onToggleFavorite: () => onToggleFavorite(track),
                              onTap: isSelectionMode
                                  ? () => onToggleTrackSelection(track)
                                  : () => onTapTrack(track),
                              onLongPress: isSelectionMode
                                  ? null
                                  : () => onEnterSelectionMode(track),
                              onAddToQueue: () => onAddTrackToQueue(track),
                              onAddToPlaylist: () => onAddTrackToPlaylist(track),
                              onEditTrack: () => onEditTrack(track),
                              onCopyMetadata: () => onCopyMetadata(track),
                              onRemoveFromLibrary: () => onRemoveTrack(track),
                            );
                          },
                          childCount: album.tracks.length,
                          addAutomaticKeepAlives: false,
                        ),
                      ),
                    ),
                  ],
                ),
                if (isSelectionMode &&
                    selectedTrackIds.isNotEmpty &&
                    selectionActionBar != null)
                  selectionActionBar!,
              ],
            ),
          ),
        ],
      ),
    );
  }
}
