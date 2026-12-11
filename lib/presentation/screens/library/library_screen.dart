import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/utils/bookmark_service.dart';
import '../../../data/datasources/local_database.dart';
import '../../../domain/entities/album_group.dart';
import '../../../domain/entities/playlist.dart';
import '../../../domain/entities/track.dart';
import '../../providers/player_provider.dart';
import '../../providers/navigation_provider.dart';
import '../../providers/favorites_provider.dart';
import '../../shared/edit_track_dialog.dart';
import 'album_detail_screen.dart';
import 'playlist_detail_screen.dart';
import 'widgets/library_track_tile.dart';

enum TrackSortField { title, artist, album, dateAdded }

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen>
    with SingleTickerProviderStateMixin {
  static const String _groupModePrefsKey = 'library_group_mode';

  List<Playlist> _playlists = [];
  List<Track> _allTracks = [];
  Map<int, List<String>> _playlistArtPaths = {};
  int _playlistArtGeneration = 0;
  bool _isLoading = true;
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  TrackSortField _sortField = TrackSortField.artist;
  bool _sortAscending = false;
  LibraryGroupMode _groupMode = LibraryGroupMode.tracks;
  AlbumSortField _albumSortField = AlbumSortField.artist;
  bool _albumSortAscending = true;
  PlaylistListSortField _playlistSortField = PlaylistListSortField.recent;
  bool _playlistSortAscending = false;

  // In-tab opened detail (album or playlist) state & slide transition
  String? _openedAlbumKey;
  AlbumGroup? _cachedOpenedAlbum;
  int? _openedPlaylistId;
  Playlist? _cachedOpenedPlaylist;
  late final AnimationController _albumTransitionController;
  late final Animation<Offset> _albumSlideIn;
  late final Animation<Offset> _librarySlideBack;

  bool get _hasOpenedDetail =>
      _openedAlbumKey != null || _openedPlaylistId != null;

  // Multi-select state
  bool _isSelectionMode = false;
  final Set<int> _selectedTrackIds = {};

  void _enterSelectionMode(Track track) {
    setState(() {
      _isSelectionMode = true;
      _selectedTrackIds.add(track.id!);
    });
  }

  void _exitSelectionMode() {
    setState(() {
      _isSelectionMode = false;
      _selectedTrackIds.clear();
    });
  }

  void _toggleTrackSelection(Track track) {
    setState(() {
      if (_selectedTrackIds.contains(track.id!)) {
        _selectedTrackIds.remove(track.id!);
        if (_selectedTrackIds.isEmpty) _isSelectionMode = false;
      } else {
        _selectedTrackIds.add(track.id!);
      }
    });
  }

  void _selectAllTracks([List<Track>? tracks]) {
    final target = tracks ?? _filteredTracks;
    setState(() {
      _selectedTrackIds.addAll(target.map((t) => t.id!));
    });
  }

  void _deselectAllTracks() {
    setState(() {
      _selectedTrackIds.clear();
    });
  }

  List<Track> get _selectedTracks {
    final activeAlbum = _findOpenedAlbum();
    final source = activeAlbum != null ? activeAlbum.tracks : _allTracks;
    return source.where((t) => _selectedTrackIds.contains(t.id)).toList();
  }

  List<Track> get _filteredTracks {
    var tracks = List<Track>.from(_allTracks);

    // Filter by search query
    if (_searchQuery.isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      tracks = tracks
          .where(
            (t) =>
                t.title.toLowerCase().contains(q) ||
                t.artist.toLowerCase().contains(q) ||
                t.album.toLowerCase().contains(q),
          )
          .toList();
    }

    // Sort
    tracks.sort((a, b) {
      int cmp;
      switch (_sortField) {
        case TrackSortField.title:
          cmp = a.title.toLowerCase().compareTo(b.title.toLowerCase());
        case TrackSortField.artist:
          cmp = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
        case TrackSortField.album:
          cmp = a.album.toLowerCase().compareTo(b.album.toLowerCase());
        case TrackSortField.dateAdded:
          cmp = a.createdAt.compareTo(b.createdAt);
      }
      return _sortAscending ? cmp : -cmp;
    });

    return tracks;
  }

  List<AlbumGroup> get _allAlbums => AlbumGroup.groupTracks(
    _allTracks,
    sortField: _albumSortField,
    ascending: _albumSortAscending,
  );

  List<Playlist> get _filteredPlaylists {
    var list = List<Playlist>.from(_playlists);
    if (_searchQuery.isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      list = list
          .where(
            (p) =>
                p.name.toLowerCase().contains(q) ||
                p.description.toLowerCase().contains(q),
          )
          .toList();
    }

    list.sort((a, b) {
      // Keep Favorites pinned at the top of the playlists list
      if (a.isFavorites != b.isFavorites) {
        return a.isFavorites ? -1 : 1;
      }

      int cmp;
      switch (_playlistSortField) {
        case PlaylistListSortField.recent:
          cmp = a.updatedAt.compareTo(b.updatedAt);
          if (cmp == 0) {
            cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          }
        case PlaylistListSortField.title:
          cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        case PlaylistListSortField.trackCount:
          cmp = a.trackIds.length.compareTo(b.trackIds.length);
          if (cmp == 0) {
            cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          }
      }

      return _playlistSortAscending ? cmp : -cmp;
    });

    return list;
  }

  @override
  void initState() {
    super.initState();
    _albumTransitionController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
      reverseDuration: const Duration(milliseconds: 220),
    );
    final curved = CurvedAnimation(
      parent: _albumTransitionController,
      curve: Curves.easeOutCubic,
      reverseCurve: Curves.easeInCubic,
    );
    _albumSlideIn = Tween<Offset>(
      begin: const Offset(1.0, 0.0),
      end: Offset.zero,
    ).animate(curved);
    _librarySlideBack = Tween<Offset>(
      begin: Offset.zero,
      end: const Offset(-0.18, 0.0),
    ).animate(curved);
    _loadGroupMode();
    _loadData();
  }

  AlbumGroup? _findOpenedAlbum() {
    if (_openedAlbumKey == null) return null;
    for (final album in _allAlbums) {
      if (album.key == _openedAlbumKey) {
        _cachedOpenedAlbum = album;
        return album;
      }
    }
    return null;
  }

  Playlist? _findOpenedPlaylist() {
    if (_openedPlaylistId == null) return null;
    for (final playlist in _playlists) {
      if (playlist.id == _openedPlaylistId) {
        _cachedOpenedPlaylist = playlist;
        return playlist;
      }
    }
    return null;
  }

  Future<void> _loadGroupMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_groupModePrefsKey);
      if (saved == null || !mounted) return;
      final parsed = LibraryGroupMode.values.firstWhere(
        (m) => m.name == saved,
        orElse: () => LibraryGroupMode.tracks,
      );
      if (parsed != _groupMode) {
        setState(() => _groupMode = parsed);
      }
    } catch (_) {
      // Ignore preference read errors (e.g. in environments without storage)
    }
  }

  void _setGroupMode(LibraryGroupMode mode) {
    if (_groupMode == mode) return;
    setState(() {
      _groupMode = mode;
      if (mode != LibraryGroupMode.tracks && _isSelectionMode) {
        _isSelectionMode = false;
        _selectedTrackIds.clear();
      }
    });
    unawaited(
      SharedPreferences.getInstance()
          .then((prefs) => prefs.setString(_groupModePrefsKey, mode.name))
          .catchError((_) => false),
    );
  }

  @override
  void dispose() {
    _albumTransitionController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    try {
      final playlists = await LocalDatabase.getAllPlaylists();
      final rawTracks = await LocalDatabase.getAllTracks();

      final validTracks = <Track>[];
      for (final track in rawTracks) {
        if (File(track.filePath).existsSync()) {
          validTracks.add(track);
        } else if (track.bookmarkData != null) {
          final resolvedPath = await BookmarkService.resolveBookmark(
            track.bookmarkData!,
            onStaleBookmark: (newData) async {
              await LocalDatabase.updateTrack(
                track.copyWith(bookmarkData: newData),
              );
            },
          );
          if (resolvedPath != null && File(resolvedPath).existsSync()) {
            // Update filePath if it changed after bookmark resolution
            if (resolvedPath != track.filePath) {
              final updatedTrack = track.copyWith(filePath: resolvedPath);
              await LocalDatabase.updateTrack(updatedTrack);
              validTracks.add(updatedTrack);
            } else {
              validTracks.add(track);
            }
          } else {
            // Bookmark resolution failed — file is truly gone
            await LocalDatabase.deleteTrack(track.id!);
          }
        } else {
          // No bookmark and file not accessible — remove from library
          await LocalDatabase.deleteTrack(track.id!);
        }
      }

      if (mounted) {
        setState(() {
          _playlists = playlists;
          _allTracks = validTracks;
          _isLoading = false;
        });
        unawaited(_resolvePlaylistArtworks(playlists, validTracks));
        if ((_openedAlbumKey != null && _findOpenedAlbum() == null) ||
            (_openedPlaylistId != null && _findOpenedPlaylist() == null)) {
          _closeDetail();
        }
        // Playlist membership may have changed (e.g. tracks added to Favorites
        // via "Add to playlist" or removed tracks), so resync the stars.
        await ref.read(favoritesProvider.notifier).refresh();
      }
    } catch (e, st) {
      debugPrint('Error loading library data: $e\n$st');
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _resolvePlaylistArtworks(
    List<Playlist> playlists,
    List<Track> tracks,
  ) async {
    final generation = ++_playlistArtGeneration;
    final trackById = <int, Track>{
      for (final t in tracks)
        if (t.id != null) t.id!: t,
    };

    final resolved = <int, List<String>>{};
    for (final playlist in playlists) {
      final id = playlist.id;
      if (id == null || playlist.isFavorites) continue;
      final playlistTracks = <Track>[
        for (final trackId in playlist.trackIds)
          if (trackById[trackId] != null) trackById[trackId]!,
      ];
      final paths = await AlbumGroup.collectVisuallyDistinctAlbumArtPaths(
        playlistTracks,
      );
      if (!mounted || generation != _playlistArtGeneration) return;
      resolved[id] = paths;
    }

    if (mounted && generation == _playlistArtGeneration) {
      setState(() => _playlistArtPaths = resolved);
    }
  }

  /// Reloads only the playlists (cheap) — used to keep counts in sync.
  Future<void> _reloadPlaylists() async {
    final playlists = await LocalDatabase.getAllPlaylists();
    if (mounted) {
      setState(() => _playlists = playlists);
      unawaited(_resolvePlaylistArtworks(playlists, _allTracks));
    }
  }

  Future<void> _bulkToggleFavorite() async {
    final ids = Set<int>.from(_selectedTrackIds);
    if (ids.isEmpty) return;
    final favorites = ref.read(favoritesProvider);
    final star = !ids.every(favorites.contains);
    await ref.read(favoritesProvider.notifier).setFavoriteMany(ids, star);
    _exitSelectionMode();
    if (mounted) {
      final count = ids.length;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            star
                ? 'Added $count track${count > 1 ? "s" : ""} to Favorites'
                : 'Removed $count track${count > 1 ? "s" : ""} from Favorites',
          ),
          backgroundColor: context.colors.success,
        ),
      );
    }
  }

  Future<void> _removeTrackFromLibrary(Track track) async {
    // Delete from database
    await LocalDatabase.deleteTrack(track.id!);
    // Refresh data
    await _loadData();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Removed "${track.title}" from library'),
          backgroundColor: context.colors.success,
        ),
      );
    }
  }

  Future<void> _editTrackMetadata(Track track) async {
    final updatedTrack = await showDialog<Track>(
      context: context,
      builder: (ctx) => EditTrackDialog(track: track),
    );

    if (updatedTrack != null) {
      await LocalDatabase.updateTrack(updatedTrack);
      await _loadData();
      ref
          .read(playerProvider.notifier)
          .updateCurrentTrackMetadata(updatedTrack);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Track updated'),
            backgroundColor: context.colors.success,
          ),
        );
      }
    }
  }

  Future<void> _copyMetadataFromTrack(Track targetTrack) async {
    final searchController = TextEditingController();
    final otherTracks = _allTracks
        .where((t) => t.id != targetTrack.id)
        .toList();
    var filtered = List<Track>.from(otherTracks);
    final fields = {'title': false, 'artist': true, 'album': true};

    final result = await showDialog<Map<String, dynamic>>(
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
                'Copy metadata to "${targetTrack.title}"',
                style: TextStyle(
                  color: context.colors.textPrimary,
                  fontWeight: FontWeight.w600,
                  fontSize: 16,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              content: SizedBox(
                width: 400,
                height: 420,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Field selection
                    Text(
                      'Fields to copy:',
                      style: TextStyle(
                        color: context.colors.textMuted,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      children: fields.keys.map((field) {
                        final checked = fields[field]!;
                        final label =
                            field[0].toUpperCase() + field.substring(1);
                        return FilterChip(
                          selected: checked,
                          label: Text(
                            label,
                            style: TextStyle(
                              color: checked
                                  ? context.colors.bgDarkest
                                  : context.colors.textSecondary,
                              fontSize: 12,
                              fontWeight: checked
                                  ? FontWeight.w600
                                  : FontWeight.w400,
                            ),
                          ),
                          selectedColor: Theme.of(context).colorScheme.primary,
                          backgroundColor: context.colors.bgDark,
                          checkmarkColor: context.colors.bgDarkest,
                          side: BorderSide(
                            color: checked
                                ? Theme.of(context).colorScheme.primary
                                : context.colors.surfaceBorder.withValues(
                                    alpha: 0.3,
                                  ),
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                          onSelected: (v) {
                            setDialogState(() => fields[field] = v);
                          },
                        );
                      }).toList(),
                    ),
                    const SizedBox(height: 14),
                    // Search
                    Text(
                      'Select source track:',
                      style: TextStyle(
                        color: context.colors.textMuted,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 8),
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
                                    filtered = List<Track>.from(otherTracks);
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
                          filtered = otherTracks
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
                    // Track list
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
                                final hasSelection = fields.values.any(
                                  (v) => v,
                                );
                                return ListTile(
                                  dense: true,
                                  enabled: hasSelection,
                                  title: Text(
                                    track.title,
                                    style: TextStyle(
                                      color: hasSelection
                                          ? context.colors.textPrimary
                                          : context.colors.textDisabled,
                                      fontSize: 14,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  subtitle: Text(
                                    '${track.artist}${track.album.isNotEmpty ? " · ${track.album}" : ""}',
                                    style: TextStyle(
                                      color: hasSelection
                                          ? context.colors.textMuted
                                          : context.colors.textDisabled,
                                      fontSize: 12,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  leading: Icon(
                                    Icons.music_note_rounded,
                                    color: hasSelection
                                        ? Theme.of(context).colorScheme.primary
                                              .withValues(alpha: 0.6)
                                        : context.colors.textDisabled,
                                    size: 20,
                                  ),
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  onTap: hasSelection
                                      ? () => Navigator.pop(ctx, {
                                          'track': track,
                                          'fields': Map<String, bool>.from(
                                            fields,
                                          ),
                                        })
                                      : null,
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
              ],
            );
          },
        );
      },
    );

    if (result == null) return;

    final sourceTrack = result['track'] as Track;
    final selectedFields = result['fields'] as Map<String, bool>;

    final updatedTrack = targetTrack.copyWith(
      title: selectedFields['title'] == true ? sourceTrack.title : null,
      artist: selectedFields['artist'] == true ? sourceTrack.artist : null,
      album: selectedFields['album'] == true ? sourceTrack.album : null,
      updatedAt: DateTime.now(),
    );

    await LocalDatabase.updateTrack(updatedTrack);
    await _loadData();
    ref.read(playerProvider.notifier).updateCurrentTrackMetadata(updatedTrack);

    if (mounted) {
      final copiedFields = selectedFields.entries
          .where((e) => e.value)
          .map((e) => e.key)
          .join(', ');
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Copied $copiedFields from "${sourceTrack.title}"'),
          backgroundColor: context.colors.success,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Keep playlist counts (e.g. Favorites) in sync when stars change anywhere.
    ref.listen<Set<int>>(favoritesProvider, (prev, next) => _reloadPlaylists());
    final favorites = ref.watch(favoritesProvider);
    final activeAlbum = _findOpenedAlbum() ?? _cachedOpenedAlbum;
    final activePlaylist = _findOpenedPlaylist() ?? _cachedOpenedPlaylist;
    final hasOpenedDetail = _hasOpenedDetail;

    Widget? detailChild;
    if (activePlaylist != null) {
      detailChild = PlaylistDetailScreen(
        key: ValueKey('in_tab_playlist_${activePlaylist.id}'),
        playlist: activePlaylist,
        onBack: _closeDetail,
      );
    } else if (activeAlbum != null) {
      detailChild = AlbumDetailView(
        album: activeAlbum,
        favorites: favorites,
        isSelectionMode: _isSelectionMode,
        selectedTrackIds: _selectedTrackIds,
        onBack: _closeDetail,
        onPlayAlbum: () => _playAlbum(activeAlbum),
        onAddAlbumToQueue: () => _addAlbumToQueue(activeAlbum),
        onTapTrack: _openTrackInPlayer,
        onEnterSelectionMode: _enterSelectionMode,
        onToggleTrackSelection: _toggleTrackSelection,
        onExitSelectionMode: _exitSelectionMode,
        onSelectAll: () => _selectAllTracks(activeAlbum.tracks),
        onDeselectAll: _deselectAllTracks,
        selectionActionBar: _buildSelectionActionBar(),
        onToggleFavorite: (track) =>
            ref.read(favoritesProvider.notifier).toggle(track.id!),
        onAddTrackToQueue: _addTrackToQueue,
        onAddTrackToPlaylist: _showAddToPlaylistDialog,
        onEditTrack: _editTrackMetadata,
        onCopyMetadata: _copyMetadataFromTrack,
        onRemoveTrack: _removeTrackFromLibrary,
      );
    }

    return Scaffold(
      backgroundColor: context.colors.bgDarkest,
      body: PopScope(
        canPop: !_isSelectionMode && !hasOpenedDetail,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          if (_isSelectionMode) {
            _exitSelectionMode();
          } else if (_hasOpenedDetail) {
            _closeDetail();
          }
        },
        child: SafeArea(
          child: ClipRect(
            child: Stack(
              children: [
                AnimatedBuilder(
                  animation: _albumTransitionController,
                  builder: (context, child) {
                    return Offstage(
                      offstage: _albumTransitionController.value == 1.0,
                      child: child,
                    );
                  },
                  child: SlideTransition(
                    position: _librarySlideBack,
                    child: IgnorePointer(
                      ignoring: hasOpenedDetail,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Header — switches between normal and selection mode
                          _isSelectionMode && !hasOpenedDetail
                              ? _buildSelectionHeader()
                              : _buildNormalHeader(),

                          // Content
                          Expanded(
                            child: _isLoading
                                ? Center(
                                    child: CircularProgressIndicator(
                                      color: Theme.of(
                                        context,
                                      ).colorScheme.primary,
                                    ),
                                  )
                                : Stack(
                                    children: [
                                      RefreshIndicator(
                                        onRefresh: _loadData,
                                        color: Theme.of(
                                          context,
                                        ).colorScheme.primary,
                                        child: _buildContent(),
                                      ),
                                      if (_isSelectionMode &&
                                          !hasOpenedDetail &&
                                          _selectedTrackIds.isNotEmpty)
                                        _buildSelectionActionBar(),
                                    ],
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),

                // Subtle backdrop dimming + slide-left in-tab detail view (album or playlist)
                AnimatedBuilder(
                  animation: _albumTransitionController,
                  builder: (context, child) {
                    final t = _albumTransitionController.value;
                    if (t == 0 && !hasOpenedDetail) {
                      return const SizedBox.shrink();
                    }
                    return Stack(
                      children: [
                        IgnorePointer(
                          child: ColoredBox(
                            color: Colors.black.withValues(alpha: 0.28 * t),
                            child: const SizedBox.expand(),
                          ),
                        ),
                        ?child,
                      ],
                    );
                  },
                  child: detailChild == null
                      ? null
                      : SlideTransition(
                          position: _albumSlideIn,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              boxShadow: [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.35),
                                  blurRadius: 24,
                                  offset: const Offset(-6, 0),
                                ),
                              ],
                            ),
                            child: detailChild,
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
      floatingActionButton: _isSelectionMode || hasOpenedDetail
          ? null
          : FloatingActionButton.extended(
              onPressed: _showCreatePlaylistDialog,
              backgroundColor: Theme.of(context).colorScheme.primary,
              foregroundColor: context.colors.bgDarkest,
              icon: const Icon(Icons.create_new_folder_rounded),
              label: const Text(
                'New Playlist',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
    );
  }

  Widget _buildNormalHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Library',
                style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  fontSize: 28,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                '${_playlists.length} playlists \u00b7 ${_allTracks.length} tracks',
                style: TextStyle(color: context.colors.textMuted, fontSize: 13),
              ),
            ],
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!Platform.isAndroid && !Platform.isIOS) ...[
                IconButton(
                  onPressed: _scanDirectory,
                  tooltip: 'Scan directory',
                  icon: Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Theme.of(
                        context,
                      ).colorScheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      Icons.folder_open_rounded,
                      color: Theme.of(context).colorScheme.primary,
                      size: 22,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
              ],
              IconButton(
                onPressed: _importTrack,
                tooltip: 'Import files',
                icon: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: Theme.of(
                      context,
                    ).colorScheme.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Icon(
                    Icons.add_rounded,
                    color: Theme.of(context).colorScheme.primary,
                    size: 22,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSelectionHeader() {
    final allSelected =
        _filteredTracks.isNotEmpty &&
        _filteredTracks.every((t) => _selectedTrackIds.contains(t.id));
    return Container(
      padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
      margin: const EdgeInsets.fromLTRB(16, 12, 16, 4),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.2),
        ),
      ),
      child: Row(
        children: [
          IconButton(
            onPressed: _exitSelectionMode,
            icon: Icon(
              Icons.close_rounded,
              color: context.colors.textPrimary,
              size: 22,
            ),
            tooltip: 'Cancel selection',
          ),
          const SizedBox(width: 4),
          Text(
            '${_selectedTrackIds.length} selected',
            style: TextStyle(
              color: context.colors.textPrimary,
              fontSize: 16,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          TextButton.icon(
            onPressed: allSelected ? _deselectAllTracks : _selectAllTracks,
            icon: Icon(
              allSelected ? Icons.deselect_rounded : Icons.select_all_rounded,
              size: 18,
            ),
            label: Text(allSelected ? 'None' : 'All'),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.primary,
              textStyle: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
              ),
              visualDensity: VisualDensity.compact,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectionActionBar() {
    final favorites = ref.watch(favoritesProvider);
    final allSelectedFavorite = _selectedTrackIds.every(favorites.contains);
    return Positioned(
      left: 16,
      right: 16,
      bottom: 16,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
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
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _SelectionActionButton(
              icon: Icons.queue_music_rounded,
              label: 'Add to Queue',
              onTap: _bulkAddToQueue,
            ),
            Container(
              width: 1,
              height: 28,
              color: context.colors.surfaceBorder.withValues(alpha: 0.3),
            ),
            _SelectionActionButton(
              icon: Icons.playlist_add_rounded,
              label: 'Playlist',
              onTap: _bulkAddToPlaylist,
            ),
            Container(
              width: 1,
              height: 28,
              color: context.colors.surfaceBorder.withValues(alpha: 0.3),
            ),
            _SelectionActionButton(
              icon: allSelectedFavorite
                  ? Icons.star_rounded
                  : Icons.star_border_rounded,
              label: allSelectedFavorite ? 'Unstar' : 'Star',
              color: context.colors.favorite,
              onTap: _bulkToggleFavorite,
            ),
            Container(
              width: 1,
              height: 28,
              color: context.colors.surfaceBorder.withValues(alpha: 0.3),
            ),
            _SelectionActionButton(
              icon: Icons.edit_rounded,
              label: 'Edit',
              onTap: _bulkEditMetadata,
            ),
            Container(
              width: 1,
              height: 28,
              color: context.colors.surfaceBorder.withValues(alpha: 0.3),
            ),
            _SelectionActionButton(
              icon: Icons.delete_outline_rounded,
              label: 'Remove',
              color: context.colors.error,
              onTap: _bulkDelete,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent() {
    final favorites = ref.watch(favoritesProvider);
    final isPlaylistMode = _groupMode == LibraryGroupMode.playlists;
    final isAlbumMode = _groupMode == LibraryGroupMode.albums;
    final filteredTracks = _filteredTracks;
    final allAlbums = isAlbumMode ? _allAlbums : const <AlbumGroup>[];
    final filteredAlbums = isAlbumMode
        ? AlbumGroup.groupTracks(
            filteredTracks,
            sortField: _albumSortField,
            ascending: _albumSortAscending,
          )
        : const <AlbumGroup>[];
    final filteredPlaylists = isPlaylistMode
        ? _filteredPlaylists
        : const <Playlist>[];
    final trackById = isPlaylistMode
        ? <int, Track>{
            for (final t in _allTracks)
              if (t.id != null) t.id!: t,
          }
        : const <int, Track>{};

    final hasSearchableContent = isPlaylistMode
        ? _playlists.isNotEmpty
        : _allTracks.isNotEmpty;

    final sectionTitle = switch (_groupMode) {
      LibraryGroupMode.tracks => 'ALL TRACKS',
      LibraryGroupMode.albums => 'ALBUMS',
      LibraryGroupMode.playlists => 'PLAYLISTS',
    };

    final countText = switch (_groupMode) {
      LibraryGroupMode.tracks =>
        _searchQuery.isNotEmpty
            ? '${filteredTracks.length} of ${_allTracks.length}'
            : '${_allTracks.length}',
      LibraryGroupMode.albums =>
        _searchQuery.isNotEmpty
            ? '${filteredAlbums.length} of ${allAlbums.length}'
            : '${allAlbums.length}',
      LibraryGroupMode.playlists =>
        _searchQuery.isNotEmpty
            ? '${filteredPlaylists.length} of ${_playlists.length}'
            : '${_playlists.length}',
    };

    return CustomScrollView(
      slivers: [
        // Unified mode switcher (Tracks | Albums | Playlists)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
            child: _GroupModeToggle(
              mode: _groupMode,
              onChanged: _setGroupMode,
            ),
          ),
        ),

        // Sticky search bar
        if (hasSearchableContent)
          SliverPersistentHeader(
            pinned: true,
            delegate: _LibraryStickyHeaderDelegate(
              height: 58,
              child: Container(
                decoration: BoxDecoration(
                  color: context.colors.bgDarkest,
                  border: Border(
                    bottom: BorderSide(
                      color: context.colors.surfaceBorder.withValues(
                        alpha: 0.12,
                      ),
                    ),
                  ),
                ),
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                alignment: Alignment.bottomCenter,
                child: _buildTrackSearchField(),
              ),
            ),
          ),

        // Sort controls
        if (hasSearchableContent)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
              child: switch (_groupMode) {
                LibraryGroupMode.tracks => _buildSortControls(),
                LibraryGroupMode.albums => _buildAlbumSortControls(),
                LibraryGroupMode.playlists => _buildPlaylistSortControls(),
              },
            ),
          ),

        // Section label + count
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
            child: Row(
              children: [
                Text(
                  sectionTitle,
                  style: TextStyle(
                    color: context.colors.textMuted,
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    letterSpacing: 1.5,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  countText,
                  style: TextStyle(
                    color: context.colors.textMuted.withValues(alpha: 0.6),
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
        ),

        if (isPlaylistMode)
          if (_playlists.isEmpty)
            SliverToBoxAdapter(child: _buildEmptyPlaylists())
          else if (filteredPlaylists.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 24,
                ),
                child: Center(
                  child: Text(
                    'No playlists match your search',
                    style: TextStyle(
                      color: context.colors.textMuted,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 380,
                  mainAxisExtent: 88,
                  mainAxisSpacing: 10,
                  crossAxisSpacing: 12,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final playlist = filteredPlaylists[index];
                  final playlistTracks = <Track>[];
                  var totalDurationMs = 0;
                  for (final trackId in playlist.trackIds) {
                    final track = trackById[trackId];
                    if (track == null) continue;
                    playlistTracks.add(track);
                    totalDurationMs += track.duration.inMilliseconds;
                  }
                  final artPaths =
                      _playlistArtPaths[playlist.id] ??
                      AlbumGroup.collectDistinctAlbumArtPaths(playlistTracks);

                  return _PlaylistCard(
                    key: ValueKey('playlist_${playlist.id ?? playlist.name}'),
                    playlist: playlist,
                    trackCount: playlist.trackIds.length,
                    totalDuration: Duration(milliseconds: totalDurationMs),
                    albumArtPaths: artPaths,
                    onTap: () => _openPlaylist(playlist),
                    onOptionsTap: playlist.isFavorites
                        ? null
                        : () => _showPlaylistOptions(playlist),
                  );
                }, childCount: filteredPlaylists.length),
              ),
            )
        else if (_allTracks.isEmpty)
          SliverToBoxAdapter(child: _buildEmptyTracks())
        else if (isAlbumMode)
          if (filteredAlbums.isEmpty)
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 24,
                ),
                child: Center(
                  child: Text(
                    'No albums match your search',
                    style: TextStyle(
                      color: context.colors.textMuted,
                      fontSize: 14,
                    ),
                  ),
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 100),
              sliver: SliverGrid(
                gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                  maxCrossAxisExtent: 185,
                  mainAxisSpacing: 12,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.72,
                ),
                delegate: SliverChildBuilderDelegate((context, index) {
                  final album = filteredAlbums[index];
                  return _AlbumCard(
                    key: ValueKey('album_${album.key}'),
                    album: album,
                    onTap: () => _openAlbum(album),
                  );
                }, childCount: filteredAlbums.length),
              ),
            )
        else if (filteredTracks.isEmpty)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: Center(
                child: Text(
                  'No tracks match your search',
                  style: TextStyle(
                    color: context.colors.textMuted,
                    fontSize: 14,
                  ),
                ),
              ),
            ),
          )
        else
          SliverPadding(
            padding: EdgeInsets.fromLTRB(
              16,
              0,
              16,
              _isSelectionMode ? 80 : 100,
            ),
            sliver: SliverList(
              delegate: SliverChildBuilderDelegate((context, index) {
                final track = filteredTracks[index];
                final isSelected = _selectedTrackIds.contains(track.id);
                return LibraryTrackTile(
                  key: ValueKey(track.id ?? track.filePath),
                  track: track,
                  isSelectionMode: _isSelectionMode,
                  isSelected: isSelected,
                  isFavorite: favorites.contains(track.id),
                  onToggleFavorite: () =>
                      ref.read(favoritesProvider.notifier).toggle(track.id!),
                  onTap: _isSelectionMode
                      ? () => _toggleTrackSelection(track)
                      : () => _openTrackInPlayer(track),
                  onLongPress: _isSelectionMode
                      ? null
                      : () => _enterSelectionMode(track),
                  onAddToQueue: () => _addTrackToQueue(track),
                  onAddToPlaylist: () => _showAddToPlaylistDialog(track),
                  onEditTrack: () => _editTrackMetadata(track),
                  onCopyMetadata: () => _copyMetadataFromTrack(track),
                  onRemoveFromLibrary: () => _removeTrackFromLibrary(track),
                );
              }, childCount: filteredTracks.length),
            ),
          ),
      ],
    );
  }

  Widget _buildTrackSearchField() {
    final hint = _groupMode == LibraryGroupMode.playlists
        ? 'Search playlists...'
        : 'Search by title, artist, album...';

    return SizedBox(
      height: 48,
      child: TextField(
        controller: _searchController,
        style: TextStyle(color: context.colors.textPrimary, fontSize: 14),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: TextStyle(
            color: context.colors.textMuted.withValues(alpha: 0.5),
          ),
          prefixIcon: Icon(
            Icons.search_rounded,
            color: context.colors.textMuted,
            size: 20,
          ),
          suffixIcon: _searchQuery.isNotEmpty
              ? GestureDetector(
                  onTap: () {
                    setState(() {
                      _searchController.clear();
                      _searchQuery = '';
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
          setState(() => _searchQuery = query);
        },
      ),
    );
  }

  Widget _buildSortControls() {
    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: TrackSortField.values.map((field) {
                final selected = _sortField == field;
                final label = switch (field) {
                  TrackSortField.dateAdded => 'Date Added',
                  TrackSortField.title => 'Title',
                  TrackSortField.artist => 'Artist',
                  TrackSortField.album => 'Album',
                };
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    selected: selected,
                    label: Text(
                      label,
                      style: TextStyle(
                        color: selected
                            ? context.colors.bgDarkest
                            : context.colors.textSecondary,
                        fontSize: 12,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                    selectedColor: Theme.of(context).colorScheme.primary,
                    backgroundColor: context.colors.bgDark,
                    surfaceTintColor: Colors.transparent,
                    pressElevation: 0,
                    side: BorderSide(
                      color: selected
                          ? Theme.of(context).colorScheme.primary
                          : context.colors.surfaceBorder.withValues(alpha: 0.3),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) {
                      setState(() {
                        if (_sortField == field) {
                          _sortAscending = !_sortAscending;
                        } else {
                          _sortField = field;
                          _sortAscending =
                              field == TrackSortField.title ||
                              field == TrackSortField.artist ||
                              field == TrackSortField.album;
                        }
                      });
                    },
                  ),
                );
              }).toList(),
            ),
          ),
        ),
        const SizedBox(width: 4),
        GestureDetector(
          onTap: () {
            setState(() => _sortAscending = !_sortAscending);
          },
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
              _sortAscending
                  ? Icons.arrow_upward_rounded
                  : Icons.arrow_downward_rounded,
              color: context.colors.textSecondary,
              size: 18,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildAlbumSortControls() {
    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: AlbumSortField.values.map((field) {
                final selected = _albumSortField == field;
                final label = switch (field) {
                  AlbumSortField.dateAdded => 'Date Added',
                  AlbumSortField.title => 'Title',
                  AlbumSortField.artist => 'Artist',
                };
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    selected: selected,
                    label: Text(
                      label,
                      style: TextStyle(
                        color: selected
                            ? context.colors.bgDarkest
                            : context.colors.textSecondary,
                        fontSize: 12,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                    selectedColor: Theme.of(context).colorScheme.primary,
                    backgroundColor: context.colors.bgDark,
                    surfaceTintColor: Colors.transparent,
                    pressElevation: 0,
                    side: BorderSide(
                      color: selected
                          ? Theme.of(context).colorScheme.primary
                          : context.colors.surfaceBorder.withValues(alpha: 0.3),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) {
                      setState(() {
                        if (_albumSortField == field) {
                          _albumSortAscending = !_albumSortAscending;
                        } else {
                          _albumSortField = field;
                          _albumSortAscending =
                              field == AlbumSortField.title ||
                              field == AlbumSortField.artist;
                        }
                      });
                    },
                  ),
                );
              }).toList(),
            ),
          ),
        ),
        const SizedBox(width: 4),
        GestureDetector(
          onTap: () {
            setState(() => _albumSortAscending = !_albumSortAscending);
          },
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
              _albumSortAscending
                  ? Icons.arrow_upward_rounded
                  : Icons.arrow_downward_rounded,
              color: context.colors.textSecondary,
              size: 18,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPlaylistSortControls() {
    return Row(
      children: [
        Expanded(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: PlaylistListSortField.values.map((field) {
                final selected = _playlistSortField == field;
                final label = switch (field) {
                  PlaylistListSortField.recent => 'Recent',
                  PlaylistListSortField.title => 'Title',
                  PlaylistListSortField.trackCount => 'Track Count',
                };
                return Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: ChoiceChip(
                    selected: selected,
                    label: Text(
                      label,
                      style: TextStyle(
                        color: selected
                            ? context.colors.bgDarkest
                            : context.colors.textSecondary,
                        fontSize: 12,
                        fontWeight: selected
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                    selectedColor: Theme.of(context).colorScheme.primary,
                    backgroundColor: context.colors.bgDark,
                    surfaceTintColor: Colors.transparent,
                    pressElevation: 0,
                    side: BorderSide(
                      color: selected
                          ? Theme.of(context).colorScheme.primary
                          : context.colors.surfaceBorder.withValues(alpha: 0.3),
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) {
                      setState(() {
                        if (_playlistSortField == field) {
                          _playlistSortAscending = !_playlistSortAscending;
                        } else {
                          _playlistSortField = field;
                          _playlistSortAscending =
                              field == PlaylistListSortField.title;
                        }
                      });
                    },
                  ),
                );
              }).toList(),
            ),
          ),
        ),
        const SizedBox(width: 4),
        GestureDetector(
          onTap: () {
            setState(() => _playlistSortAscending = !_playlistSortAscending);
          },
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
              _playlistSortAscending
                  ? Icons.arrow_upward_rounded
                  : Icons.arrow_downward_rounded,
              color: context.colors.textSecondary,
              size: 18,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyPlaylists() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: context.colors.bgCard.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: context.colors.surfaceBorder.withValues(alpha: 0.2),
        ),
      ),
      child: Column(
        children: [
          Icon(
            Icons.folder_open_rounded,
            color: context.colors.textMuted.withValues(alpha: 0.4),
            size: 40,
          ),
          const SizedBox(height: 12),
          Text(
            'No playlists yet',
            style: TextStyle(
              color: context.colors.textSecondary,
              fontSize: 15,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Create playlists to organize your practice sessions',
            textAlign: TextAlign.center,
            style: TextStyle(color: context.colors.textMuted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyTracks() {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: context.colors.bgCard.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: context.colors.surfaceBorder.withValues(alpha: 0.2),
        ),
      ),
      child: Column(
        children: [
          Icon(
            Icons.music_off_rounded,
            color: context.colors.textMuted.withValues(alpha: 0.4),
            size: 40,
          ),
          const SizedBox(height: 12),
          Text(
            'No tracks imported',
            style: TextStyle(
              color: context.colors.textSecondary,
              fontSize: 15,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Import audio files to start practicing',
            textAlign: TextAlign.center,
            style: TextStyle(color: context.colors.textMuted, fontSize: 12),
          ),
        ],
      ),
    );
  }

  // ── Actions ──

  void _openPlaylist(Playlist playlist) {
    setState(() {
      _openedAlbumKey = null;
      _cachedOpenedAlbum = null;
      _openedPlaylistId = playlist.id;
      _cachedOpenedPlaylist = playlist;
    });
    _albumTransitionController.forward();
  }

  void _openAlbum(AlbumGroup album) {
    setState(() {
      _openedPlaylistId = null;
      _cachedOpenedPlaylist = null;
      _openedAlbumKey = album.key;
      _cachedOpenedAlbum = album;
    });
    _albumTransitionController.forward();
  }

  void _closeDetail() {
    if (!_hasOpenedDetail) return;
    final wasPlaylist = _openedPlaylistId != null;
    setState(() {
      _openedAlbumKey = null;
      _openedPlaylistId = null;
      if (_isSelectionMode) {
        _isSelectionMode = false;
        _selectedTrackIds.clear();
      }
    });
    _albumTransitionController.reverse().then((_) {
      if (mounted && !_hasOpenedDetail) {
        setState(() {
          _cachedOpenedAlbum = null;
          _cachedOpenedPlaylist = null;
        });
        if (wasPlaylist) {
          _loadData();
        }
      }
    });
  }

  void _playAlbum(AlbumGroup album, {int initialIndex = 0}) {
    if (album.tracks.isEmpty) return;
    final notifier = ref.read(playerProvider.notifier);
    notifier.loadQueue(album.tracks, initialIndex: initialIndex);
    // Switch to Player tab while keeping the opened album preserved for "Back"
    ref.read(navigationProvider.notifier).state = 1;
  }

  Future<void> _addAlbumToQueue(AlbumGroup album) async {
    if (album.tracks.isEmpty) return;
    final notifier = ref.read(playerProvider.notifier);
    try {
      await notifier.addToQueue(album.tracks, autoPlay: false);
    } catch (_) {
      // Queue state is already updated even if preloading the audio file fails
    }
    if (!mounted) return;
    final count = album.tracks.length;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          'Added $count track${count != 1 ? "s" : ""} from "${album.name}" to queue',
        ),
        backgroundColor: context.colors.success,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  void _openTrackInPlayer(Track track) {
    final notifier = ref.read(playerProvider.notifier);
    notifier.loadTrack(track);
    // Switch to Player tab (index 1)
    ref.read(navigationProvider.notifier).state = 1;
  }

  Future<void> _addTrackToQueue(Track track) async {
    final notifier = ref.read(playerProvider.notifier);
    try {
      await notifier.addToQueue([track], autoPlay: false);
    } catch (_) {
      // Queue state is already updated even if preloading the audio file fails
    }
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(
      SnackBar(
        content: Text('Added "${track.title}" to queue'),
        backgroundColor: context.colors.success,
        duration: const Duration(seconds: 2),
      ),
    );
  }

  static const _audioExtensions = {
    'mp3',
    'flac',
    'wav',
    'ogg',
    'aac',
    'm4a',
    'opus',
    'wma',
    'aiff',
  };

  static const int _albumArtTargetSize = 256;

  /// Imports a single audio file: reads metadata, creates Track, inserts into DB.
  /// Returns true if the track was actually imported (not a duplicate).
  Future<bool> _importAudioFile(File f) async {
    final filePath = f.path;
    final existing = await LocalDatabase.getTrackByPath(filePath);
    if (existing != null) {
      // If existing track has no bookmark, create one now
      if (existing.bookmarkData == null) {
        final bookmark = await BookmarkService.createBookmark(filePath);
        if (bookmark != null) {
          await LocalDatabase.updateTrack(
            existing.copyWith(bookmarkData: bookmark),
          );
        }
      }
      return false;
    }

    final fileName = filePath.split('/').last;
    final nameWithoutExt = fileName.contains('.')
        ? fileName.substring(0, fileName.lastIndexOf('.'))
        : fileName;

    // Create security-scoped bookmark for persistent access (macOS)
    final bookmarkData = await BookmarkService.createBookmark(filePath);

    // Read metadata from the audio file
    String metaTitle = nameWithoutExt;
    String metaArtist = 'Unknown Artist';
    String metaAlbum = '';
    Duration metaDuration = Duration.zero;
    String? albumArtPath;

    try {
      final metadata = readMetadata(f, getImage: true);
      if (metadata.title != null && metadata.title!.trim().isNotEmpty) {
        metaTitle = metadata.title!.trim();
      }
      if (metadata.artist != null && metadata.artist!.trim().isNotEmpty) {
        metaArtist = metadata.artist!.trim();
      }
      if (metadata.album != null && metadata.album!.trim().isNotEmpty) {
        metaAlbum = metadata.album!.trim();
      }
      if (metadata.duration != null) {
        metaDuration = metadata.duration!;
      }
      // Extract album art
      if (metadata.pictures.isNotEmpty) {
        final picture = metadata.pictures.first;
        if (picture.bytes.isNotEmpty) {
          try {
            final appDir = await getApplicationDocumentsDirectory();
            final artDir = Directory('${appDir.path}/album_art');
            if (!await artDir.exists()) {
              await artDir.create(recursive: true);
            }
            // Determine extension from mime type
            final ext = switch (picture.mimetype.toLowerCase()) {
              'image/png' => 'png',
              'image/webp' => 'webp',
              _ => 'jpg',
            };
            // Use a hash of the file path for uniqueness
            final hash = filePath.hashCode.toUnsigned(32).toRadixString(16);
            final artFile = File('${artDir.path}/$hash.$ext');
            final codec = await instantiateImageCodec(
              picture.bytes,
              targetWidth: _albumArtTargetSize,
              targetHeight: _albumArtTargetSize,
            );
            final frame = await codec.getNextFrame();
            final byteData = await frame.image.toByteData(
              format: ImageByteFormat.png,
            );
            codec.dispose();
            if (byteData != null) {
              await artFile.writeAsBytes(byteData.buffer.asUint8List());
            } else {
              await artFile.writeAsBytes(picture.bytes);
            }
            albumArtPath = artFile.path;
          } catch (_) {
            // Failed to save album art — continue without it
          }
        }
      }
    } catch (_) {
      // Metadata extraction failed — keep defaults from filename
    }

    final now = DateTime.now();
    final track = Track(
      title: metaTitle,
      artist: metaArtist,
      album: metaAlbum,
      filePath: filePath,
      albumArtPath: albumArtPath,
      bookmarkData: bookmarkData,
      duration: metaDuration,
      createdAt: now,
      updatedAt: now,
    );
    await LocalDatabase.insertTrack(track);
    return true;
  }

  Future<void> _importTrack() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: _audioExtensions.toList(),
        dialogTitle: 'Select audio files',
        allowMultiple: true,
      );
      if (result == null || result.files.isEmpty) return;

      int imported = 0;
      for (final file in result.files) {
        if (file.path == null) continue;
        final f = File(file.path!);
        if (!await f.exists()) continue;
        if (await _importAudioFile(f)) imported++;
      }

      if (mounted && imported > 0) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Imported $imported track${imported > 1 ? "s" : ""}'),
            backgroundColor: context.colors.success,
          ),
        );
        _loadData();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error importing: $e'),
            backgroundColor: context.colors.error,
          ),
        );
      }
    }
  }

  Future<void> _scanDirectory() async {
    try {
      final dirPath = await FilePicker.platform.getDirectoryPath(
        dialogTitle: 'Select directory to scan',
      );
      if (dirPath == null) return;

      final dir = Directory(dirPath);
      if (!await dir.exists()) return;

      // Show a scanning indicator
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: context.colors.bgDarkest,
                  ),
                ),
                const SizedBox(width: 12),
                const Text('Scanning directory...'),
              ],
            ),
            backgroundColor: Theme.of(context).colorScheme.primary,
            duration: const Duration(seconds: 60),
          ),
        );
      }

      int imported = 0;
      int scanned = 0;

      await for (final entity in dir.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File) continue;
        final ext = entity.path.split('.').last.toLowerCase();
        if (!_audioExtensions.contains(ext)) continue;
        scanned++;
        if (await _importAudioFile(entity)) imported++;
      }

      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              imported > 0
                  ? 'Imported $imported new track${imported > 1 ? "s" : ""} (scanned $scanned files)'
                  : 'No new tracks found ($scanned files scanned)',
            ),
            backgroundColor: imported > 0
                ? context.colors.success
                : context.colors.warning,
          ),
        );
        if (imported > 0) _loadData();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error scanning: $e'),
            backgroundColor: context.colors.error,
          ),
        );
      }
    }
  }

  // ── Bulk Actions ──

  void _bulkAddToQueue() {
    final tracks = _selectedTracks;
    if (tracks.isEmpty) return;
    final notifier = ref.read(playerProvider.notifier);
    notifier.addToQueue(tracks);
    _exitSelectionMode();
    ref.read(navigationProvider.notifier).state = 1;
  }

  Future<void> _bulkDelete() async {
    final count = _selectedTrackIds.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: context.colors.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Remove $count track${count > 1 ? "s" : ""}?',
          style: TextStyle(
            color: context.colors.textPrimary,
            fontWeight: FontWeight.w600,
          ),
        ),
        content: Text(
          'This will remove the selected tracks from your library. The audio files will not be deleted from disk.',
          style: TextStyle(color: context.colors.textSecondary, fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(
              'Cancel',
              style: TextStyle(color: context.colors.textMuted),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: context.colors.error,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
              ),
            ),
            child: const Text(
              'Remove',
              style: TextStyle(fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    for (final id in _selectedTrackIds.toList()) {
      await LocalDatabase.deleteTrack(id);
    }
    _exitSelectionMode();
    await _loadData();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Removed $count track${count > 1 ? "s" : ""} from library',
          ),
          backgroundColor: context.colors.success,
        ),
      );
    }
  }

  void _bulkAddToPlaylist() {
    final selectedIds = List<int>.from(_selectedTrackIds);
    final count = selectedIds.length;
    if (count == 0) return;

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.colors.bgCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        final maxHeight = MediaQuery.sizeOf(ctx).height * 0.72;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: context.colors.surfaceBorder,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Add $count track${count > 1 ? "s" : ""} to playlist',
                    style: TextStyle(
                      color: context.colors.textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _buildNewPlaylistSheetTile(
                    subtitle:
                        'Create a new playlist with $count track${count > 1 ? "s" : ""}',
                    onTap: () async {
                      final created = await _showCreatePlaylistDialog(
                        confirmLabel: 'Create & Add',
                        reloadAfterCreate: false,
                      );
                      if (created == null || created.id == null) return;
                      for (final trackId in selectedIds) {
                        await LocalDatabase.addTrackToPlaylist(
                          created.id!,
                          trackId,
                        );
                      }
                      if (ctx.mounted) Navigator.pop(ctx);
                      _exitSelectionMode();
                      _loadData();
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Added $count track${count > 1 ? "s" : ""} to "${created.name}"',
                            ),
                            backgroundColor: context.colors.success,
                          ),
                        );
                      }
                    },
                  ),
                  if (_playlists.isNotEmpty) ...[
                    Divider(
                      height: 16,
                      color: context.colors.surfaceBorder.withValues(
                        alpha: 0.25,
                      ),
                    ),
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: _playlists.length,
                        itemBuilder: (itemCtx, index) {
                          final playlist = _playlists[index];
                          return ListTile(
                            leading: Icon(
                              playlist.isFavorites
                                  ? Icons.star_rounded
                                  : Icons.folder_rounded,
                              color: playlist.isFavorites
                                  ? context.colors.favorite
                                  : context.colors.markerColors[(playlist.id ??
                                            0) %
                                        context.colors.markerColors.length],
                            ),
                            title: Text(
                              playlist.name,
                              style: TextStyle(
                                color: context.colors.textPrimary,
                              ),
                            ),
                            subtitle: Text(
                              '${playlist.trackIds.length} tracks',
                              style: TextStyle(
                                color: context.colors.textMuted,
                                fontSize: 12,
                              ),
                            ),
                            onTap: () async {
                              int added = 0;
                              for (final trackId in selectedIds) {
                                if (!playlist.trackIds.contains(trackId)) {
                                  await LocalDatabase.addTrackToPlaylist(
                                    playlist.id!,
                                    trackId,
                                  );
                                  added++;
                                }
                              }
                              if (ctx.mounted) Navigator.pop(ctx);
                              _exitSelectionMode();
                              _loadData();
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'Added $added track${added != 1 ? "s" : ""} to "${playlist.name}"',
                                    ),
                                    backgroundColor: context.colors.success,
                                  ),
                                );
                              }
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void _bulkEditMetadata() {
    final artistController = TextEditingController();
    final albumController = TextEditingController();
    final count = _selectedTrackIds.length;

    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          backgroundColor: context.colors.bgCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Text(
            'Edit $count track${count > 1 ? "s" : ""}',
            style: TextStyle(
              color: context.colors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Leave fields empty to keep current values',
                  style: TextStyle(
                    color: context.colors.textMuted,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: artistController,
                  style: TextStyle(
                    color: context.colors.textPrimary,
                    fontSize: 14,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Artist',
                    labelStyle: TextStyle(color: context.colors.textMuted),
                    prefixIcon: Icon(
                      Icons.person_rounded,
                      color: context.colors.textMuted,
                      size: 20,
                    ),
                    filled: true,
                    fillColor: context.colors.bgDark,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: albumController,
                  style: TextStyle(
                    color: context.colors.textPrimary,
                    fontSize: 14,
                  ),
                  decoration: InputDecoration(
                    labelText: 'Album',
                    labelStyle: TextStyle(color: context.colors.textMuted),
                    prefixIcon: Icon(
                      Icons.album_rounded,
                      color: context.colors.textMuted,
                      size: 20,
                    ),
                    filled: true,
                    fillColor: context.colors.bgDark,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(
                'Cancel',
                style: TextStyle(color: context.colors.textMuted),
              ),
            ),
            ElevatedButton(
              onPressed: () async {
                final newArtist = artistController.text.trim();
                final newAlbum = albumController.text.trim();
                if (newArtist.isEmpty && newAlbum.isEmpty) {
                  Navigator.pop(ctx);
                  return;
                }
                int updated = 0;
                for (final track in _selectedTracks) {
                  final updatedTrack = track.copyWith(
                    artist: newArtist.isNotEmpty ? newArtist : null,
                    album: newAlbum.isNotEmpty ? newAlbum : null,
                    updatedAt: DateTime.now(),
                  );
                  await LocalDatabase.updateTrack(updatedTrack);
                  ref
                      .read(playerProvider.notifier)
                      .updateCurrentTrackMetadata(updatedTrack);
                  updated++;
                }
                if (ctx.mounted) Navigator.pop(ctx);
                _exitSelectionMode();
                await _loadData();
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        'Updated $updated track${updated > 1 ? "s" : ""}',
                      ),
                      backgroundColor: context.colors.success,
                    ),
                  );
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: context.colors.bgDarkest,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: const Text(
                'Apply',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildNewPlaylistSheetTile({
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final primary = Theme.of(context).colorScheme.primary;
    return ListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      tileColor: primary.withValues(alpha: 0.08),
      leading: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: primary.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(Icons.add_rounded, color: primary, size: 22),
      ),
      title: Text(
        'New Playlist',
        style: TextStyle(
          color: primary,
          fontWeight: FontWeight.w600,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(
          color: context.colors.textMuted,
          fontSize: 12,
        ),
      ),
      onTap: onTap,
    );
  }

  Future<Playlist?> _showCreatePlaylistDialog({
    String confirmLabel = 'Create',
    bool reloadAfterCreate = true,
  }) async {
    final nameController = TextEditingController();
    final descController = TextEditingController();

    final presetIcons = [
      {'name': 'Live Show', 'icon': '🎸'},
      {'name': 'Bar Night', 'icon': '🍻'},
      {'name': 'Rehearsal', 'icon': '🎵'},
      {'name': 'Practice', 'icon': '📚'},
      {'name': 'Covers', 'icon': '🎤'},
      {'name': 'Originals', 'icon': '✨'},
    ];

    final created = await showDialog<Playlist>(
      context: context,
      builder: (ctx) {
        Future<void> submit() async {
          final name = nameController.text.trim();
          if (name.isEmpty) return;
          final now = DateTime.now();
          final playlist = Playlist(
            name: name,
            description: descController.text.trim(),
            createdAt: now,
            updatedAt: now,
          );
          final id = await LocalDatabase.insertPlaylist(playlist);
          if (ctx.mounted) {
            Navigator.pop(ctx, playlist.copyWith(id: id));
          }
        }

        return AlertDialog(
          backgroundColor: context.colors.bgCard,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
          title: Text(
            'New Playlist',
            style: TextStyle(
              color: context.colors.textPrimary,
              fontWeight: FontWeight.w600,
            ),
          ),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: nameController,
                  autofocus: true,
                  textInputAction: TextInputAction.done,
                  onSubmitted: (_) => submit(),
                  style: TextStyle(color: context.colors.textPrimary),
                  decoration: InputDecoration(
                    labelText: 'Playlist Name',
                    labelStyle: TextStyle(color: context.colors.textMuted),
                    hintText: 'e.g. Live Show, Rehearsal...',
                    hintStyle: TextStyle(
                      color: context.colors.textMuted.withValues(alpha: 0.5),
                    ),
                    filled: true,
                    fillColor: context.colors.bgDark,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                // Quick presets
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: presetIcons.map((p) {
                    return GestureDetector(
                      onTap: () {
                        nameController.text = p['name']!;
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: context.colors.bgMedium,
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: context.colors.surfaceBorder.withValues(
                              alpha: 0.3,
                            ),
                          ),
                        ),
                        child: Text(
                          '${p["icon"]} ${p["name"]}',
                          style: TextStyle(
                            color: context.colors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: descController,
                  style: TextStyle(color: context.colors.textPrimary),
                  maxLines: 2,
                  decoration: InputDecoration(
                    labelText: 'Description (optional)',
                    labelStyle: TextStyle(color: context.colors.textMuted),
                    hintText: 'What is this playlist for?',
                    hintStyle: TextStyle(
                      color: context.colors.textMuted.withValues(alpha: 0.5),
                    ),
                    filled: true,
                    fillColor: context.colors.bgDark,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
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
              onPressed: submit,
              style: ElevatedButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: context.colors.bgDarkest,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              child: Text(
                confirmLabel,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
          ],
        );
      },
    );

    if (created != null && reloadAfterCreate) {
      _loadData();
    }
    return created;
  }

  void _showPlaylistOptions(Playlist playlist) {
    showModalBottomSheet(
      context: context,
      backgroundColor: context.colors.bgCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: context.colors.surfaceBorder,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  playlist.name,
                  style: TextStyle(
                    color: context.colors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 16),
                ListTile(
                  leading: Icon(
                    Icons.edit_rounded,
                    color: context.colors.textSecondary,
                  ),
                  title: Text(
                    'Rename',
                    style: TextStyle(color: context.colors.textPrimary),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    _showRenamePlaylistDialog(playlist);
                  },
                ),
                ListTile(
                  leading: Icon(
                    Icons.delete_outline_rounded,
                    color: context.colors.error,
                  ),
                  title: Text(
                    'Delete Playlist',
                    style: TextStyle(color: context.colors.error),
                  ),
                  onTap: () async {
                    Navigator.pop(ctx);
                    await LocalDatabase.deletePlaylist(playlist.id!);
                    _loadData();
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showRenamePlaylistDialog(Playlist playlist) {
    final controller = TextEditingController(text: playlist.name);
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
                  whereArgs: [playlist.id],
                );
                if (ctx.mounted) Navigator.pop(ctx);
                _loadData();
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

  void _showAddToPlaylistDialog(Track track) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.colors.bgCard,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
      ),
      builder: (ctx) {
        final maxHeight = MediaQuery.sizeOf(ctx).height * 0.72;
        return SafeArea(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxHeight),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: context.colors.surfaceBorder,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'Add to Playlist',
                    style: TextStyle(
                      color: context.colors.textPrimary,
                      fontSize: 18,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _buildNewPlaylistSheetTile(
                    subtitle: 'Create a new playlist and add this track',
                    onTap: () async {
                      final created = await _showCreatePlaylistDialog(
                        confirmLabel: 'Create & Add',
                        reloadAfterCreate: false,
                      );
                      if (created == null || created.id == null) return;
                      await LocalDatabase.addTrackToPlaylist(
                        created.id!,
                        track.id!,
                      );
                      if (ctx.mounted) Navigator.pop(ctx);
                      _loadData();
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Added to "${created.name}"'),
                            backgroundColor: context.colors.success,
                          ),
                        );
                      }
                    },
                  ),
                  if (_playlists.isNotEmpty) ...[
                    Divider(
                      height: 16,
                      color: context.colors.surfaceBorder.withValues(
                        alpha: 0.25,
                      ),
                    ),
                    Flexible(
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: _playlists.length,
                        itemBuilder: (itemCtx, index) {
                          final playlist = _playlists[index];
                          final alreadyAdded = playlist.trackIds.contains(
                            track.id,
                          );
                          return ListTile(
                            leading: Icon(
                              alreadyAdded
                                  ? Icons.check_circle_rounded
                                  : playlist.isFavorites
                                  ? Icons.star_rounded
                                  : Icons.folder_rounded,
                              color: alreadyAdded
                                  ? context.colors.success
                                  : playlist.isFavorites
                                  ? context.colors.favorite
                                  : context.colors.markerColors[(playlist.id ??
                                            0) %
                                        context.colors.markerColors.length],
                            ),
                            title: Text(
                              playlist.name,
                              style: TextStyle(
                                color: context.colors.textPrimary,
                              ),
                            ),
                            subtitle: Text(
                              '${playlist.trackIds.length} tracks',
                              style: TextStyle(
                                color: context.colors.textMuted,
                                fontSize: 12,
                              ),
                            ),
                            trailing: alreadyAdded
                                ? Text(
                                    'Added',
                                    style: TextStyle(
                                      color: context.colors.success,
                                      fontSize: 12,
                                    ),
                                  )
                                : null,
                            onTap: alreadyAdded
                                ? null
                                : () async {
                                    await LocalDatabase.addTrackToPlaylist(
                                      playlist.id!,
                                      track.id!,
                                    );
                                    if (ctx.mounted) Navigator.pop(ctx);
                                    _loadData();
                                    if (mounted) {
                                      ScaffoldMessenger.of(
                                        context,
                                      ).showSnackBar(
                                        SnackBar(
                                          content: Text(
                                            'Added to "${playlist.name}"',
                                          ),
                                          backgroundColor:
                                              context.colors.success,
                                        ),
                                      );
                                    }
                                  },
                          );
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

// ── Playlist Card ──

class _PlaylistCard extends StatelessWidget {
  final Playlist playlist;
  final int trackCount;
  final Duration totalDuration;
  final List<String> albumArtPaths;
  final VoidCallback? onTap;
  final VoidCallback? onOptionsTap;

  const _PlaylistCard({
    super.key,
    required this.playlist,
    required this.trackCount,
    this.totalDuration = Duration.zero,
    this.albumArtPaths = const [],
    this.onTap,
    this.onOptionsTap,
  });

  Widget _buildArtImage(String path) {
    return Image.file(
      File(path),
      fit: BoxFit.cover,
      cacheWidth: 120,
      cacheHeight: 120,
      filterQuality: FilterQuality.low,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
  }

  Widget _buildArtMosaic(BuildContext context, List<String> paths) {
    final gapColor = context.colors.bgDarkest;

    if (paths.length == 1) {
      return _buildArtImage(paths.first);
    }
    if (paths.length == 2 || paths.length == 3) {
      return ColoredBox(
        color: gapColor,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _buildArtImage(paths[0])),
            const SizedBox(width: 1.5),
            Expanded(child: _buildArtImage(paths[1])),
          ],
        ),
      );
    }
    return ColoredBox(
      color: gapColor,
      child: Column(
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _buildArtImage(paths[0])),
                const SizedBox(width: 1.5),
                Expanded(child: _buildArtImage(paths[1])),
              ],
            ),
          ),
          const SizedBox(height: 1.5),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _buildArtImage(paths[2])),
                const SizedBox(width: 1.5),
                Expanded(child: _buildArtImage(paths[3])),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildThumbnail(BuildContext context, Color color) {
    if (playlist.isFavorites) {
      return Container(
        width: 56,
        height: 56,
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.14),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(Icons.star_rounded, color: color, size: 26),
      );
    }

    if (albumArtPaths.isNotEmpty) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 56,
          height: 56,
          child: _buildArtMosaic(context, albumArtPaths),
        ),
      );
    }

    return Container(
      width: 56,
      height: 56,
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Icon(Icons.queue_music_rounded, color: color, size: 24),
    );
  }

  @override
  Widget build(BuildContext context) {
    final color = playlist.isFavorites
        ? context.colors.favorite
        : context.colors.markerColors[(playlist.id ?? 0) %
              context.colors.markerColors.length];
    final durationLabel = AlbumGroup.formatTotalDuration(totalDuration);

    return Container(
      decoration: BoxDecoration(
        color: context.colors.bgCard.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: playlist.isFavorites
              ? color.withValues(alpha: 0.35)
              : context.colors.surfaceBorder.withValues(alpha: 0.25),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                _buildThumbnail(context, color),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        playlist.name,
                        style: TextStyle(
                          color: context.colors.textPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (playlist.description.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          playlist.description,
                          style: TextStyle(
                            color: context.colors.textSecondary,
                            fontSize: 12,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                      const SizedBox(height: 3),
                      Text(
                        '$trackCount track${trackCount != 1 ? "s" : ""}${durationLabel.isNotEmpty ? " \u00b7 $durationLabel" : ""}',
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
                if (onOptionsTap != null)
                  IconButton(
                    onPressed: onOptionsTap,
                    tooltip: 'Playlist options',
                    visualDensity: VisualDensity.compact,
                    icon: Icon(
                      Icons.more_vert_rounded,
                      color: context.colors.textMuted,
                      size: 20,
                    ),
                  )
                else
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: Icon(
                      Icons.chevron_right_rounded,
                      color: context.colors.textMuted.withValues(alpha: 0.6),
                      size: 20,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// ── Group Mode Toggle ──

class _GroupModeToggle extends StatelessWidget {
  final LibraryGroupMode mode;
  final ValueChanged<LibraryGroupMode> onChanged;

  const _GroupModeToggle({required this.mode, required this.onChanged});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final expandSegments = constraints.maxWidth < 460;

        Widget buildSegment({
          required IconData icon,
          required String label,
          required String tooltip,
          required bool selected,
          required VoidCallback onTap,
        }) {
          final option = _buildOption(
            context,
            icon: icon,
            label: label,
            tooltip: tooltip,
            selected: selected,
            centered: expandSegments,
            onTap: onTap,
          );
          return expandSegments ? Expanded(child: option) : option;
        }

        final toggle = Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(
            color: context.colors.bgDark,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: context.colors.surfaceBorder.withValues(alpha: 0.35),
            ),
          ),
          child: Row(
            mainAxisSize: expandSegments ? MainAxisSize.max : MainAxisSize.min,
            children: [
              buildSegment(
                icon: Icons.format_list_bulleted_rounded,
                label: 'Tracks',
                tooltip: 'Show all tracks',
                selected: mode == LibraryGroupMode.tracks,
                onTap: () => onChanged(LibraryGroupMode.tracks),
              ),
              buildSegment(
                icon: Icons.album_rounded,
                label: 'Albums',
                tooltip: 'Group by album',
                selected: mode == LibraryGroupMode.albums,
                onTap: () => onChanged(LibraryGroupMode.albums),
              ),
              buildSegment(
                icon: Icons.playlist_play_rounded,
                label: 'Playlists',
                tooltip: 'Show playlists',
                selected: mode == LibraryGroupMode.playlists,
                onTap: () => onChanged(LibraryGroupMode.playlists),
              ),
            ],
          ),
        );

        return expandSegments
            ? toggle
            : Align(alignment: Alignment.centerLeft, child: toggle);
      },
    );
  }

  Widget _buildOption(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String tooltip,
    required bool selected,
    required bool centered,
    required VoidCallback onTap,
  }) {
    final primary = Theme.of(context).colorScheme.primary;
    final fg = selected ? context.colors.bgDarkest : context.colors.textMuted;

    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(9),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          decoration: BoxDecoration(
            color: selected ? primary : Colors.transparent,
            borderRadius: BorderRadius.circular(9),
          ),
          child: Row(
            mainAxisSize: centered ? MainAxisSize.max : MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: fg),
              const SizedBox(width: 5),
              Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: 12.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Album Card ──

class _AlbumCard extends StatelessWidget {
  final AlbumGroup album;
  final VoidCallback? onTap;

  const _AlbumCard({super.key, required this.album, this.onTap});

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final hasArt =
        album.albumArtPath != null && File(album.albumArtPath!).existsSync();
    final durationLabel = AlbumGroup.formatTotalDuration(album.totalDuration);

    return Container(
      decoration: BoxDecoration(
        color: context.colors.bgCard.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: context.colors.surfaceBorder.withValues(alpha: 0.25),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 0),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      color: primary.withValues(alpha: 0.1),
                      child: hasArt
                          ? Image.file(
                              File(album.albumArtPath!),
                              fit: BoxFit.cover,
                              cacheWidth: 320,
                              cacheHeight: 320,
                              filterQuality: FilterQuality.low,
                              errorBuilder: (_, _, _) => Center(
                                child: Icon(
                                  Icons.album_rounded,
                                  color: primary.withValues(alpha: 0.65),
                                  size: 44,
                                ),
                              ),
                            )
                          : Center(
                              child: Icon(
                                Icons.album_rounded,
                                color: primary.withValues(alpha: 0.65),
                                size: 44,
                              ),
                            ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      album.name,
                      style: TextStyle(
                        color: context.colors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 2),
                    Text(
                      album.artist,
                      style: TextStyle(
                        color: context.colors.textSecondary,
                        fontSize: 11.5,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${album.trackCount} track${album.trackCount != 1 ? "s" : ""}${durationLabel.isNotEmpty ? " \u00b7 $durationLabel" : ""}',
                      style: TextStyle(
                        color: context.colors.textMuted,
                        fontSize: 11,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _LibraryStickyHeaderDelegate extends SliverPersistentHeaderDelegate {
  final double height;
  final Widget child;

  const _LibraryStickyHeaderDelegate({
    required this.height,
    required this.child,
  });

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return child;
  }

  @override
  bool shouldRebuild(covariant _LibraryStickyHeaderDelegate oldDelegate) {
    return height != oldDelegate.height || child != oldDelegate.child;
  }
}

// ── Selection Action Button ──

class _SelectionActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  const _SelectionActionButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final c = color ?? context.colors.textPrimary;
    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(10),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: c, size: 22),
                const SizedBox(height: 4),
                Text(
                  label,
                  style: TextStyle(
                    color: c,
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
