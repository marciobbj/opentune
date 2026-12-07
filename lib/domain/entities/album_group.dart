import 'dart:io';

import 'track.dart';

enum LibraryGroupMode { tracks, albums }

enum AlbumSortField { dateAdded, artist }

class AlbumGroup {
  static const String unknownAlbumName = 'Unknown Album';

  final String key;
  final String name;
  final String artist;
  final String? albumArtPath;
  final List<Track> tracks;
  final bool isUnknownAlbum;

  const AlbumGroup({
    required this.key,
    required this.name,
    required this.artist,
    required this.albumArtPath,
    required this.tracks,
    required this.isUnknownAlbum,
  });

  int get trackCount => tracks.length;

  Duration get totalDuration {
    var totalMs = 0;
    for (final track in tracks) {
      totalMs += track.duration.inMilliseconds;
    }
    return Duration(milliseconds: totalMs);
  }

  DateTime get latestCreatedAt {
    DateTime latest = tracks.first.createdAt;
    for (var i = 1; i < tracks.length; i++) {
      if (tracks[i].createdAt.isAfter(latest)) {
        latest = tracks[i].createdAt;
      }
    }
    return latest;
  }

  static String normalizeAlbumKey(String album) => album.trim().toLowerCase();

  /// Groups [tracks] by normalized album name and sorts the resulting albums.
  static List<AlbumGroup> groupTracks(
    List<Track> tracks, {
    AlbumSortField sortField = AlbumSortField.artist,
    bool ascending = true,
  }) {
    final buckets = <String, List<Track>>{};
    final displayNames = <String, String>{};

    for (final track in tracks) {
      final trimmed = track.album.trim();
      final key = trimmed.toLowerCase();
      buckets.putIfAbsent(key, () => []).add(track);
      if (trimmed.isNotEmpty) {
        displayNames.putIfAbsent(key, () => trimmed);
      }
    }

    final groups = <AlbumGroup>[];
    for (final entry in buckets.entries) {
      final key = entry.key;
      final isUnknown = key.isEmpty;
      final albumTracks = List<Track>.from(entry.value)
        ..sort(
          (a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()),
        );

      final artistLabel = _resolveArtistLabel(albumTracks);
      final artPath = _resolveAlbumArtPath(albumTracks);

      groups.add(
        AlbumGroup(
          key: key,
          name: isUnknown ? unknownAlbumName : displayNames[key]!,
          artist: artistLabel,
          albumArtPath: artPath,
          tracks: albumTracks,
          isUnknownAlbum: isUnknown,
        ),
      );
    }

    groups.sort((a, b) {
      // Keep "Unknown Album" at the bottom when sorting by artist.
      if (sortField == AlbumSortField.artist &&
          a.isUnknownAlbum != b.isUnknownAlbum) {
        return a.isUnknownAlbum ? 1 : -1;
      }

      int cmp;
      switch (sortField) {
        case AlbumSortField.artist:
          cmp = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
          if (cmp == 0) {
            cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          }
        case AlbumSortField.dateAdded:
          cmp = a.latestCreatedAt.compareTo(b.latestCreatedAt);
          if (cmp == 0) {
            cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          }
      }

      return ascending ? cmp : -cmp;
    });

    return groups;
  }

  static String _resolveArtistLabel(List<Track> tracks) {
    final distinctLower = <String>{};
    String? firstArtist;

    for (final track in tracks) {
      final trimmed = track.artist.trim();
      if (trimmed.isEmpty) continue;
      final lower = trimmed.toLowerCase();
      firstArtist ??= trimmed;
      distinctLower.add(lower);
    }

    if (distinctLower.isEmpty) return 'Unknown Artist';
    if (distinctLower.length == 1) return firstArtist!;
    return 'Various Artists';
  }

  static String? _resolveAlbumArtPath(List<Track> tracks) {
    String? fallback;
    for (final track in tracks) {
      final path = track.albumArtPath;
      if (path == null || path.isEmpty) continue;
      fallback ??= path;
      if (File(path).existsSync()) {
        return path;
      }
    }
    return fallback;
  }

  static String formatTotalDuration(Duration duration) {
    if (duration <= Duration.zero) return '';
    final hours = duration.inHours;
    final minutes = duration.inMinutes.remainder(60);
    if (hours > 0) {
      return minutes > 0 ? '${hours}h ${minutes}m' : '${hours}h';
    }
    if (duration.inMinutes > 0) {
      return '${duration.inMinutes}m';
    }
    return '${duration.inSeconds}s';
  }
}
