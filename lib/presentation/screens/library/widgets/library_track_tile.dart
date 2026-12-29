import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../domain/entities/track.dart';

class LibraryTrackTile extends StatefulWidget {
  /// Fixed height (including bottom spacing) used by `SliverFixedExtentList`
  /// so scrolling and dragging the scrollbar over large libraries is O(1).
  static const double itemExtent = 74.0;
  static const double _bottomGap = 6.0;

  final Track track;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onAddToQueue;
  final VoidCallback? onAddToPlaylist;
  final VoidCallback? onEditTrack;
  final VoidCallback? onCopyMetadata;
  final VoidCallback? onRemoveFromLibrary;
  final VoidCallback? onToggleFavorite;
  final bool isSelectionMode;
  final bool isSelected;
  final bool isFavorite;
  final double swipeThreshold;
  final String? leadingNumberLabel;
  final bool reserveLeadingNumberSpace;
  final double leadingNumberWidth;

  const LibraryTrackTile({
    super.key,
    required this.track,
    this.onTap,
    this.onLongPress,
    this.onAddToQueue,
    this.onAddToPlaylist,
    this.onEditTrack,
    this.onCopyMetadata,
    this.onRemoveFromLibrary,
    this.onToggleFavorite,
    this.isSelectionMode = false,
    this.isSelected = false,
    this.isFavorite = false,
    this.swipeThreshold = 0.20,
    this.leadingNumberLabel,
    this.reserveLeadingNumberSpace = false,
    this.leadingNumberWidth = 24.0,
  });

  /// Computes a responsive swipe threshold once at the list level instead of
  /// calling `MediaQuery.sizeOf(context)` inside every tile's `build`.
  static double swipeThresholdForWidth(double viewportWidth) {
    final tileWidth = (viewportWidth - 32).clamp(200.0, double.infinity);
    return (100.0 / tileWidth).clamp(0.12, 0.30);
  }

  @override
  State<LibraryTrackTile> createState() => _LibraryTrackTileState();
}

class _LibraryTrackTileState extends State<LibraryTrackTile> {
  bool _swipeReached = false;
  bool _isSwiping = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final primary = Theme.of(context).colorScheme.primary;
    final tileColor = Color.alphaBlend(
      widget.isSelected
          ? primary.withValues(alpha: 0.12)
          : colors.bgCard.withValues(alpha: 0.4),
      colors.bgDarkest,
    );

    final artPath = widget.track.albumArtPath;
    final hasArt = artPath != null && artPath.isNotEmpty;
    final canSwipe = !widget.isSelectionMode && widget.onAddToQueue != null;

    Widget tile = DecoratedBox(
      decoration: BoxDecoration(
        color: tileColor,
        borderRadius: BorderRadius.circular(12),
        border: widget.isSelected
            ? Border.all(color: primary.withValues(alpha: 0.3), width: 1.5)
            : null,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: Row(
              children: [
                if (widget.isSelectionMode)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Container(
                      width: 24,
                      height: 24,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: widget.isSelected ? primary : Colors.transparent,
                        border: Border.all(
                          color: widget.isSelected
                              ? primary
                              : colors.textMuted.withValues(alpha: 0.4),
                          width: 2,
                        ),
                      ),
                      child: widget.isSelected
                          ? const Icon(
                              Icons.check_rounded,
                              size: 16,
                              color: Colors.white,
                            )
                          : null,
                    ),
                  ),
                if (widget.leadingNumberLabel != null ||
                    widget.reserveLeadingNumberSpace)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: SizedBox(
                      width: widget.leadingNumberWidth,
                      child: Text(
                        widget.leadingNumberLabel ?? '',
                        textAlign: TextAlign.right,
                        style: TextStyle(
                          color: colors.textMuted,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.clip,
                      ),
                    ),
                  ),
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: primary.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: hasArt
                      ? Image.file(
                          File(artPath),
                          width: 42,
                          height: 42,
                          fit: BoxFit.cover,
                          cacheWidth: 84,
                          cacheHeight: 84,
                          filterQuality: FilterQuality.low,
                          gaplessPlayback: true,
                          errorBuilder: (_, _, _) => Icon(
                            Icons.music_note_rounded,
                            color: primary,
                            size: 20,
                          ),
                        )
                      : Icon(
                          Icons.music_note_rounded,
                          color: primary,
                          size: 20,
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.track.title,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        widget.track.artist,
                        style: TextStyle(color: colors.textMuted, fontSize: 12),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (!widget.isSelectionMode)
                  IconButton(
                    onPressed: widget.onToggleFavorite,
                    tooltip: widget.isFavorite
                        ? 'Remove from favorites'
                        : 'Add to favorites',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      widget.isFavorite
                          ? Icons.star_rounded
                          : Icons.star_border_rounded,
                      color: widget.isFavorite
                          ? colors.favorite
                          : colors.textMuted,
                      size: 22,
                    ),
                  )
                else if (widget.isFavorite)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Icon(
                      Icons.star_rounded,
                      color: colors.favorite,
                      size: 18,
                    ),
                  ),
                if (!widget.isSelectionMode)
                  PopupMenuButton<String>(
                    icon: Icon(
                      Icons.more_vert_rounded,
                      color: colors.textMuted,
                      size: 20,
                    ),
                    color: colors.bgCard,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                    onSelected: (value) {
                      if (value == 'add_queue') widget.onAddToQueue?.call();
                      if (value == 'add') widget.onAddToPlaylist?.call();
                      if (value == 'edit') widget.onEditTrack?.call();
                      if (value == 'copy_meta') widget.onCopyMetadata?.call();
                      if (value == 'remove') widget.onRemoveFromLibrary?.call();
                    },
                    itemBuilder: (context) => [
                      if (widget.onAddToQueue != null)
                        PopupMenuItem(
                          value: 'add_queue',
                          child: Text(
                            'Add to queue',
                            style: TextStyle(color: colors.textPrimary),
                          ),
                        ),
                      if (widget.onAddToPlaylist != null)
                        PopupMenuItem(
                          value: 'add',
                          child: Text(
                            'Add to playlist',
                            style: TextStyle(color: colors.textPrimary),
                          ),
                        ),
                      if (widget.onEditTrack != null)
                        PopupMenuItem(
                          value: 'edit',
                          child: Text(
                            'Edit metadata',
                            style: TextStyle(color: colors.textPrimary),
                          ),
                        ),
                      if (widget.onCopyMetadata != null)
                        PopupMenuItem(
                          value: 'copy_meta',
                          child: Text(
                            'Copy metadata from...',
                            style: TextStyle(color: colors.textPrimary),
                          ),
                        ),
                      if (widget.onRemoveFromLibrary != null)
                        PopupMenuItem(
                          value: 'remove',
                          child: Text(
                            'Remove from library',
                            style: TextStyle(color: colors.error),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      ),
    );

    if (canSwipe) {
      tile = Dismissible(
        key: ValueKey(
          'library_track_${widget.track.id ?? widget.track.filePath}',
        ),
        direction: DismissDirection.startToEnd,
        dismissThresholds: {DismissDirection.startToEnd: widget.swipeThreshold},
        movementDuration: const Duration(milliseconds: 220),
        onUpdate: (details) {
          final swiping = details.progress > 0;
          if (details.reached != _swipeReached || swiping != _isSwiping) {
            if (details.reached && !details.previousReached) {
              HapticFeedback.selectionClick();
            }
            setState(() {
              _swipeReached = details.reached;
              _isSwiping = swiping;
            });
          }
        },
        confirmDismiss: (direction) async {
          if (direction == DismissDirection.startToEnd) {
            widget.onAddToQueue?.call();
          }
          if (_swipeReached || _isSwiping) {
            setState(() {
              _swipeReached = false;
              _isSwiping = false;
            });
          }
          return false;
        },
        background: _isSwiping
            ? Container(
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 20),
                decoration: BoxDecoration(
                  color: _swipeReached
                      ? primary.withValues(alpha: 0.28)
                      : primary.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.queue_music_rounded,
                      color: primary,
                      size: _swipeReached ? 25 : 22,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Add to Queue',
                      style: TextStyle(
                        color: primary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              )
            : const SizedBox.shrink(),
        child: tile,
      );

      // Keep ClipRRect in the tree to avoid reparenting Dismissible mid-drag,
      // but set Clip.none at rest so scrolling pays zero clip-layer cost.
      tile = ClipRRect(
        borderRadius: BorderRadius.circular(12),
        clipBehavior: _isSwiping ? Clip.antiAlias : Clip.none,
        child: tile,
      );
    }

    return SizedBox(
      height: LibraryTrackTile.itemExtent,
      child: Padding(
        padding: const EdgeInsets.only(bottom: LibraryTrackTile._bottomGap),
        child: tile,
      ),
    );
  }
}
