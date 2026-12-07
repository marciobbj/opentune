import 'dart:io';

import 'track.dart';

enum LibraryGroupMode { tracks, albums }

enum AlbumSortField { dateAdded, title, artist }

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
      // Keep "Unknown Album" at the bottom when sorting alphabetically.
      if ((sortField == AlbumSortField.title ||
              sortField == AlbumSortField.artist) &&
          a.isUnknownAlbum != b.isUnknownAlbum) {
        return a.isUnknownAlbum ? 1 : -1;
      }

      int cmp;
      switch (sortField) {
        case AlbumSortField.title:
          cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          if (cmp == 0) {
            cmp = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
          }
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

  static final RegExp _featuringRegex = RegExp(
    r'(?:\s+[\(\[]?\s*|\s*[\(\[]\s*)(?:feat\.?|ft\.?|featuring)(?:\s+|\.).*$',
    caseSensitive: false,
  );
  static final RegExp _hardMultiArtistSeparator = RegExp(r'\s*(?:;| / )\s*');
  static final RegExp _collabSeparator = RegExp(
    r'\s*(?:,|&|\+|\bwith\b|\bx\b|×)\s*',
    caseSensitive: false,
  );

  static String _stripFeaturingAndHardSeparators(String artist) {
    var cleaned = artist.replaceFirst(_featuringRegex, '').trim();
    if (cleaned.isEmpty) cleaned = artist.trim();
    final parts = cleaned.split(_hardMultiArtistSeparator);
    final first = parts.first.trim();
    return first.isNotEmpty ? first : cleaned;
  }

  static String _resolveArtistLabel(List<Track> tracks) {
    final validArtists = <String>[];

    for (final track in tracks) {
      final trimmed = track.artist.trim();
      if (trimmed.isEmpty || trimmed.toLowerCase() == 'unknown artist') {
        continue;
      }
      validArtists.add(trimmed);
    }

    if (validArtists.isEmpty) return 'Unknown Artist';

    // Fast path: all valid tracks share the exact same artist string
    // (preserves band names like "Simon & Garfunkel" or "Earth, Wind & Fire").
    final exactLower = validArtists.map((a) => a.toLowerCase()).toSet();
    if (exactLower.length == 1) return validArtists.first;

    // Step 1: strip featuring suffixes ("feat.", "ft.", "featuring") and
    // unambiguous multi-artist separators (";" or " / ").
    final baseArtists = validArtists
        .map(_stripFeaturingAndHardSeparators)
        .toList();
    final baseLowerSet = baseArtists.map((a) => a.toLowerCase()).toSet();
    if (baseLowerSet.length == 1) return baseArtists.first;

    // Step 2: detect shared primary artist across collaborations using
    // ",", "&", "+", "with", "x" without breaking standalone band names.
    final firstSegmentCounts = <String, int>{};
    final firstSegmentDisplay = <String, String>{};
    for (final artist in baseArtists) {
      final firstSeg = artist.split(_collabSeparator).first.trim();
      if (firstSeg.isEmpty) continue;
      final key = firstSeg.toLowerCase();
      firstSegmentCounts[key] = (firstSegmentCounts[key] ?? 0) + 1;
      firstSegmentDisplay.putIfAbsent(key, () => firstSeg);
    }

    final counts = <String, int>{};
    final displayNames = <String, String>{};
    for (final artist in baseArtists) {
      final artistLower = artist.toLowerCase();
      final firstSeg = artist.split(_collabSeparator).first.trim();
      final firstSegLower = firstSeg.toLowerCase();

      String resolvedKey = artistLower;
      String resolvedDisplay = artist;

      if (firstSegLower.isNotEmpty && firstSegLower != artistLower) {
        final appearsStandalone = baseLowerSet.contains(firstSegLower);
        final sharedAcrossTracks = (firstSegmentCounts[firstSegLower] ?? 0) >= 2;
        if (appearsStandalone || sharedAcrossTracks) {
          resolvedKey = firstSegLower;
          resolvedDisplay = firstSegmentDisplay[firstSegLower] ?? firstSeg;
        }
      }

      counts[resolvedKey] = (counts[resolvedKey] ?? 0) + 1;
      // Prefer an exact standalone spelling when available.
      if (!displayNames.containsKey(resolvedKey) ||
          resolvedKey == artistLower) {
        displayNames[resolvedKey] = resolvedDisplay;
      }
    }

    if (counts.length == 1) {
      return displayNames[counts.keys.first]!;
    }

    // Pick the dominant primary artist if one clearly owns the album.
    final ranked = counts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final top = ranked.first;
    final secondCount = ranked.length > 1 ? ranked[1].value : 0;

    if (top.value >= (validArtists.length / 2) ||
        (top.value >= 2 && top.value > secondCount)) {
      return displayNames[top.key]!;
    }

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
