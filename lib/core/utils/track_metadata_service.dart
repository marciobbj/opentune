import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui' show ImageByteFormat, instantiateImageCodec;

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../data/datasources/local_database.dart';
import '../../domain/entities/track.dart';
import 'bookmark_service.dart';
import 'ffmpeg_manager.dart';

/// Describes a standard metadata tag shown in the metadata dialogs.
class MetadataFieldSpec {
  final String key;
  final String label;
  final String? hint;
  final bool multiline;

  const MetadataFieldSpec({
    required this.key,
    required this.label,
    this.hint,
    this.multiline = false,
  });
}

/// Technical stream info parsed from FFmpeg's stderr banner.
class FfmpegStreamInfo {
  final Duration? duration;
  final int? bitrate;
  final int? sampleRate;
  final bool hasEmbeddedCover;
  final String? coverCodec;

  const FfmpegStreamInfo({
    this.duration,
    this.bitrate,
    this.sampleRate,
    this.hasEmbeddedCover = false,
    this.coverCodec,
  });
}

/// Metadata read directly from an audio file on disk.
class TrackFileMetadata {
  /// Tags keyed by canonical lowercase name (e.g. `title`, `album_artist`, `bpm`).
  final Map<String, String> tags;

  /// Maps canonical lowercase key -> original key name as stored in the file
  /// (e.g. `bpm` -> `TBPM`), used to avoid duplicate tags when writing back.
  final Map<String, String> originalKeys;

  /// Whether the file currently contains an embedded picture stream.
  final bool hasEmbeddedCover;

  /// Codec of the embedded picture stream when known (e.g. `mjpeg`, `png`).
  final String? coverCodec;

  /// Overall bitrate in bits per second, when known.
  final int? bitrate;

  /// Audio sample rate in Hz, when known.
  final int? sampleRate;

  /// Duration reported by the file, when known.
  final Duration? duration;

  /// Lowercase file extension without leading dot (e.g. `mp3`, `flac`).
  final String format;

  const TrackFileMetadata({
    required this.tags,
    this.originalKeys = const {},
    this.hasEmbeddedCover = false,
    this.coverCodec,
    this.bitrate,
    this.sampleRate,
    this.duration,
    required this.format,
  });

  /// Returns the canonical tag value trimmed, or `null` if absent/empty.
  String? valueOf(String canonicalKey) {
    final v = tags[canonicalKey];
    if (v == null || v.isEmpty) return null;
    return v;
  }

  /// Keys present in [tags] outside primary & [TrackMetadataService.extendedFields],
  /// sorted alphabetically.
  List<String> get customKeys {
    final known = TrackMetadataService.allKnownKeys;
    final keys = tags.keys.where((k) => !known.contains(k)).toList()..sort();
    return keys;
  }

  /// Human-readable bitrate label (e.g. `320 kbps`).
  String? get bitrateLabel {
    final b = bitrate;
    if (b == null || b <= 0) return null;
    return '${(b / 1000).round()} kbps';
  }

  /// Human-readable sample rate label (e.g. `44.1 kHz`).
  String? get sampleRateLabel {
    final sr = sampleRate;
    if (sr == null || sr <= 0) return null;
    final khz = sr / 1000;
    return khz == khz.roundToDouble()
        ? '${khz.round()} kHz'
        : '${khz.toStringAsFixed(1)} kHz';
  }
}

/// Result of attempting to write metadata to an audio file on disk.
class MetadataWriteResult {
  final bool success;
  final String? warning;
  final String? error;

  const MetadataWriteResult({
    required this.success,
    this.warning,
    this.error,
  });

  const MetadataWriteResult.ok({this.warning})
      : success = true,
        error = null;

  const MetadataWriteResult.fail(this.error)
      : success = false,
        warning = null;
}

/// Result of a lightweight batch sync of track/disc numbers.
class TrackOrderSyncResult {
  final int scanned;
  final int updated;
  final bool cancelled;

  const TrackOrderSyncResult({
    required this.scanned,
    required this.updated,
    this.cancelled = false,
  });
}

/// Availability status for writing metadata directly to audio files.
class FileWriteAvailability {
  final bool supportedOnPlatform;
  final bool ffmpegAvailable;
  final String? ffmpegPath;
  final bool canDownloadFfmpeg;

  const FileWriteAvailability({
    required this.supportedOnPlatform,
    required this.ffmpegAvailable,
    this.ffmpegPath,
    this.canDownloadFfmpeg = false,
  });

  bool get canWrite => supportedOnPlatform && ffmpegAvailable;
}

/// Reads and writes audio file metadata and manages copied album art.
///
/// Writing intentionally uses FFmpeg (`-c copy`, no re-encoding) rather than
/// `audio_metadata_reader`'s writers, which in 1.4.2 have critical bugs
/// (prepending duplicate ID3 headers on MP3, writing MP4/WAV to hardcoded
/// `a_new.*` files, and leaking open file handles).
class TrackMetadataService {
  TrackMetadataService._();

  static const int _albumArtTargetSize = 256;

  static const List<MetadataFieldSpec> primaryFields = [
    MetadataFieldSpec(key: 'title', label: 'Title'),
    MetadataFieldSpec(key: 'artist', label: 'Artist'),
    MetadataFieldSpec(key: 'album', label: 'Album'),
  ];

  static const List<MetadataFieldSpec> extendedFields = [
    MetadataFieldSpec(key: 'album_artist', label: 'Album artist'),
    MetadataFieldSpec(key: 'date', label: 'Year / Date', hint: 'e.g. 2024'),
    MetadataFieldSpec(key: 'genre', label: 'Genre'),
    MetadataFieldSpec(key: 'track', label: 'Track', hint: 'e.g. 3/12'),
    MetadataFieldSpec(key: 'disc', label: 'Disc', hint: 'e.g. 1/2'),
    MetadataFieldSpec(key: 'composer', label: 'Composer'),
    MetadataFieldSpec(key: 'performer', label: 'Performer'),
    MetadataFieldSpec(key: 'bpm', label: 'BPM', hint: 'e.g. 120'),
    MetadataFieldSpec(key: 'language', label: 'Language', hint: 'e.g. eng'),
    MetadataFieldSpec(key: 'publisher', label: 'Publisher'),
    MetadataFieldSpec(key: 'copyright', label: 'Copyright'),
    MetadataFieldSpec(key: 'comment', label: 'Comment', multiline: true),
    MetadataFieldSpec(key: 'lyrics', label: 'Lyrics', multiline: true),
  ];

  static final Set<String> primaryKeys =
      primaryFields.map((f) => f.key).toSet();

  static final Set<String> allKnownKeys = {
    ...primaryFields.map((f) => f.key),
    ...extendedFields.map((f) => f.key),
  };

  static final Map<String, MetadataFieldSpec> _specByKey = {
    for (final f in [...primaryFields, ...extendedFields]) f.key: f,
  };

  static const Set<String> _embeddedCoverFormats = {
    'mp3',
    'flac',
    'm4a',
    'mp4',
  };

  static const Set<String> _audioStreamMetadataFormats = {
    'ogg',
    'oga',
    'opus',
  };

  static const Map<String, String> _keyAliases = {
    'albumartist': 'album_artist',
    'album artist': 'album_artist',
    'year': 'date',
    'tyer': 'date',
    'tdrc': 'date',
    'tbpm': 'bpm',
    'tracknumber': 'track',
    'discnumber': 'disc',
    'unsyncedlyrics': 'lyrics',
    'uslt': 'lyrics',
    'tpub': 'publisher',
    'label': 'publisher',
    'tcop': 'copyright',
    'tlan': 'language',
  };

  static String? _cachedMacFfmpegPath;
  static bool _macFfmpegChecked = false;

  /// Whether file-level metadata editing is supported on the current OS.
  static bool get isDesktopPlatform =>
      !kIsWeb && (Platform.isLinux || Platform.isWindows || Platform.isMacOS);

  /// Whether [format] (lowercase extension) supports embedding cover art via FFmpeg.
  static bool supportsEmbeddedCover(String format) =>
      _embeddedCoverFormats.contains(format.toLowerCase());

  /// Whether [format] stores tags on the audio stream (`s:a:0`) instead of container.
  static bool usesAudioStreamMetadata(String format) =>
      _audioStreamMetadataFormats.contains(format.toLowerCase());

  /// Formats a tag key for display.
  static String labelForKey(String canonicalKey) {
    final spec = _specByKey[canonicalKey];
    if (spec != null) return spec.label;
    final cleaned = canonicalKey.replaceAll('_', ' ').replaceAll('-', ' ').trim();
    if (cleaned.isEmpty) return canonicalKey;
    return cleaned[0].toUpperCase() + cleaned.substring(1);
  }

  /// Normalizes a raw tag key to its canonical lowercase key.
  static String canonicalizeKey(String rawKey) {
    final lower = rawKey.trim().toLowerCase();
    if (lower.startsWith('lyrics-')) return 'lyrics';
    return _keyAliases[lower] ?? lower;
  }

  /// Parses the leading positive integer from a `track` or `disc` tag value
  /// (e.g. `"3/12"` -> `3`, `"04"` -> `4`, `"0"` or `""` -> `null`).
  static int? parseLeadingPositiveInt(String? raw) {
    if (raw == null) return null;
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final firstPart = trimmed.split('/').first.trim();
    final parsed = int.tryParse(firstPart);
    if (parsed == null || parsed <= 0) return null;
    return parsed;
  }

  /// Reads ONLY `trackNumber` and `discNumber` headers for [filePaths] inside
  /// a background isolate with `getImage: false` (no cover extraction/decoding,
  /// no UI jank).
  static Future<Map<String, ({int? trackNumber, int? discNumber})>>
  readOrderMetadataBatch(List<String> filePaths) {
    if (filePaths.isEmpty) return Future.value(const {});
    return Isolate.run(() => _readOrderMetadataSync(filePaths));
  }

  static Map<String, ({int? trackNumber, int? discNumber})>
  _readOrderMetadataSync(List<String> filePaths) {
    final results = <String, ({int? trackNumber, int? discNumber})>{};
    for (final path in filePaths) {
      try {
        final file = File(path);
        if (!file.existsSync()) continue;
        final meta = readMetadata(file, getImage: false);
        final trackNum =
            (meta.trackNumber != null && meta.trackNumber! > 0)
                ? meta.trackNumber
                : null;
        final discNum =
            (meta.discNumber != null && meta.discNumber! > 0)
                ? meta.discNumber
                : null;
        if (trackNum != null || discNum != null) {
          results[path] = (trackNumber: trackNum, discNumber: discNum);
        }
      } catch (_) {
        // Ignore unreadable or untagged files without aborting the batch.
      }
    }
    return results;
  }

  /// Lightweight, chunked sync of `trackNumber` and `discNumber` for [tracks]
  /// (defaults to tracks currently missing both values in the local database).
  ///
  /// Processes small chunks in a background isolate (`getImage: false`),
  /// releases macOS security-scoped bookmarks immediately after each chunk,
  /// and writes updates in a single SQLite transaction per chunk.
  static Future<TrackOrderSyncResult> syncMissingOrderMetadata({
    List<Track>? tracks,
    int? chunkSize,
    bool useBookmarks = true,
    void Function(int processed, int total, int updated)? onProgress,
    bool Function()? isCancelled,
    Future<Map<String, ({int? trackNumber, int? discNumber})>> Function(
      List<String> filePaths,
    )?
    batchReader,
  }) async {
    final targets =
        tracks ?? await LocalDatabase.getTracksMissingOrderMetadata();
    final total = targets.length;
    if (total == 0) {
      onProgress?.call(0, 0, 0);
      return const TrackOrderSyncResult(scanned: 0, updated: 0);
    }

    final effectiveChunkSize =
        chunkSize ?? (useBookmarks && Platform.isMacOS ? 20 : 40);
    final reader = batchReader ?? readOrderMetadataBatch;
    var processed = 0;
    var updated = 0;
    var cancelled = false;

    for (var start = 0; start < total; start += effectiveChunkSize) {
      if (isCancelled?.call() == true) {
        cancelled = true;
        break;
      }

      final end = (start + effectiveChunkSize).clamp(0, total);
      final chunk = targets.sublist(start, end);

      final accessedBookmarkPaths = <String>[];
      final pathToTrack = <String, Track>{};

      try {
        for (final track in chunk) {
          var resolvedPath = track.filePath;
          if (useBookmarks &&
              Platform.isMacOS &&
              track.bookmarkData != null &&
              track.bookmarkData!.isNotEmpty) {
            final started = await BookmarkService.startAccessing(
              track.bookmarkData!,
            );
            if (started != null) {
              accessedBookmarkPaths.add(started);
              resolvedPath = started;
            }
          }
          pathToTrack[resolvedPath] = track;
        }

        final metaByPath = await reader(pathToTrack.keys.toList());

        final dbUpdates = <int, ({int? trackNumber, int? discNumber})>{};
        for (final entry in metaByPath.entries) {
          final track = pathToTrack[entry.key];
          final trackId = track?.id;
          if (trackId == null) continue;
          final nextTrack = entry.value.trackNumber ?? track!.trackNumber;
          final nextDisc = entry.value.discNumber ?? track!.discNumber;
          if (nextTrack != track!.trackNumber || nextDisc != track.discNumber) {
            dbUpdates[trackId] = (
              trackNumber: entry.value.trackNumber,
              discNumber: entry.value.discNumber,
            );
          }
        }

        if (dbUpdates.isNotEmpty) {
          await LocalDatabase.updateTracksOrderMetadata(dbUpdates);
          updated += dbUpdates.length;
        }
      } finally {
        for (final accessed in accessedBookmarkPaths) {
          await BookmarkService.stopAccessing(accessed);
        }
      }

      processed = end;
      onProgress?.call(processed, total, updated);

      // Yield briefly to keep animations and input completely responsive.
      await Future<void>.delayed(Duration.zero);
    }

    return TrackOrderSyncResult(
      scanned: processed,
      updated: updated,
      cancelled: cancelled,
    );
  }

  /// Resolves the FFmpeg executable path on desktop platforms, or `null`.
  static Future<String?> resolveFfmpegPath({bool initialize = true}) async {
    if (!isDesktopPlatform) return null;

    if (FfmpegManager.isRequired) {
      final manager = FfmpegManager.instance;
      if (manager.ffmpegPath != null) return manager.ffmpegPath;
      if (!initialize) return null;
      final ok = await manager.initialize();
      return ok ? manager.ffmpegPath : null;
    }

    if (Platform.isMacOS) {
      if (_macFfmpegChecked) return _cachedMacFfmpegPath;
      if (!initialize) return null;
      _macFfmpegChecked = true;
      for (final candidate in const [
        'ffmpeg',
        '/opt/homebrew/bin/ffmpeg',
        '/usr/local/bin/ffmpeg',
      ]) {
        try {
          if (candidate.startsWith('/') && !await File(candidate).exists()) {
            continue;
          }
          final res = await Process.run(candidate, ['-version']);
          if (res.exitCode == 0) {
            _cachedMacFfmpegPath = candidate;
            return candidate;
          }
        } catch (_) {}
      }
    }

    return null;
  }

  /// Checks whether writing metadata to audio files is currently possible.
  static Future<FileWriteAvailability> checkWriteAvailability({
    String? ffmpegPathOverride,
  }) async {
    if (ffmpegPathOverride != null) {
      return FileWriteAvailability(
        supportedOnPlatform: true,
        ffmpegAvailable: true,
        ffmpegPath: ffmpegPathOverride,
        canDownloadFfmpeg: FfmpegManager.isRequired,
      );
    }
    if (!isDesktopPlatform) {
      return const FileWriteAvailability(
        supportedOnPlatform: false,
        ffmpegAvailable: false,
        canDownloadFfmpeg: false,
      );
    }
    final ffmpeg = await resolveFfmpegPath(initialize: true);
    return FileWriteAvailability(
      supportedOnPlatform: true,
      ffmpegAvailable: ffmpeg != null,
      ffmpegPath: ffmpeg,
      canDownloadFfmpeg: FfmpegManager.isRequired,
    );
  }

  /// Reads all metadata from [filePath].
  ///
  /// Uses FFmpeg when available (reads every raw tag + technical info in a
  /// single call without leaking file handles). Falls back to
  /// `audio_metadata_reader` on platforms without FFmpeg (e.g. Android).
  static Future<TrackFileMetadata> readFileMetadata(
    String filePath, {
    String? bookmarkData,
    String? ffmpegPathOverride,
  }) async {
    final ext = _extensionOf(filePath);
    return _withFileAccess(
      filePath,
      bookmarkData: bookmarkData,
      action: (resolvedPath) async {
        final file = File(resolvedPath);
        if (!await file.exists()) {
          throw FileSystemException('Audio file not found', resolvedPath);
        }

        final ffmpeg =
            ffmpegPathOverride ?? await resolveFfmpegPath(initialize: true);
        if (ffmpeg != null) {
          return _readViaFfmpeg(ffmpeg, resolvedPath, ext);
        }
        return _readViaMetadataReader(file, ext);
      },
    );
  }

  static Future<TrackFileMetadata> _readViaFfmpeg(
    String ffmpeg,
    String filePath,
    String ext,
  ) async {
    final args = <String>['-hide_banner', '-i', filePath];
    if (usesAudioStreamMetadata(ext)) {
      args.addAll(['-map_metadata', '0:s:a:0']);
    }
    args.addAll(['-f', 'ffmetadata', '-']);

    final result = await Process.run(
      ffmpeg,
      args,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
    );
    final stdoutText = result.stdout as String? ?? '';
    final stderrText = result.stderr as String? ?? '';

    if (result.exitCode != 0 && stdoutText.trim().isEmpty) {
      throw ProcessException(
        ffmpeg,
        args,
        stderrText.trim().isEmpty ? 'Failed to read metadata' : stderrText.trim(),
        result.exitCode,
      );
    }

    final rawTags = parseFfmetadata(stdoutText);
    final tags = <String, String>{};
    final originalKeys = <String, String>{};

    for (final entry in rawTags.entries) {
      final canonical = canonicalizeKey(entry.key);
      if (canonical.isEmpty) continue;
      // Prefer exact canonical key if both canonical and alias exist.
      final isExact = entry.key.trim().toLowerCase() == canonical;
      if (!tags.containsKey(canonical) || isExact) {
        tags[canonical] = entry.value;
        originalKeys[canonical] = entry.key;
      }
    }

    final info = parseFfmpegStderrInfo(stderrText);
    return TrackFileMetadata(
      tags: tags,
      originalKeys: originalKeys,
      hasEmbeddedCover: info.hasEmbeddedCover,
      coverCodec: info.coverCodec,
      bitrate: info.bitrate,
      sampleRate: info.sampleRate,
      duration: info.duration,
      format: ext,
    );
  }

  static TrackFileMetadata _readViaMetadataReader(File file, String ext) {
    final meta = readMetadata(file, getImage: false);
    final tags = <String, String>{};
    void put(String key, String? value) {
      if (value != null && value.trim().isNotEmpty) {
        tags[key] = value.trim();
      }
    }

    put('title', meta.title);
    put('artist', meta.artist);
    put('album', meta.album);
    // audio_metadata_reader returns DateTime(0) for missing MP3 years.
    if (meta.year != null && meta.year!.year > 0) {
      put('date', meta.year!.year.toString());
    }
    if (meta.genres.isNotEmpty) {
      put('genre', meta.genres.where((g) => g.trim().isNotEmpty).join(', '));
    }
    if (meta.trackNumber != null && meta.trackNumber! > 0) {
      put(
        'track',
        meta.trackTotal != null && meta.trackTotal! > 0
            ? '${meta.trackNumber}/${meta.trackTotal}'
            : '${meta.trackNumber}',
      );
    }
    if (meta.discNumber != null && meta.discNumber! > 0) {
      put(
        'disc',
        meta.totalDisc != null && meta.totalDisc! > 0
            ? '${meta.discNumber}/${meta.totalDisc}'
            : '${meta.discNumber}',
      );
    }
    if (meta.performers.isNotEmpty) {
      put('performer', meta.performers.join(', '));
    }
    // audio_metadata_reader 1.4.2 sets language = artist on FLAC/OGG; skip that bug.
    if (ext != 'flac' && ext != 'ogg' && ext != 'opus') {
      put('language', meta.language);
    }
    put('lyrics', meta.lyrics);

    return TrackFileMetadata(
      tags: tags,
      hasEmbeddedCover: false,
      bitrate: meta.bitrate,
      sampleRate: meta.sampleRate,
      duration: meta.duration,
      format: ext,
    );
  }

  /// Parses FFmpeg's `ffmetadata` (`;FFMETADATA1`) text output into global tags.
  ///
  /// Ignores comments, `[CHAPTER]`/`[STREAM]` sections, and handles escaping of
  /// `=`, `;`, `#`, `\`, and backslash-escaped newlines.
  static Map<String, String> parseFfmetadata(String content) {
    final normalized = content.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final result = <String, String>{};
    var i = 0;
    final len = normalized.length;

    while (i < len) {
      final lineStart = i;
      // Skip empty lines.
      if (normalized[i] == '\n') {
        i++;
        continue;
      }

      // Skip comments.
      if (normalized[i] == ';' || normalized[i] == '#') {
        final nl = normalized.indexOf('\n', i);
        i = nl == -1 ? len : nl + 1;
        continue;
      }

      // Stop at section headers like [CHAPTER] or [STREAM].
      if (normalized[i] == '[') {
        final nl = normalized.indexOf('\n', i);
        final header = (nl == -1 ? normalized.substring(i) : normalized.substring(i, nl)).trim();
        if (header.endsWith(']')) {
          break;
        }
      }

      // Read key until unescaped '='.
      final keyBuf = StringBuffer();
      var foundEq = false;
      while (i < len) {
        final ch = normalized[i];
        if (ch == '\\' && i + 1 < len) {
          keyBuf.write(normalized[i + 1]);
          i += 2;
        } else if (ch == '=') {
          foundEq = true;
          i++;
          break;
        } else if (ch == '\n') {
          i++;
          break;
        } else {
          keyBuf.write(ch);
          i++;
        }
      }

      if (!foundEq) {
        if (i == lineStart) i++;
        continue;
      }

      // Read value until unescaped '\n'.
      final valBuf = StringBuffer();
      while (i < len) {
        final ch = normalized[i];
        if (ch == '\\' && i + 1 < len) {
          final next = normalized[i + 1];
          valBuf.write(next);
          i += 2;
        } else if (ch == '\n') {
          i++;
          break;
        } else {
          valBuf.write(ch);
          i++;
        }
      }

      final key = keyBuf.toString().trim();
      if (key.isNotEmpty) {
        result[key] = valBuf.toString();
      }
    }

    return result;
  }

  /// Extracts duration, bitrate, sample rate, and embedded cover info from
  /// FFmpeg stderr output.
  static FfmpegStreamInfo parseFfmpegStderrInfo(String stderr) {
    Duration? duration;
    int? bitrate;
    int? sampleRate;
    var hasCover = false;
    String? coverCodec;

    final durationMatch = RegExp(
      r'Duration:\s*(\d+):(\d+):(\d+)(?:\.(\d+))?',
    ).firstMatch(stderr);
    if (durationMatch != null) {
      final h = int.tryParse(durationMatch.group(1)!) ?? 0;
      final m = int.tryParse(durationMatch.group(2)!) ?? 0;
      final s = int.tryParse(durationMatch.group(3)!) ?? 0;
      final fracRaw = durationMatch.group(4) ?? '0';
      final fracMs =
          int.tryParse(fracRaw.padRight(3, '0').substring(0, 3)) ?? 0;
      duration = Duration(hours: h, minutes: m, seconds: s, milliseconds: fracMs);
    }

    final bitrateMatch = RegExp(r'bitrate:\s*(\d+)\s*kb/s').firstMatch(stderr);
    if (bitrateMatch != null) {
      final kbps = int.tryParse(bitrateMatch.group(1)!);
      if (kbps != null) bitrate = kbps * 1000;
    }

    final srMatch = RegExp(r'Audio:[^\n]*?(\d+)\s*Hz').firstMatch(stderr);
    if (srMatch != null) {
      sampleRate = int.tryParse(srMatch.group(1)!);
    }

    final coverMatch = RegExp(
      r'Video:\s*([a-zA-Z0-9_]+)[^\n]*\(attached pic\)',
      caseSensitive: false,
    ).firstMatch(stderr);
    if (coverMatch != null) {
      hasCover = true;
      coverCodec = coverMatch.group(1)?.toLowerCase();
    }

    return FfmpegStreamInfo(
      duration: duration,
      bitrate: bitrate,
      sampleRate: sampleRate,
      hasEmbeddedCover: hasCover,
      coverCodec: coverCodec,
    );
  }

  /// Detects real image extension (`png`, `jpg`, `webp`) from file magic bytes.
  static String detectImageExtension(Uint8List bytes, {String fallback = 'jpg'}) {
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'jpg';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'webp';
    }
    return fallback;
  }

  /// Extracts the full-resolution embedded cover image from [audioPath] into
  /// [tempDir]. Returns `null` if the file has no embedded cover.
  static Future<File?> extractEmbeddedCover(
    String audioPath,
    Directory tempDir, {
    String? bookmarkData,
    String? ffmpegPathOverride,
  }) async {
    return _withFileAccess(
      audioPath,
      bookmarkData: bookmarkData,
      action: (resolvedPath) async {
        final file = File(resolvedPath);
        if (!await file.exists()) return null;

        final ffmpeg =
            ffmpegPathOverride ?? await resolveFfmpegPath(initialize: true);
        if (ffmpeg != null) {
          // Inspect codec first so we save with the matching extension.
          final probe = await Process.run(
            ffmpeg,
            ['-hide_banner', '-i', resolvedPath, '-f', 'ffmetadata', '-'],
            stderrEncoding: utf8,
          );
          final info = parseFfmpegStderrInfo(probe.stderr as String? ?? '');
          if (!info.hasEmbeddedCover) return null;

          final ext = switch (info.coverCodec) {
            'png' => 'png',
            'webp' => 'webp',
            _ => 'jpg',
          };
          final outFile = File(p.join(tempDir.path, 'cover.$ext'));
          final res = await Process.run(ffmpeg, [
            '-y',
            '-v',
            'error',
            '-i',
            resolvedPath,
            '-an',
            '-map',
            '0:v:0',
            '-c:v',
            'copy',
            outFile.path,
          ]);
          if (res.exitCode == 0 &&
              await outFile.exists() &&
              await outFile.length() > 0) {
            return outFile;
          }
          // Fallback: transcode single frame to PNG if stream copy failed.
          final fallbackOut = File(p.join(tempDir.path, 'cover_fallback.png'));
          final res2 = await Process.run(ffmpeg, [
            '-y',
            '-v',
            'error',
            '-i',
            resolvedPath,
            '-an',
            '-map',
            '0:v:0',
            '-frames:v',
            '1',
            fallbackOut.path,
          ]);
          if (res2.exitCode == 0 &&
              await fallbackOut.exists() &&
              await fallbackOut.length() > 0) {
            return fallbackOut;
          }
          return null;
        }

        try {
          final meta = readMetadata(file, getImage: true);
          if (meta.pictures.isEmpty || meta.pictures.first.bytes.isEmpty) {
            return null;
          }
          final bytes = meta.pictures.first.bytes;
          final ext = detectImageExtension(bytes);
          final outFile = File(p.join(tempDir.path, 'cover.$ext'));
          await outFile.writeAsBytes(bytes);
          return outFile;
        } catch (_) {
          return null;
        }
      },
    );
  }

  /// Creates a distinct cached album art file for [targetFilePath] inside
  /// `<appDocuments>/album_art/` (or [artDirOverride] in tests).
  ///
  /// Uses a timestamped filename so `FileImage` caches and `WaveformView`
  /// detect the update immediately without sharing a file with the source track.
  /// Returns `null` if the source has no artwork available.
  static Future<String?> saveAlbumArtCopy({
    required String targetFilePath,
    required String? sourceAlbumArtPath,
    String? sourceAudioPath,
    String? sourceBookmarkData,
    Directory? artDirOverride,
  }) async {
    Uint8List? bytes;

    if (sourceAlbumArtPath != null && sourceAlbumArtPath.isNotEmpty) {
      final srcFile = File(sourceAlbumArtPath);
      if (await srcFile.exists()) {
        try {
          final raw = await srcFile.readAsBytes();
          if (raw.isNotEmpty) bytes = raw;
        } catch (_) {}
      }
    }

    if (bytes == null && sourceAudioPath != null && sourceAudioPath.isNotEmpty) {
      Directory? tmp;
      try {
        tmp = await Directory.systemTemp.createTemp('opentune_art_');
        final extracted = await extractEmbeddedCover(
          sourceAudioPath,
          tmp,
          bookmarkData: sourceBookmarkData,
        );
        if (extracted != null) {
          final raw = await extracted.readAsBytes();
          if (raw.isNotEmpty) {
            bytes = await _resizeToPngOrKeep(raw);
          }
        }
      } catch (_) {
      } finally {
        if (tmp != null && await tmp.exists()) {
          try {
            await tmp.delete(recursive: true);
          } catch (_) {}
        }
      }
    }

    if (bytes == null || bytes.isEmpty) return null;

    final artDir = artDirOverride ??
        Directory(p.join((await getApplicationDocumentsDirectory()).path, 'album_art'));
    if (!await artDir.exists()) {
      await artDir.create(recursive: true);
    }

    final ext = detectImageExtension(bytes, fallback: 'png');
    final hash = targetFilePath.hashCode.toUnsigned(32).toRadixString(16);
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final destFile = File(p.join(artDir.path, '${hash}_$stamp.$ext'));
    await destFile.writeAsBytes(bytes);
    return destFile.path;
  }

  static Future<Uint8List> _resizeToPngOrKeep(Uint8List raw) async {
    try {
      final codec = await instantiateImageCodec(
        raw,
        targetWidth: _albumArtTargetSize,
        targetHeight: _albumArtTargetSize,
      );
      final frame = await codec.getNextFrame();
      final byteData = await frame.image.toByteData(format: ImageByteFormat.png);
      codec.dispose();
      if (byteData != null) {
        return byteData.buffer.asUint8List();
      }
    } catch (_) {}
    return raw;
  }

  /// Writes [tagsToSet] and removes [tagsToRemove] (and optionally embeds
  /// [coverImageFile]) directly into [filePath] using FFmpeg without re-encoding
  /// the audio stream.
  static Future<MetadataWriteResult> writeFileMetadata({
    required String filePath,
    required Map<String, String> tagsToSet,
    Set<String> tagsToRemove = const {},
    Map<String, String> originalKeys = const {},
    File? coverImageFile,
    String? bookmarkData,
    String? ffmpegPathOverride,
  }) async {
    final ext = _extensionOf(filePath);
    if (ext == 'aac') {
      return const MetadataWriteResult.fail(
        'Raw .aac files do not support embedded metadata tags.',
      );
    }

    final availability = await checkWriteAvailability(
      ffmpegPathOverride: ffmpegPathOverride,
    );
    if (!availability.supportedOnPlatform) {
      return const MetadataWriteResult.fail(
        'Editing audio files is not supported on this platform.',
      );
    }
    final ffmpeg = availability.ffmpegPath;
    if (ffmpeg == null) {
      return const MetadataWriteResult.fail(
        'FFmpeg is not installed.',
      );
    }

    String? warning;
    var embedCover = coverImageFile != null;
    if (embedCover && !supportsEmbeddedCover(ext)) {
      embedCover = false;
      warning =
          'Cover art was updated in the library only (.${ext.toUpperCase()} does not support embedding cover art here).';
    }

    if (tagsToSet.isEmpty && tagsToRemove.isEmpty && !embedCover) {
      return MetadataWriteResult.ok(warning: warning);
    }

    return _withFileAccess(
      filePath,
      bookmarkData: bookmarkData,
      action: (resolvedPath) async {
        final targetFile = File(resolvedPath);
        if (!await targetFile.exists()) {
          return MetadataWriteResult.fail('Audio file not found: $resolvedPath');
        }

        Directory? helperTempDir;
        File? preparedCover;
        var coverNeedsJpegTranscode = false;

        try {
          if (embedCover && coverImageFile != null) {
            final coverBytes = await coverImageFile.readAsBytes();
            if (coverBytes.isEmpty) {
              embedCover = false;
            } else {
              final realExt = detectImageExtension(coverBytes, fallback: 'jpg');
              if (realExt == 'webp') {
                coverNeedsJpegTranscode = true;
              }
              helperTempDir =
                  await Directory.systemTemp.createTemp('opentune_meta_');
              preparedCover =
                  File(p.join(helperTempDir.path, 'cover.$realExt'));
              await preparedCover.writeAsBytes(coverBytes);
            }
          }

          final args = _buildWriteArgs(
            inputPath: resolvedPath,
            ext: ext,
            tagsToSet: tagsToSet,
            tagsToRemove: tagsToRemove,
            originalKeys: originalKeys,
            coverFile: embedCover ? preparedCover : null,
            transcodeCoverToJpeg: coverNeedsJpegTranscode,
          );

          final baseName = p.basename(resolvedPath);
          final stamp = DateTime.now().microsecondsSinceEpoch;
          final siblingTemp = File(
            p.join(p.dirname(resolvedPath), '.opentune_meta_${stamp}_$baseName'),
          );

          File? outTemp = siblingTemp;
          var usedSystemTemp = false;

          Future<ProcessResult> runWrite(File destination) {
            return Process.run(
              ffmpeg,
              [...args, destination.path],
              stdoutEncoding: utf8,
              stderrEncoding: utf8,
            );
          }

          var res = await runWrite(outTemp);
          // On sandboxed macOS, a bookmark grants access to the file itself,
          // not necessarily to create sibling files in the parent directory.
          if (res.exitCode != 0 && Platform.isMacOS && !await outTemp.exists()) {
            helperTempDir ??=
                await Directory.systemTemp.createTemp('opentune_meta_');
            outTemp = File(p.join(helperTempDir.path, 'out_$baseName'));
            usedSystemTemp = true;
            res = await runWrite(outTemp);
          }

          if (res.exitCode != 0 ||
              !await outTemp.exists() ||
              await outTemp.length() == 0) {
            final stderrMsg = (res.stderr as String? ?? '').trim();
            await _safeDelete(siblingTemp);
            await _safeDelete(outTemp);
            return MetadataWriteResult.fail(
              stderrMsg.isEmpty
                  ? 'FFmpeg exited with code ${res.exitCode}.'
                  : stderrMsg.split('\n').last,
            );
          }

          await _replaceFile(
            sourceTemp: outTemp,
            targetFile: targetFile,
            copyInPlace: usedSystemTemp,
          );
          return MetadataWriteResult.ok(warning: warning);
        } catch (e) {
          return MetadataWriteResult.fail(e.toString());
        } finally {
          if (helperTempDir != null && await helperTempDir.exists()) {
            try {
              await helperTempDir.delete(recursive: true);
            } catch (_) {}
          }
        }
      },
    );
  }

  static List<String> _buildWriteArgs({
    required String inputPath,
    required String ext,
    required Map<String, String> tagsToSet,
    required Set<String> tagsToRemove,
    required Map<String, String> originalKeys,
    required File? coverFile,
    required bool transcodeCoverToJpeg,
  }) {
    final args = <String>['-y', '-v', 'error', '-i', inputPath];

    if (coverFile != null) {
      args.addAll(['-i', coverFile.path]);
      args.addAll(['-map', '0:a', '-map', '1:v']);
    } else {
      args.addAll(['-map', '0']);
    }

    args.addAll(['-map_metadata', '0']);
    final streamTags = usesAudioStreamMetadata(ext);
    if (streamTags) {
      args.addAll(['-map_metadata:s:a:0', '0:s:a:0']);
    }

    if (coverFile != null && transcodeCoverToJpeg) {
      args.addAll(['-c:a', 'copy', '-c:v', 'mjpeg']);
    } else {
      args.addAll(['-c', 'copy']);
    }

    if (ext == 'mp3') {
      args.addAll(['-id3v2_version', '3']);
    }

    if (coverFile != null) {
      args.addAll([
        '-disposition:v:0',
        'attached_pic',
        '-metadata:s:v:0',
        'title=Album cover',
        '-metadata:s:v:0',
        'comment=Cover (front)',
      ]);
    }

    final metaFlag = streamTags ? '-metadata:s:a:0' : '-metadata';

    for (final canonical in tagsToRemove) {
      final rawKey = _writeKeyFor(canonical, ext, originalKeys);
      args.addAll([metaFlag, '$rawKey=']);
      if (rawKey != canonical) {
        args.addAll([metaFlag, '$canonical=']);
      }
    }

    for (final entry in tagsToSet.entries) {
      final canonical = entry.key;
      final value = entry.value;
      final rawKey = _writeKeyFor(canonical, ext, originalKeys);
      args.addAll([metaFlag, '$rawKey=$value']);
    }

    return args;
  }

  static String _writeKeyFor(
    String canonical,
    String ext,
    Map<String, String> originalKeys,
  ) {
    final existing = originalKeys[canonical];
    if (existing != null && existing.isNotEmpty) return existing;
    if (ext == 'mp3' && canonical == 'bpm') return 'TBPM';
    return canonical;
  }

  static Future<void> _replaceFile({
    required File sourceTemp,
    required File targetFile,
    required bool copyInPlace,
  }) async {
    if (copyInPlace) {
      final sink = targetFile.openWrite(mode: FileMode.writeOnly);
      try {
        await sink.addStream(sourceTemp.openRead());
        await sink.flush();
      } finally {
        await sink.close();
      }
      await _safeDelete(sourceTemp);
      return;
    }

    if (Platform.isWindows) {
      final backup = File(
        '${targetFile.path}.opentune_bak_${DateTime.now().microsecondsSinceEpoch}',
      );
      try {
        await targetFile.rename(backup.path);
        await sourceTemp.rename(targetFile.path);
        await _safeDelete(backup);
      } catch (e) {
        // Restore backup if replacing failed.
        if (!await targetFile.exists() && await backup.exists()) {
          try {
            await backup.rename(targetFile.path);
          } catch (_) {}
        }
        await _safeDelete(sourceTemp);
        rethrow;
      }
      return;
    }

    try {
      await sourceTemp.rename(targetFile.path);
    } catch (_) {
      // Cross-device or permission fallback: overwrite in place.
      final sink = targetFile.openWrite(mode: FileMode.writeOnly);
      try {
        await sink.addStream(sourceTemp.openRead());
        await sink.flush();
      } finally {
        await sink.close();
      }
      await _safeDelete(sourceTemp);
    }
  }

  static Future<void> _safeDelete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  static Future<T> _withFileAccess<T>(
    String filePath, {
    required String? bookmarkData,
    required Future<T> Function(String resolvedPath) action,
  }) async {
    String resolvedPath = filePath;
    String? accessedBookmarkPath;
    if (bookmarkData != null && bookmarkData.isNotEmpty) {
      final started = await BookmarkService.startAccessing(bookmarkData);
      if (started != null) {
        accessedBookmarkPath = started;
        resolvedPath = started;
      }
    }
    try {
      return await action(resolvedPath);
    } finally {
      if (accessedBookmarkPath != null) {
        await BookmarkService.stopAccessing(accessedBookmarkPath);
      }
    }
  }

  static String _extensionOf(String filePath) {
    final ext = p.extension(filePath).toLowerCase();
    return ext.startsWith('.') ? ext.substring(1) : ext;
  }
}
