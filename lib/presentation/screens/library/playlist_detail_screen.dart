import 'dart:io';
import 'dart:math';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/bookmark_service.dart';
import '../../../data/datasources/local_database.dart';
import '../../../domain/entities/album_group.dart';
import '../../../domain/entities/playlist.dart';
import '../../../domain/entities/playlist_sort.dart';
import '../../../domain/entities/track.dart';
import '../../providers/player_provider.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/favorites_provider.dart';

import '../../shared/metadata_actions.dart';
import '../../shared/playlist_art_mosaic.dart';
import '../../shared/scroll_to_top_button.dart';

class PlaylistDetailScreen extends ConsumerStatefulWidget {
  final Playlist playlist;
  final VoidCallback? onBack;

  const PlaylistDetailScreen({
    super.key,
    required this.playlist,
    this.onBack,
  });

  @override
  ConsumerState<PlaylistDetailScreen> createState() =>
      _PlaylistDetailScreenState();
}

class _PlaylistDetailScreenState extends ConsumerState<PlaylistDetailScreen> {
  late Playlist _playlist;

  /// Tracks in the playlist's manual (custom / drag & drop) order.
  List<Track> _manualTracks = [];

  /// Tracks as displayed (and queued), i.e. [_manualTracks] after sorting.
  List<Track> _tracks = [];

  /// trackId -> rank of when it was added to this playlist.
  Map<int, int> _addedRanks = {};
  List<String> _bannerArtPaths = const [];
  Duration _totalDuration = Duration.zero;
  bool _isLoading = true;
  bool _isSelectionMode = false;
  final Set<int> _selectedTrackIds = {};
  final ScrollController _scrollController = ScrollController();
  final ScrollController _sortScrollController = ScrollController();
  bool _showScrollToTop = false;

  @override
  void initState() {
    super.initState();
    _playlist = widget.playlist;
    _scrollController.addListener(_onScroll);
    _loadTracks();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    final shouldShow =
        _scrollController.offset > ScrollToTopButton.defaultThreshold;
    if (shouldShow != _showScrollToTop) {
      setState(() => _showScrollToTop = shouldShow);
    }
  }

  void _scrollToTop() {
    if (!_scrollController.hasClients) return;
    _scrollController.animateTo(
      0,
      duration: const Duration(milliseconds: 350),
      curve: Curves.easeOutCubic,
    );
  }

  @override
  void dispose() {
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _sortScrollController.dispose();
    super.dispose();
  }

  Future<void> _loadTracks() async {
    setState(() => _isLoading = true);
    // Reload playlist to get latest trackIds
    final playlists = await LocalDatabase.getAllPlaylists();
    final current = playlists.where((p) => p.id == _playlist.id).firstOrNull;
    if (current != null) {
      _playlist = current;
    }

    final tracks = <Track>[];
    for (final trackId in _playlist.trackIds) {
      final track = await LocalDatabase.getTrackById(trackId);
      if (track != null) tracks.add(track);
    }
    final addedRanks = _playlist.id != null
        ? await LocalDatabase.getPlaylistAddedRanks(_playlist.id!)
        : <int, int>{};
    final bannerArtPaths = AlbumGroup.collectDistinctAlbumArtPaths(
      tracks,
      maxCount: 4,
    );
    final totalDuration = tracks.fold<Duration>(
      Duration.zero,
      (acc, t) => acc + t.duration,
    );
    if (mounted) {
      setState(() {
        _manualTracks = tracks;
        _addedRanks = addedRanks;
        _bannerArtPaths = bannerArtPaths;
        _totalDuration = totalDuration;
        _tracks = _sorted();
        final validIds = _tracks.map((t) => t.id).whereType<int>().toSet();
        _selectedTrackIds.retainAll(validIds);
        if (_tracks.isEmpty) {
          _isSelectionMode = false;
        }
        _isLoading = false;
      });
      // Adding/removing tracks here changes which tracks are starred.
      if (_playlist.isFavorites) {
        await ref.read(favoritesProvider.notifier).refresh();
      }
    }
  }

  static ColorFilter _bannerArtFilterForOpacity(double opacity) =>
      ColorFilter.matrix(<double>[
        1.248, -0.180, -0.018, 0, -6.375,
        -0.054, 1.122, -0.018, 0, -6.375,
        -0.054, -0.180, 1.284, 0, -6.375,
        0, 0, 0, opacity, 0,
      ]);

  Widget _buildBannerIconPill(BuildContext context, IconData icon) {
    final isDark = context.colors.isDark;
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0x8A0A0E17)
            : context.colors.bgDarkest.withValues(alpha: 0.80),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.14)
              : context.colors.surfaceBorder.withValues(alpha: 0.6),
          width: 0.6,
        ),
        shape: BoxShape.circle,
      ),
      child: Icon(
        icon,
        color: isDark ? Colors.white : context.colors.textPrimary,
        size: 20,
      ),
    );
  }

  Widget _buildPlaylistBanner(BuildContext context, Color color) {
    final isDark = context.colors.isDark;
    final hasArt = _bannerArtPaths.isNotEmpty;
    final bgDarkest = context.colors.bgDarkest;
    final durationLabel = AlbumGroup.formatTotalDuration(_totalDuration);
    final subtitle =
        '${_tracks.length} track${_tracks.length != 1 ? "s" : ""}${durationLabel.isNotEmpty ? " \u00b7 $durationLabel" : ""}';
    final onPlayColor =
        ThemeData.estimateBrightnessForColor(color) == Brightness.dark
        ? Colors.white
        : const Color(0xFF0A0E17);
    final hsl = HSLColor.fromColor(color);
    final eyebrowColor = isDark
        ? Color.lerp(color, Colors.white, 0.25)!
        : hsl.withLightness((hsl.lightness * 0.68).clamp(0.24, 0.40)).toColor();

    return LayoutBuilder(
      builder: (context, constraints) {
        final settings = context
            .dependOnInheritedWidgetOfExactType<FlexibleSpaceBarSettings>();
        final double t;
        if (settings != null && settings.maxExtent > settings.minExtent) {
          t = ((settings.currentExtent - settings.minExtent) /
                  (settings.maxExtent - settings.minExtent))
              .clamp(0.0, 1.0);
        } else {
          t = 1.0;
        }
        final expandedOpacity = ((t - 0.25) / 0.75).clamp(0.0, 1.0);
        final collapsedOpacity = ((0.35 - t) / 0.35).clamp(0.0, 1.0);
        final titleColor = isDark ? Colors.white : context.colors.textPrimary;
        final subColor = isDark
            ? Colors.white.withValues(alpha: 0.82)
            : context.colors.textSecondary;

        return ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Base color
              ColoredBox(color: context.colors.bgDark),
              // Full-bleed horizontal strip of distinct album covers (or subtle watermark).
              // Fold opacity into the ColorFilter matrix and decode at 220px with
              // bilinear filtering instead of nesting Opacity + ColorFiltered +
              // ImageFiltered(blur), avoiding per-frame offscreen FBO allocations
              // while SliverAppBar collapses during scrolling.
              if (t > 0.001) ...[
                if (hasArt)
                  RepaintBoundary(
                    child: ColorFiltered(
                      colorFilter: _bannerArtFilterForOpacity(
                        (isDark ? 0.62 : 0.52) * t,
                      ),
                      child: PlaylistArtMosaic(
                        paths: _bannerArtPaths,
                        horizontalStrip: true,
                        gap: 0,
                        cacheSize: 220,
                        filterQuality: FilterQuality.medium,
                      ),
                    ),
                  )
                else
                  Align(
                    alignment: const Alignment(0.82, -0.15),
                    child: Icon(
                      _playlist.isFavorites
                          ? Icons.star_rounded
                          : Icons.queue_music_rounded,
                      color: color.withValues(
                        alpha: (isDark ? 0.16 : 0.22) * t,
                      ),
                      size: 112,
                    ),
                  ),
                // Playlist color ambient tint (alpha scaled directly; no Opacity saveLayer)
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: RadialGradient(
                      center: const Alignment(-0.55, -0.75),
                      radius: 1.15,
                      colors: [
                        color.withValues(
                          alpha:
                              (hasArt
                                  ? (_playlist.isFavorites ? 0.32 : 0.22)
                                  : (isDark ? 0.34 : 0.22)) *
                              t,
                        ),
                        Colors.transparent,
                      ],
                    ),
                  ),
                ),
                // Vertical scrim melting seamlessly into bgDarkest in both dark & light themes
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: isDark
                          ? [
                              bgDarkest.withValues(
                                alpha: (hasArt ? 0.50 : 0.18) * t,
                              ),
                              bgDarkest.withValues(
                                alpha: (hasArt ? 0.34 : 0.28) * t,
                              ),
                              bgDarkest.withValues(
                                alpha: (hasArt ? 0.84 : 0.72) * t,
                              ),
                              bgDarkest.withValues(alpha: t),
                            ]
                          : [
                              bgDarkest.withValues(
                                alpha: (hasArt ? 0.36 : 0.10) * t,
                              ),
                              bgDarkest.withValues(
                                alpha: (hasArt ? 0.16 : 0.18) * t,
                              ),
                              bgDarkest.withValues(
                                alpha: (hasArt ? 0.86 : 0.76) * t,
                              ),
                              bgDarkest.withValues(alpha: t),
                            ],
                      stops: isDark
                          ? const [0.0, 0.38, 0.76, 1.0]
                          : const [0.0, 0.28, 0.68, 1.0],
                    ),
                  ),
                ),
              ],
              // Expanded bottom metadata + Play All pill
              Positioned(
                left: 20,
                right: 20,
                bottom: 14,
                child: IgnorePointer(
                  ignoring: t < 0.35,
                  child: Opacity(
                    opacity: expandedOpacity,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: isDark
                                      ? const Color(0x8C0A0E17)
                                      : bgDarkest.withValues(alpha: 0.78),
                                  borderRadius: BorderRadius.circular(999),
                                  border: Border.all(
                                    color: eyebrowColor.withValues(alpha: 0.35),
                                    width: 0.6,
                                  ),
                                ),
                                child: Text(
                                  _playlist.isFavorites
                                      ? 'FAVORITES'
                                      : 'PLAYLIST',
                                  style: TextStyle(
                                    color: eyebrowColor,
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 1.0,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                _playlist.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: titleColor,
                                  fontSize: 26,
                                  fontWeight: FontWeight.w700,
                                  height: 1.1,
                                  shadows: isDark && hasArt
                                      ? const [
                                          Shadow(
                                            color: Color(0x80000000),
                                            blurRadius: 8,
                                            offset: Offset(0, 1),
                                          ),
                                        ]
                                      : null,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: subColor,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (_tracks.isNotEmpty) ...[
                          const SizedBox(width: 12),
                          FilledButton.icon(
                            onPressed: _playAll,
                            style: FilledButton.styleFrom(
                              backgroundColor: color,
                              foregroundColor: onPlayColor,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 10,
                              ),
                              shape: const StadiumBorder(),
                              textStyle: const TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            icon: const Icon(
                              Icons.play_arrow_rounded,
                              size: 18,
                            ),
                            label: const Text('Play All'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              // Collapsed pinned title
              if (collapsedOpacity > 0)
                Positioned(
                  left: 56,
                  right: 56,
                  bottom: 0,
                  height: kToolbarHeight,
                  child: Opacity(
                    opacity: collapsedOpacity,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        _playlist.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: context.colors.textPrimary,
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  void _enterSelectionMode([Track? initialTrack]) {
    if (_tracks.isEmpty) return;
    setState(() {
      _isSelectionMode = true;
      _selectedTrackIds.clear();
      if (initialTrack?.id != null) {
        _selectedTrackIds.add(initialTrack!.id!);
      }
    });
  }

  void _exitSelectionMode() {
    setState(() {
      _isSelectionMode = false;
      _selectedTrackIds.clear();
    });
  }

  void _toggleTrackSelection(Track track) {
    final id = track.id;
    if (id == null) return;
    setState(() {
      if (_selectedTrackIds.contains(id)) {
        _selectedTrackIds.remove(id);
        if (_selectedTrackIds.isEmpty) {
          _isSelectionMode = false;
        }
      } else {
        _selectedTrackIds.add(id);
      }
    });
  }

  void _selectAllTracks() {
    setState(() {
      _selectedTrackIds
        ..clear()
        ..addAll(_tracks.map((t) => t.id).whereType<int>());
    });
  }

  void _deselectAllTracks() {
    setState(() {
      _selectedTrackIds.clear();
    });
  }

  List<Track> _sorted() => sortPlaylistTracks(
    _manualTracks,
    mode: _playlist.sortMode,
    ascending: _playlist.sortAscending,
    shuffleSeed: _playlist.shuffleSeed,
    addedRank: _addedRanks,
  );

  static int _newShuffleSeed() => Random().nextInt(1 << 31);

  /// Selects a sort mode. Tapping the active mode toggles its direction, or
  /// reshuffles when the mode is random.
  Future<void> _selectSortMode(PlaylistSortMode mode) async {
    var ascending = _playlist.sortAscending;
    var seed = _playlist.shuffleSeed;
    if (mode == _playlist.sortMode) {
      if (mode.supportsDirection) ascending = !ascending;
      if (mode == PlaylistSortMode.random) seed = _newShuffleSeed();
      if (mode == PlaylistSortMode.custom) return;
    } else {
      ascending = mode.defaultAscending;
      if (mode == PlaylistSortMode.random) seed = _newShuffleSeed();
    }
    await _applySort(mode: mode, ascending: ascending, shuffleSeed: seed);
  }

  Future<void> _applySort({
    required PlaylistSortMode mode,
    required bool ascending,
    required int shuffleSeed,
  }) async {
    setState(() {
      _playlist = _playlist.copyWith(
        sortMode: mode,
        sortAscending: ascending,
        shuffleSeed: shuffleSeed,
      );
      _tracks = _sorted();
    });
    if (_playlist.id != null) {
      await LocalDatabase.updatePlaylistSort(
        _playlist.id!,
        mode: mode,
        ascending: ascending,
        shuffleSeed: shuffleSeed,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final color = _playlist.isFavorites
        ? context.colors.favorite
        : AppColors.markerColors[(_playlist.id ?? 0) %
              context.colors.markerColors.length];
    final primary = Theme.of(context).colorScheme.primary;
    final allSelected =
        _tracks.isNotEmpty &&
        _tracks.every((t) => _selectedTrackIds.contains(t.id));

    return PopScope(
      canPop: !_isSelectionMode,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_isSelectionMode) {
          _exitSelectionMode();
        }
      },
      child: Scaffold(
        backgroundColor: context.colors.bgDarkest,
        body: Stack(
          children: [
            CustomScrollView(
              controller: _scrollController,
              cacheExtent: 300.0,
              slivers: [
                // App bar — switches cleanly to a pinned selection bar while selecting
                if (_isSelectionMode)
                  SliverAppBar(
                    pinned: true,
                    primary: widget.onBack == null,
                    backgroundColor: context.colors.bgDark,
                    leading: IconButton(
                      onPressed: _exitSelectionMode,
                      tooltip: 'Cancel selection',
                      icon: Icon(
                        Icons.close_rounded,
                        color: context.colors.textPrimary,
                        size: 22,
                      ),
                    ),
                    title: Text(
                      '${_selectedTrackIds.length} selected',
                      style: TextStyle(
                        color: context.colors.textPrimary,
                        fontWeight: FontWeight.w600,
                        fontSize: 16,
                      ),
                    ),
                    actions: [
                      TextButton.icon(
                        onPressed: allSelected
                            ? _deselectAllTracks
                            : _selectAllTracks,
                        icon: Icon(
                          allSelected
                              ? Icons.deselect_rounded
                              : Icons.select_all_rounded,
                          size: 18,
                        ),
                        label: Text(allSelected ? 'None' : 'All'),
                        style: TextButton.styleFrom(
                          foregroundColor: primary,
                          textStyle: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                    ],
                  )
                else
                  SliverAppBar(
                    expandedHeight: 196,
                    pinned: true,
                    primary: widget.onBack == null,
                    backgroundColor: context.colors.bgDark,
                    surfaceTintColor: Colors.transparent,
                    leading: IconButton(
                      onPressed: () {
                        if (widget.onBack != null) {
                          widget.onBack!();
                        } else {
                          Navigator.pop(context);
                        }
                      },
                      icon: _buildBannerIconPill(
                        context,
                        Icons.arrow_back_rounded,
                      ),
                    ),
                    actions: [
                      PopupMenuButton<String>(
                        icon: _buildBannerIconPill(
                          context,
                          Icons.more_vert_rounded,
                        ),
                        color: context.colors.bgCard,
                        itemBuilder: (ctx) => <PopupMenuEntry<String>>[
                          if (_tracks.isNotEmpty)
                            PopupMenuItem(
                              value: 'select',
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.checklist_rounded,
                                    color: context.colors.textSecondary,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Select Tracks',
                                    style: TextStyle(
                                      color: context.colors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          PopupMenuItem(
                            value: 'add',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.add_rounded,
                                  color: context.colors.textSecondary,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  'Add Tracks',
                                  style: TextStyle(
                                    color: context.colors.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'import',
                            child: Row(
                              children: [
                                Icon(
                                  Icons.file_upload_rounded,
                                  color: context.colors.textSecondary,
                                  size: 20,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  'Import & Add',
                                  style: TextStyle(
                                    color: context.colors.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          if (!_playlist.isFavorites) ...[
                            const PopupMenuDivider(),
                            PopupMenuItem(
                              value: 'rename',
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.edit_rounded,
                                    color: context.colors.textSecondary,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Rename Playlist',
                                    style: TextStyle(
                                      color: context.colors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            PopupMenuItem(
                              value: 'delete',
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.delete_outline_rounded,
                                    color: context.colors.error,
                                    size: 20,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    'Delete Playlist',
                                    style: TextStyle(
                                      color: context.colors.error,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                        onSelected: (value) {
                          if (value == 'select') _enterSelectionMode();
                          if (value == 'add') _showAddExistingTracksDialog();
                          if (value == 'import') _importAndAdd();
                          if (value == 'rename') _showRenamePlaylistDialog();
                          if (value == 'delete') _showDeletePlaylistDialog();
                        },
                      ),
                    ],
                    flexibleSpace: _buildPlaylistBanner(context, color),
                  ),

                // Description
                if (!_isSelectionMode && _playlist.description.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                      child: Text(
                        _playlist.description,
                        style: TextStyle(
                          color: context.colors.textMuted,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ),

                // Compact sort controls + Select action
                if (!_isSelectionMode &&
                    (_manualTracks.length > 1 || _tracks.isNotEmpty))
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 4, 16, 10),
                      child: Row(
                        children: [
                          Expanded(
                            child: _manualTracks.length > 1
                                ? _buildSortControls()
                                : const SizedBox.shrink(),
                          ),
                          if (_tracks.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            TextButton.icon(
                              onPressed: _enterSelectionMode,
                              style: TextButton.styleFrom(
                                backgroundColor: context.colors.bgCard
                                    .withValues(
                                      alpha: context.colors.isDark ? 0.55 : 0.9,
                                    ),
                                foregroundColor: context.colors.textSecondary,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                minimumSize: Size.zero,
                                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(999),
                                  side: BorderSide(
                                    color: context.colors.surfaceBorder
                                        .withValues(
                                          alpha: context.colors.isDark
                                              ? 0.3
                                              : 0.7,
                                        ),
                                    width: 0.6,
                                  ),
                                ),
                              ),
                              icon: const Icon(
                                Icons.checklist_rounded,
                                size: 16,
                              ),
                              label: const Text(
                                'Select',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),

                // Track list
                if (_isLoading)
                  SliverFillRemaining(
                    child: Center(
                      child: CircularProgressIndicator(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                  )
                else if (_tracks.isEmpty)
                  SliverFillRemaining(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.queue_music_rounded,
                            color: context.colors.textMuted.withValues(
                              alpha: 0.4,
                            ),
                            size: 48,
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'No tracks in this playlist',
                            style: TextStyle(
                              color: context.colors.textSecondary,
                              fontSize: 15,
                            ),
                          ),
                          const SizedBox(height: 8),
                          ElevatedButton.icon(
                            onPressed: _showAddExistingTracksDialog,
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('Add Tracks'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: color,
                              foregroundColor: context.colors.bgDarkest,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                else
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    sliver: SliverReorderableList(
                      itemCount: _tracks.length,
                      itemExtent: _PlaylistTrackTile.itemExtent,
                      onReorder: _onReorder,
                      itemBuilder: (context, index) {
                        final track = _tracks[index];
                        final isSelected = _selectedTrackIds.contains(track.id);
                        return _PlaylistTrackTile(
                          key: ValueKey(track.id),
                          track: track,
                          index: index + 1,
                          reorderIndex: index,
                          color: color,
                          isSelectionMode: _isSelectionMode,
                          isSelected: isSelected,
                          onTap: _isSelectionMode
                              ? () => _toggleTrackSelection(track)
                              : () => _openTrack(track, index),
                          onLongPress: _isSelectionMode
                              ? () => _toggleTrackSelection(track)
                              : () => _enterSelectionMode(track),
                          onEdit: () => _editTrackMetadata(track),
                          onCopyMetadata: () => _copyMetadataFromTrack(track),
                          onRemove: () => _removeTrack(track),
                          removeLabel: _playlist.isFavorites
                              ? 'Remove from favorites'
                              : 'Remove from playlist',
                        );
                      },
                    ),
                  ),

                // Bottom spacer (extra room when floating selection bar is visible)
                SliverToBoxAdapter(
                  child: SizedBox(height: _isSelectionMode ? 88 : 20),
                ),
              ],
            ),
            if (_isSelectionMode && _selectedTrackIds.isNotEmpty)
              _buildSelectionActionBar(),
            AnimatedPositioned(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOutCubic,
              right: 24,
              bottom: (!_isSelectionMode || _selectedTrackIds.isNotEmpty)
                  ? 84
                  : 20,
              child: ScrollToTopButton(
                visible: _showScrollToTop,
                onPressed: _scrollToTop,
              ),
            ),
          ],
        ),
        floatingActionButton: _isSelectionMode
            ? null
            : FloatingActionButton(
                onPressed: _showAddExistingTracksDialog,
                backgroundColor: color,
                foregroundColor: context.colors.bgDarkest,
                child: const Icon(Icons.add_rounded),
              ),
      ),
    );
  }

  Widget _buildSelectionActionBar() {
    final count = _selectedTrackIds.length;
    final removeLabel = _playlist.isFavorites
        ? 'Remove from favorites ($count)'
        : 'Remove from playlist ($count)';

    return Positioned(
      left: 16,
      right: 16,
      bottom: 16,
      child: Center(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: context.colors.bgCard,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: context.colors.surfaceBorder.withValues(alpha: 0.3),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.4),
                blurRadius: 20,
                offset: const Offset(0, 8),
              ),
            ],
          ),
          child: TextButton.icon(
            onPressed: _confirmRemoveSelectedTracks,
            icon: Icon(
              Icons.playlist_remove_rounded,
              color: context.colors.error,
              size: 22,
            ),
            label: Text(
              removeLabel,
              style: TextStyle(
                color: context.colors.error,
                fontSize: 14,
                fontWeight: FontWeight.w600,
              ),
            ),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _playAll() {
    if (_tracks.isEmpty) return;
    final notifier = ref.read(playerProvider.notifier);
    notifier.loadQueue(
      _tracks,
      playlistId: _playlist.id,
      isFavoritesQueue: _playlist.isFavorites,
    );
    // Switch to Player tab (preserve open playlist when embedded in-tab)
    ref.read(navigationProvider.notifier).state = 1;
    if (widget.onBack == null) {
      Navigator.pop(context);
    }
  }

  void _openTrack(Track track, int index) {
    final notifier = ref.read(playerProvider.notifier);
    notifier.loadQueue(
      _tracks,
      initialIndex: index,
      playlistId: _playlist.id,
      isFavoritesQueue: _playlist.isFavorites,
    );
    // Switch to Player tab (preserve open playlist when embedded in-tab)
    ref.read(navigationProvider.notifier).state = 1;
    if (widget.onBack == null) {
      Navigator.pop(context);
    }
  }

  void _showRenamePlaylistDialog() {
    final controller = TextEditingController(text: _playlist.name);
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: context.colors.bgCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Text(
            'Rename Playlist',
            style: TextStyle(color: context.colors.textPrimary),
          ),
          content: TextField(
            controller: controller,
            autofocus: true,
            style: TextStyle(color: context.colors.textPrimary),
            decoration: InputDecoration(
              filled: true,
              fillColor: context.colors.bgDark,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                final name = controller.text.trim();
                if (name.isEmpty) return;
                final db = await LocalDatabase.database;
                await db.update(
                  'playlists',
                  {'name': name, 'updatedAt': DateTime.now().toIso8601String()},
                  where: 'id = ?',
                  whereArgs: [_playlist.id],
                );
                if (ctx.mounted) Navigator.pop(ctx);

                // Reload playlist explicitly
                final updated = await LocalDatabase.getAllPlaylists();
                final current = updated
                    .where((p) => p.id == _playlist.id)
                    .firstOrNull;
                if (current != null && mounted) {
                  setState(() {
                    _playlist = current;
                  });
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: context.colors.bgDarkest,
              ),
              child: const Text('Save'),
            ),
          ],
        );
      },
    );
  }

  void _showDeletePlaylistDialog() {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: context.colors.bgCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Text(
            'Delete Playlist',
            style: TextStyle(color: context.colors.error),
          ),
          content: Text(
            'Are you sure you want to delete "${_playlist.name}"?\nThis action cannot be undone.',
            style: TextStyle(color: context.colors.textSecondary),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                if (ctx.mounted) Navigator.pop(ctx);
                await LocalDatabase.deletePlaylist(_playlist.id!);
                if (mounted) {
                  if (widget.onBack != null) {
                    widget.onBack!();
                  } else {
                    Navigator.pop(context);
                  }
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: context.colors.error,
                foregroundColor: context.colors.bgDarkest,
              ),
              child: const Text(
                'Delete',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        );
      },
    );
  }

  Future<void> _removeTrack(Track track) async {
    await LocalDatabase.removeTrackFromPlaylist(_playlist.id!, track.id!);
    _loadTracks();
  }

  Future<void> _confirmRemoveSelectedTracks() async {
    final idsToRemove = List<int>.from(_selectedTrackIds);
    if (idsToRemove.isEmpty || _playlist.id == null) return;
    final count = idsToRemove.length;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: context.colors.bgCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Text(
            'Remove $count track${count != 1 ? "s" : ""}?',
            style: TextStyle(color: context.colors.textPrimary),
          ),
          content: Text(
            _playlist.isFavorites
                ? 'Remove $count selected track${count != 1 ? "s" : ""} from Favorites?\nTracks will remain in your library.'
                : 'Remove $count selected track${count != 1 ? "s" : ""} from "${_playlist.name}"?\nTracks will remain in your library.',
            style: TextStyle(color: context.colors.textSecondary),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: context.colors.error,
                foregroundColor: context.colors.bgDarkest,
              ),
              child: const Text(
                'Remove',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        );
      },
    );

    if (confirmed != true) return;

    await LocalDatabase.removeTracksFromPlaylist(_playlist.id!, idsToRemove);
    if (!mounted) return;
    _exitSelectionMode();
    await _loadTracks();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          _playlist.isFavorites
              ? 'Removed $count track${count != 1 ? "s" : ""} from Favorites'
              : 'Removed $count track${count != 1 ? "s" : ""} from "${_playlist.name}"',
        ),
        backgroundColor: context.colors.success,
      ),
    );
  }

  Future<void> _editTrackMetadata(Track track) async {
    await editTrackMetadataFlow(
      context: context,
      ref: ref,
      track: track,
      onReload: _loadTracks,
    );
  }

  Future<void> _copyMetadataFromTrack(Track targetTrack) async {
    final allTracks = await LocalDatabase.getAllTracks();
    if (!mounted) return;
    await copyMetadataFromTrackFlow(
      context: context,
      ref: ref,
      targetTrack: targetTrack,
      allTracks: allTracks,
      onReload: _loadTracks,
    );
  }

  Future<void> _onReorder(int oldIndex, int newIndex) async {
    final wasSorted = _playlist.sortMode != PlaylistSortMode.custom;
    setState(() {
      if (newIndex > oldIndex) newIndex--;
      // Dragging always edits what the user sees. If a sort is active, the
      // visible order becomes the new manual order.
      final reordered = List<Track>.from(_tracks);
      final track = reordered.removeAt(oldIndex);
      reordered.insert(newIndex, track);
      _manualTracks = reordered;
      _tracks = List<Track>.from(reordered);
      if (wasSorted) {
        _playlist = _playlist.copyWith(sortMode: PlaylistSortMode.custom);
      }
    });

    if (_playlist.id == null) return;
    await LocalDatabase.reorderPlaylistTracks(
      _playlist.id!,
      _manualTracks.map((t) => t.id!).toList(),
    );
    if (wasSorted) {
      await LocalDatabase.updatePlaylistSort(
        _playlist.id!,
        mode: PlaylistSortMode.custom,
        ascending: _playlist.sortAscending,
        shuffleSeed: _playlist.shuffleSeed,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: const Text('Switched to custom order'),
            backgroundColor: context.colors.bgCard,
            duration: const Duration(seconds: 2),
          ),
        );
      }
    }
  }

  IconData _sortModeIcon(PlaylistSortMode mode) => switch (mode) {
    PlaylistSortMode.custom => Icons.drag_indicator_rounded,
    PlaylistSortMode.title => Icons.sort_by_alpha_rounded,
    PlaylistSortMode.artist => Icons.person_rounded,
    PlaylistSortMode.album => Icons.album_rounded,
    PlaylistSortMode.dateAdded => Icons.playlist_add_rounded,
    PlaylistSortMode.dateImported => Icons.download_rounded,
    PlaylistSortMode.dateModified => Icons.edit_calendar_rounded,
    PlaylistSortMode.duration => Icons.timer_outlined,
    PlaylistSortMode.bpm => Icons.speed_rounded,
    PlaylistSortMode.random => Icons.shuffle_rounded,
  };

  Widget _buildSortControls() {
    final primary = Theme.of(context).colorScheme.primary;
    final current = _playlist.sortMode;

    return Row(
      children: [
        Expanded(
          child: Listener(
            onPointerSignal: (event) {
              if (event is PointerScrollEvent &&
                  _sortScrollController.hasClients) {
                final delta = event.scrollDelta.dx != 0
                    ? event.scrollDelta.dx
                    : event.scrollDelta.dy;
                final target = (_sortScrollController.offset + delta).clamp(
                  0.0,
                  _sortScrollController.position.maxScrollExtent,
                );
                _sortScrollController.jumpTo(target);
              }
            },
            child: SingleChildScrollView(
              controller: _sortScrollController,
              scrollDirection: Axis.horizontal,
              child: Row(
                children: PlaylistSortMode.values.map((mode) {
                  final selected = current == mode;
                  final fg = selected
                      ? context.colors.bgDarkest
                      : context.colors.textSecondary;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      selected: selected,
                      avatar: Icon(_sortModeIcon(mode), size: 14, color: fg),
                      label: Text(
                        mode.label,
                        style: TextStyle(
                          color: fg,
                          fontSize: 12,
                          fontWeight: selected
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                      tooltip: switch (mode) {
                        PlaylistSortMode.custom =>
                          'Manual order (drag to reorder)',
                        PlaylistSortMode.dateAdded =>
                          'Date added to this playlist',
                        PlaylistSortMode.dateImported =>
                          'Date imported to the library',
                        PlaylistSortMode.dateModified =>
                          'Date metadata was last edited',
                        PlaylistSortMode.random =>
                          selected ? 'Tap to reshuffle' : 'Random order',
                        _ => null,
                      },
                      selectedColor: primary,
                      backgroundColor: context.colors.bgDark,
                      side: BorderSide(
                        color: selected
                            ? primary
                            : context.colors.surfaceBorder.withValues(
                                alpha: 0.3,
                              ),
                      ),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      onSelected: (_) => _selectSortMode(mode),
                    ),
                  );
                }).toList(),
              ),
            ),
          ),
        ),
        if (current.supportsDirection ||
            current == PlaylistSortMode.random) ...[
          const SizedBox(width: 4),
          Tooltip(
            message: current == PlaylistSortMode.random
                ? 'Reshuffle'
                : (_playlist.sortAscending ? 'Ascending' : 'Descending'),
            child: GestureDetector(
              onTap: () => _selectSortMode(current),
              child: Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: context.colors.bgDark,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: context.colors.surfaceBorder.withValues(alpha: 0.3),
                  ),
                ),
                child: Icon(
                  current == PlaylistSortMode.random
                      ? Icons.refresh_rounded
                      : (_playlist.sortAscending
                            ? Icons.arrow_upward_rounded
                            : Icons.arrow_downward_rounded),
                  color: context.colors.textSecondary,
                  size: 18,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  void _showAddExistingTracksDialog() async {
    final allTracks = await LocalDatabase.getAllTracks();
    final existingIds = _playlist.trackIds.toSet();
    final available = allTracks
        .where((t) => !existingIds.contains(t.id))
        .toList();

    if (!mounted) return;

    if (available.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('No more tracks to add. Import new tracks first.'),
          backgroundColor: context.colors.warning,
        ),
      );
      return;
    }

    final selected = <int>{};
    final searchController = TextEditingController();
    var filtered = List<Track>.from(available);

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            return AlertDialog(
              backgroundColor: context.colors.bgCard,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: Text(
                'Add Tracks',
                style: TextStyle(
                  color: context.colors.textPrimary,
                  fontWeight: FontWeight.w600,
                ),
              ),
              content: SizedBox(
                width: 400,
                height: 360,
                child: Column(
                  children: [
                    TextField(
                      controller: searchController,
                      style: TextStyle(
                        color: context.colors.textPrimary,
                        fontSize: 14,
                      ),
                      decoration: InputDecoration(
                        hintText: 'Search tracks...',
                        hintStyle: TextStyle(
                          color: context.colors.textMuted.withValues(
                            alpha: 0.5,
                          ),
                        ),
                        prefixIcon: Icon(
                          Icons.search_rounded,
                          color: context.colors.textMuted,
                          size: 20,
                        ),
                        suffixIcon: searchController.text.isNotEmpty
                            ? GestureDetector(
                                onTap: () {
                                  setDialogState(() {
                                    searchController.clear();
                                    filtered = List<Track>.from(available);
                                  });
                                },
                                child: Icon(
                                  Icons.close_rounded,
                                  color: context.colors.textMuted,
                                  size: 18,
                                ),
                              )
                            : null,
                        filled: true,
                        fillColor: context.colors.bgDark,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 10,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: BorderSide.none,
                        ),
                      ),
                      onChanged: (query) {
                        setDialogState(() {
                          final q = query.toLowerCase();
                          filtered = available
                              .where(
                                (t) =>
                                    t.title.toLowerCase().contains(q) ||
                                    t.artist.toLowerCase().contains(q),
                              )
                              .toList();
                        });
                      },
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: filtered.isEmpty
                          ? Center(
                              child: Text(
                                'No tracks found',
                                style: TextStyle(
                                  color: context.colors.textMuted,
                                  fontSize: 13,
                                ),
                              ),
                            )
                          : ListView.builder(
                              itemCount: filtered.length,
                              itemBuilder: (context, index) {
                                final track = filtered[index];
                                final isSelected = selected.contains(track.id);
                                return CheckboxListTile(
                                  value: isSelected,
                                  onChanged: (v) {
                                    setDialogState(() {
                                      if (v == true) {
                                        selected.add(track.id!);
                                      } else {
                                        selected.remove(track.id);
                                      }
                                    });
                                  },
                                  title: Text(
                                    track.title,
                                    style: TextStyle(
                                      color: context.colors.textPrimary,
                                      fontSize: 14,
                                    ),
                                  ),
                                  subtitle: Text(
                                    track.artist,
                                    style: TextStyle(
                                      color: context.colors.textMuted,
                                      fontSize: 12,
                                    ),
                                  ),
                                  activeColor: Theme.of(
                                    context,
                                  ).colorScheme.primary,
                                  checkColor: context.colors.bgDarkest,
                                  controlAffinity:
                                      ListTileControlAffinity.leading,
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: selected.isEmpty
                      ? null
                      : () async {
                          for (final trackId in selected) {
                            await LocalDatabase.addTrackToPlaylist(
                              _playlist.id!,
                              trackId,
                            );
                          }
                          if (ctx.mounted) Navigator.pop(ctx);
                          _loadTracks();
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: context.colors.bgDarkest,
                  ),
                  child: Text(
                    'Add ${selected.length} track${selected.length != 1 ? "s" : ""}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _importAndAdd() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: [
          'mp3',
          'flac',
          'wav',
          'ogg',
          'aac',
          'm4a',
          'opus',
          'wma',
          'aiff',
        ],
        dialogTitle: 'Import & add to playlist',
        allowMultiple: true,
      );
      if (result == null || result.files.isEmpty) return;

      for (final file in result.files) {
        if (file.path == null) continue;
        final f = File(file.path!);
        if (!await f.exists()) continue;

        var existing = await LocalDatabase.getTrackByPath(file.path!);
        if (existing == null) {
          final fileName = file.path!.split('/').last;
          final nameWithoutExt = fileName.contains('.')
              ? fileName.substring(0, fileName.lastIndexOf('.'))
              : fileName;

          // Create security-scoped bookmark for persistent access (macOS)
          final bookmarkData = await BookmarkService.createBookmark(file.path!);

          final now = DateTime.now();
          final track = Track(
            title: nameWithoutExt,
            artist: 'Unknown Artist',
            filePath: file.path!,
            bookmarkData: bookmarkData,
            duration: Duration.zero,
            createdAt: now,
            updatedAt: now,
          );
          final id = await LocalDatabase.insertTrack(track);
          existing = track.copyWith(id: id);
        } else if (existing.bookmarkData == null) {
          // Existing track without bookmark — create one now
          final bookmark = await BookmarkService.createBookmark(file.path!);
          if (bookmark != null) {
            existing = existing.copyWith(bookmarkData: bookmark);
            await LocalDatabase.updateTrack(existing);
          }
        }

        await LocalDatabase.addTrackToPlaylist(_playlist.id!, existing.id!);
      }

      _loadTracks();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error: $e'),
            backgroundColor: context.colors.error,
          ),
        );
      }
    }
  }
}

// ── Track tile for playlist ──

class _PlaylistTrackTile extends StatelessWidget {
  final Track track;
  final int index;
  final int reorderIndex;
  final Color color;
  final bool isSelectionMode;
  final bool isSelected;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onEdit;
  final VoidCallback? onCopyMetadata;
  final VoidCallback? onRemove;
  final String removeLabel;

  const _PlaylistTrackTile({
    super.key,
    required this.track,
    required this.index,
    required this.reorderIndex,
    required this.color,
    this.isSelectionMode = false,
    this.isSelected = false,
    this.onTap,
    this.onLongPress,
    this.onEdit,
    this.onCopyMetadata,
    this.onRemove,
    this.removeLabel = 'Remove from playlist',
  });

  static const double itemExtent = 74.0;

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final tileColor = isSelected
        ? Color.alphaBlend(
            primary.withValues(alpha: 0.12),
            context.colors.bgDarkest,
          )
        : context.colors.bgCard.withValues(alpha: 0.4);
    final artPath = track.albumArtPath;
    final hasArt = artPath != null && artPath.isNotEmpty;

    return Container(
      height: itemExtent - 6,
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: tileColor,
        borderRadius: BorderRadius.circular(12),
        border: isSelected
            ? Border.all(
                color: primary.withValues(alpha: 0.3),
                width: 1.5,
              )
            : null,
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          onLongPress: onLongPress,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(
              children: [
                // Selection checkbox or track number
                SizedBox(
                  width: 24,
                  child: isSelectionMode
                      ? Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: isSelected ? primary : Colors.transparent,
                            border: Border.all(
                              color: isSelected
                                  ? primary
                                  : context.colors.textMuted.withValues(
                                      alpha: 0.4,
                                    ),
                              width: 2,
                            ),
                          ),
                          child: isSelected
                              ? const Icon(
                                  Icons.check_rounded,
                                  size: 16,
                                  color: Colors.white,
                                )
                              : null,
                        )
                      : Text(
                          '$index',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: color.withValues(alpha: 0.7),
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                ),
                const SizedBox(width: 10),
                // Album artwork
                Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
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
                            color: color,
                            size: 20,
                          ),
                        )
                      : Icon(
                          Icons.music_note_rounded,
                          color: color,
                          size: 20,
                        ),
                ),
                const SizedBox(width: 12),
                // Track info
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        track.title,
                        style: TextStyle(
                          color: context.colors.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        track.artist,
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

                // Drag & More controls (hidden during selection mode)
                if (!isSelectionMode) ...[
                  ReorderableDragStartListener(
                    index: reorderIndex,
                    child: Padding(
                      padding: const EdgeInsets.all(6),
                      child: Icon(
                        Icons.drag_handle_rounded,
                        color: context.colors.textDisabled,
                        size: 20,
                      ),
                    ),
                  ),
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
                      if (value == 'edit') onEdit?.call();
                      if (value == 'copy_meta') onCopyMetadata?.call();
                      if (value == 'remove') onRemove?.call();
                    },
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: 'edit',
                        child: Text(
                          'Edit metadata',
                          style: TextStyle(color: context.colors.textPrimary),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'copy_meta',
                        child: Text(
                          'Copy metadata from...',
                          style: TextStyle(color: context.colors.textPrimary),
                        ),
                      ),
                      PopupMenuItem(
                        value: 'remove',
                        child: Text(
                          removeLabel,
                          style: TextStyle(color: context.colors.warning),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
