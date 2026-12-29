import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'track.dart';

enum LibraryGroupMode { tracks, albums, playlists }

enum AlbumSortField { dateAdded, title, artist }

enum PlaylistListSortField { recent, title, trackCount }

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

  /// Whether at least one track in this album has a positive track number.
  bool get hasTrackNumbers =>
      tracks.any((t) => t.trackNumber != null && t.trackNumber! > 0);

  /// Whether this album spans multiple discs.
  bool get isMultiDisc {
    final discs = <int>{};
    for (final t in tracks) {
      final disc = t.discNumber;
      if (disc != null && disc > 0) {
        if (disc > 1) return true;
        discs.add(disc);
      }
    }
    return discs.length > 1;
  }

  /// Display label for [track]'s position inside this album, or `null` when
  /// the track has no track number metadata.
  String? formatTrackNumberLabel(Track track) {
    final num = track.trackNumber;
    if (num == null || num <= 0) return null;
    if (isMultiDisc) {
      final disc = (track.discNumber != null && track.discNumber! > 0)
          ? track.discNumber!
          : 1;
      return '$disc.$num';
    }
    return '$num';
  }

  /// Compares two tracks within the same album by disc number, track number,
  /// and finally title (case-insensitive).
  ///
  /// Tracks with a valid `trackNumber` appear before tracks without one.
  static int compareAlbumTracks(Track a, Track b) {
    final aTrack = (a.trackNumber != null && a.trackNumber! > 0)
        ? a.trackNumber
        : null;
    final bTrack = (b.trackNumber != null && b.trackNumber! > 0)
        ? b.trackNumber
        : null;

    if (aTrack != null && bTrack != null) {
      final aDisc = (a.discNumber != null && a.discNumber! > 0)
          ? a.discNumber!
          : 1;
      final bDisc = (b.discNumber != null && b.discNumber! > 0)
          ? b.discNumber!
          : 1;
      final discCmp = aDisc.compareTo(bDisc);
      if (discCmp != 0) return discCmp;

      final trackCmp = aTrack.compareTo(bTrack);
      if (trackCmp != 0) return trackCmp;
    } else if (aTrack != null || bTrack != null) {
      return aTrack != null ? -1 : 1;
    } else {
      final aDisc = (a.discNumber != null && a.discNumber! > 0)
          ? a.discNumber
          : null;
      final bDisc = (b.discNumber != null && b.discNumber! > 0)
          ? b.discNumber
          : null;
      if (aDisc != null && bDisc != null) {
        final discCmp = aDisc.compareTo(bDisc);
        if (discCmp != 0) return discCmp;
      } else if (aDisc != null || bDisc != null) {
        return aDisc != null ? -1 : 1;
      }
    }

    return a.title.toLowerCase().compareTo(b.title.toLowerCase());
  }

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
        ..sort(compareAlbumTracks);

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

  static final Map<String, String> _artFingerprintCache = {};

  static String? _defaultFileFingerprint(String path) {
    final cached = _artFingerprintCache[path];
    if (cached != null) return cached;
    final file = File(path);
    if (!file.existsSync()) return null;
    try {
      final bytes = file.readAsBytesSync();
      var h1 = 0x811c9dc5;
      var h2 = 0x01000193;
      for (var i = 0; i < bytes.length; i++) {
        h1 ^= bytes[i];
        h1 = (h1 * 0x01000193) & 0xffffffff;
        h2 ^= bytes[i];
        h2 = ((h2 << 5) + h2 + (h1 & 0xff)) & 0xffffffff;
      }
      final fp =
          '${bytes.length}_${h1.toRadixString(16)}_${h2.toRadixString(16)}';
      _artFingerprintCache[path] = fp;
      return fp;
    } catch (_) {
      return null;
    }
  }

  /// Collects up to [maxCount] cover art paths from distinct albums represented
  /// in [tracks], deduplicating both by album metadata and by actual image
  /// content so identical covers never repeat in playlist collages.
  static List<String> collectDistinctAlbumArtPaths(
    Iterable<Track> tracks, {
    int maxCount = 4,
    bool Function(String path)? fileExists,
    String? Function(String path)? contentFingerprint,
  }) {
    final checkExists = fileExists ?? (path) => File(path).existsSync();
    final resolveFingerprint =
        contentFingerprint ??
        (fileExists == null ? _defaultFileFingerprint : null);
    final artPaths = <String>[];
    final seenAlbums = <String>{};
    final seenPaths = <String>{};
    final seenFingerprints = <String>{};

    for (final track in tracks) {
      if (artPaths.length >= maxCount) break;
      final path = track.albumArtPath;
      if (path == null || path.isEmpty) continue;
      if (seenPaths.contains(path)) continue;
      if (!checkExists(path)) continue;

      final albumKey = normalizeAlbumKey(track.album);
      final dedupKey = albumKey.isNotEmpty
          ? 'album:$albumKey'
          : 'artist:${track.artist.trim().toLowerCase()}';

      if (seenAlbums.contains(dedupKey)) continue;

      final fingerprint = resolveFingerprint?.call(path);
      if (fingerprint != null && seenFingerprints.contains(fingerprint)) {
        continue;
      }

      seenAlbums.add(dedupKey);
      seenPaths.add(path);
      if (fingerprint != null) {
        seenFingerprints.add(fingerprint);
      }
      artPaths.add(path);
    }

    return artPaths;
  }

  static final Map<String, Uint8List> _visualSignatureCache = {};

  static Future<Uint8List?> _computeVisualSignature(String path) async {
    final cached = _visualSignatureCache[path];
    if (cached != null) return cached;
    final file = File(path);
    if (!file.existsSync()) return null;
    try {
      final bytes = await file.readAsBytes();
      final codec = await instantiateImageCodec(
        bytes,
        targetWidth: 8,
        targetHeight: 8,
      );
      final frame = await codec.getNextFrame();
      final byteData = await frame.image.toByteData(
        format: ImageByteFormat.rawRgba,
      );
      frame.image.dispose();
      codec.dispose();
      if (byteData == null) return null;
      final sig = byteData.buffer.asUint8List();
      _visualSignatureCache[path] = sig;
      return sig;
    } catch (_) {
      return null;
    }
  }

  /// Compares two 8x8 RGBA visual signatures using Mean Absolute RGB Difference.
  /// Visually identical covers re-encoded at different qualities/resolutions
  /// typically differ by <= 10 per channel, whereas distinct covers differ by > 25.
  static bool areArtSignaturesSimilar(
    List<int> a,
    List<int> b, {
    double maxMeanChannelDiff = 14.0,
  }) {
    if (a.length != b.length || a.isEmpty) return false;
    var totalDiff = 0;
    var channels = 0;
    for (var i = 0; i + 2 < a.length; i += 4) {
      totalDiff += (a[i] - b[i]).abs();
      totalDiff += (a[i + 1] - b[i + 1]).abs();
      totalDiff += (a[i + 2] - b[i + 2]).abs();
      channels += 3;
    }
    if (channels == 0) return false;
    return (totalDiff / channels) <= maxMeanChannelDiff;
  }

  /// Asynchronously collects up to [maxCount] visually distinct cover art paths
  /// for [tracks], catching duplicates even when two tracks embed the same
  /// cover artwork at slightly different resolutions or compression settings.
  static Future<List<String>> collectVisuallyDistinctAlbumArtPaths(
    Iterable<Track> tracks, {
    int maxCount = 4,
    double maxMeanChannelDiff = 14.0,
    Future<Uint8List?> Function(String path)? signatureLoader,
  }) async {
    final loadSignature = signatureLoader ?? _computeVisualSignature;
    final artPaths = <String>[];
    final seenAlbums = <String>{};
    final seenPaths = <String>{};
    final seenFingerprints = <String>{};
    final pickedSignatures = <Uint8List>[];

    for (final track in tracks) {
      if (artPaths.length >= maxCount) break;
      final path = track.albumArtPath;
      if (path == null || path.isEmpty) continue;
      if (seenPaths.contains(path)) continue;
      if (signatureLoader == null && !File(path).existsSync()) continue;

      final albumKey = normalizeAlbumKey(track.album);
      final dedupKey = albumKey.isNotEmpty
          ? 'album:$albumKey'
          : 'artist:${track.artist.trim().toLowerCase()}';
      if (seenAlbums.contains(dedupKey)) continue;

      final fingerprint = signatureLoader == null
          ? _defaultFileFingerprint(path)
          : null;
      if (fingerprint != null && seenFingerprints.contains(fingerprint)) {
        continue;
      }

      final sig = await loadSignature(path);
      if (sig != null &&
          pickedSignatures.any(
            (existing) => areArtSignaturesSimilar(
              sig,
              existing,
              maxMeanChannelDiff: maxMeanChannelDiff,
            ),
          )) {
        continue;
      }

      seenAlbums.add(dedupKey);
      seenPaths.add(path);
      if (fingerprint != null) {
        seenFingerprints.add(fingerprint);
      }
      if (sig != null) {
        pickedSignatures.add(sig);
      }
      artPaths.add(path);
    }

    return artPaths;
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
