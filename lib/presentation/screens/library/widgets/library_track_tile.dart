import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../core/theme/app_colors.dart';
import '../../../../domain/entities/track.dart';

class LibraryTrackTile extends StatefulWidget {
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
  });

  @override
  State<LibraryTrackTile> createState() => _LibraryTrackTileState();
}

class _LibraryTrackTileState extends State<LibraryTrackTile> {
  bool _swipeReached = false;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final tileWidth = (MediaQuery.sizeOf(context).width - 32).clamp(
      200.0,
      double.infinity,
    );
    final swipeThreshold = (100.0 / tileWidth).clamp(0.12, 0.30);
    final tileColor = Color.alphaBlend(
      widget.isSelected
          ? primary.withValues(alpha: 0.12)
          : context.colors.bgCard.withValues(alpha: 0.4),
      context.colors.bgDarkest,
    );

    final canSwipe = !widget.isSelectionMode && widget.onAddToQueue != null;

    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: Dismissible(
          key: ValueKey(
            'library_track_${widget.track.id ?? widget.track.filePath}',
          ),
          direction: canSwipe
              ? DismissDirection.startToEnd
              : DismissDirection.none,
          dismissThresholds: {DismissDirection.startToEnd: swipeThreshold},
          movementDuration: const Duration(milliseconds: 220),
          onUpdate: (details) {
            if (details.reached != _swipeReached) {
              setState(() => _swipeReached = details.reached);
              if (details.reached && !details.previousReached) {
                HapticFeedback.selectionClick();
              }
            }
          },
          confirmDismiss: (direction) async {
            if (direction == DismissDirection.startToEnd) {
              widget.onAddToQueue?.call();
            }
            if (_swipeReached) {
              setState(() => _swipeReached = false);
            }
            return false;
          },
          background: AnimatedContainer(
            duration: const Duration(milliseconds: 150),
            alignment: Alignment.centerLeft,
            padding: const EdgeInsets.symmetric(horizontal: 20),
            color: _swipeReached
                ? primary.withValues(alpha: 0.28)
                : primary.withValues(alpha: 0.14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedScale(
                  scale: _swipeReached ? 1.15 : 1.0,
                  duration: const Duration(milliseconds: 150),
                  child: Icon(
                    Icons.queue_music_rounded,
                    color: primary,
                    size: 22,
                  ),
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
          ),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            decoration: BoxDecoration(
              color: tileColor,
              borderRadius: BorderRadius.circular(12),
              border: widget.isSelected
                  ? Border.all(
                      color: primary.withValues(alpha: 0.3),
                      width: 1.5,
                    )
                  : null,
            ),
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: widget.onTap,
                onLongPress: widget.onLongPress,
                borderRadius: BorderRadius.circular(12),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      // Selection checkbox or album art
                      if (widget.isSelectionMode)
                        Padding(
                          padding: const EdgeInsets.only(right: 10),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: widget.isSelected
                                  ? primary
                                  : Colors.transparent,
                              border: Border.all(
                                color: widget.isSelected
                                    ? primary
                                    : context.colors.textMuted.withValues(
                                        alpha: 0.4,
                                      ),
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
                      Container(
                        width: 42,
                        height: 42,
                        decoration: BoxDecoration(
                          color: primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child:
                            widget.track.albumArtPath != null &&
                                File(widget.track.albumArtPath!).existsSync()
                            ? Image.file(
                                File(widget.track.albumArtPath!),
                                width: 42,
                                height: 42,
                                fit: BoxFit.cover,
                                cacheWidth: 84,
                                cacheHeight: 84,
                                filterQuality: FilterQuality.low,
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
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.track.title,
                              style: TextStyle(
                                color: context.colors.textPrimary,
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                              ),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              widget.track.artist,
                              style: TextStyle(
                                color: context.colors.textMuted,
                                fontSize: 12,
                              ),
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
                          icon: AnimatedSwitcher(
                            duration: const Duration(milliseconds: 200),
                            transitionBuilder: (child, anim) =>
                                ScaleTransition(scale: anim, child: child),
                            child: Icon(
                              widget.isFavorite
                                  ? Icons.star_rounded
                                  : Icons.star_border_rounded,
                              key: ValueKey(widget.isFavorite),
                              color: widget.isFavorite
                                  ? context.colors.favorite
                                  : context.colors.textMuted,
                              size: 22,
                            ),
                          ),
                        )
                      else if (widget.isFavorite)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Icon(
                            Icons.star_rounded,
                            color: context.colors.favorite,
                            size: 18,
                          ),
                        ),
                      if (!widget.isSelectionMode)
                        PopupMenuButton<String>(
                          icon: Icon(
                            Icons.more_vert_rounded,
                            color: context.colors.textMuted,
                            size: 20,
                          ),
                          color: context.colors.bgCard,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(12),
                          ),
                          onSelected: (value) {
                            if (value == 'add_queue') {
                              widget.onAddToQueue?.call();
                            }
                            if (value == 'add') widget.onAddToPlaylist?.call();
                            if (value == 'edit') widget.onEditTrack?.call();
                            if (value == 'copy_meta') {
                              widget.onCopyMetadata?.call();
                            }
                            if (value == 'remove') {
                              widget.onRemoveFromLibrary?.call();
                            }
                          },
                          itemBuilder: (context) => [
                            if (widget.onAddToQueue != null)
                              PopupMenuItem(
                                value: 'add_queue',
                                child: Text(
                                  'Add to queue',
                                  style: TextStyle(
                                    color: context.colors.textPrimary,
                                  ),
                                ),
                              ),
                            if (widget.onAddToPlaylist != null)
                              PopupMenuItem(
                                value: 'add',
                                child: Text(
                                  'Add to playlist',
                                  style: TextStyle(
                                    color: context.colors.textPrimary,
                                  ),
                                ),
                              ),
                            if (widget.onEditTrack != null)
                              PopupMenuItem(
                                value: 'edit',
                                child: Text(
                                  'Edit metadata',
                                  style: TextStyle(
                                    color: context.colors.textPrimary,
                                  ),
                                ),
                              ),
                            if (widget.onCopyMetadata != null)
                              PopupMenuItem(
                                value: 'copy_meta',
                                child: Text(
                                  'Copy metadata from...',
                                  style: TextStyle(
                                    color: context.colors.textPrimary,
                                  ),
                                ),
                              ),
                            if (widget.onRemoveFromLibrary != null)
                              PopupMenuItem(
                                value: 'remove',
                                child: Text(
                                  'Remove from library',
                                  style: TextStyle(color: context.colors.error),
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
