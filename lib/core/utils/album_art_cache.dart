import 'dart:io';
import 'dart:ui' show ImageByteFormat, instantiateImageCodec;

import 'package:audio_metadata_reader/audio_metadata_reader.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'bookmark_service.dart';
import 'ffmpeg_manager.dart';

/// On-demand cache for higher-resolution album artwork shown behind the player
/// waveform (instead of upscaling the 256x256 library thumbnail).
///
/// Files are stored under `<tmpDir>/album_art_hd_cache/` and managed by
/// `CacheService`.
class AlbumArtCache {
  AlbumArtCache._();

  static const int _maxDimension = 800;
  static const int _cacheVersion = 1;
  static const String cacheDirName = 'album_art_hd_cache';

  static final Map<String, String?> _sessionCache = {};
  static String? _cachedMacFfmpeg;
  static bool _macFfmpegChecked = false;

  /// Clears the in-memory lookup map (called when `CacheService.clearAll` runs).
  static void clearSessionCache() {
    _sessionCache.clear();
  }

  /// Resolves a cached high-resolution (up to 800px) cover image extracted from
  /// [trackFilePath], returning `null` if the audio file is unavailable or has
  /// no embedded cover (callers should keep showing their fallback thumbnail).
  static Future<String?> resolveHighResCover({
    required String? trackFilePath,
    String? bookmarkData,
    Directory? cacheDirOverride,
    String? ffmpegPathOverride,
  }) async {
    if (trackFilePath == null || trackFilePath.isEmpty || kIsWeb) return null;

    String resolvedPath = trackFilePath;
    String? accessedBookmarkPath;
    if (bookmarkData != null && bookmarkData.isNotEmpty) {
      final started = await BookmarkService.startAccessing(bookmarkData);
      if (started != null) {
        accessedBookmarkPath = started;
        resolvedPath = started;
      }
    }

    try {
      final audioFile = File(resolvedPath);
      if (!await audioFile.exists()) return null;

      final stat = await audioFile.stat();
      final key = _cacheKey(resolvedPath, stat);

      if (cacheDirOverride == null && _sessionCache.containsKey(key)) {
        final cached = _sessionCache[key];
        if (cached == null || await File(cached).exists()) {
          return cached;
        }
      }

      final cacheDir =
          cacheDirOverride ??
          Directory(p.join((await getTemporaryDirectory()).path, cacheDirName));
      final outFile = File(p.join(cacheDir.path, '$key.jpg'));

      if (await outFile.exists() && await outFile.length() > 0) {
        if (cacheDirOverride == null) _sessionCache[key] = outFile.path;
        return outFile.path;
      }

      if (!await cacheDir.exists()) {
        await cacheDir.create(recursive: true);
      }

      final ffmpeg = ffmpegPathOverride ?? await _resolveFfmpeg();
      bool extracted = false;
      if (ffmpeg != null) {
        extracted = await _extractWithFfmpeg(ffmpeg, resolvedPath, outFile);
      } else {
        extracted = await _extractWithMetadataReader(audioFile, outFile);
      }

      final result = extracted && await outFile.exists() && await outFile.length() > 0
          ? outFile.path
          : null;
      if (cacheDirOverride == null) {
        _sessionCache[key] = result;
      }
      return result;
    } catch (_) {
      return null;
    } finally {
      if (accessedBookmarkPath != null) {
        await BookmarkService.stopAccessing(accessedBookmarkPath);
      }
    }
  }

  static Future<bool> _extractWithFfmpeg(
    String ffmpeg,
    String audioPath,
    File outFile,
  ) async {
    final tmpOut = File(
      p.join(
        outFile.parent.path,
        '.tmp_${DateTime.now().microsecondsSinceEpoch}_${p.basename(outFile.path)}',
      ),
    );
    try {
      final res = await Process.run(ffmpeg, [
        '-y',
        '-v',
        'error',
        '-i',
        audioPath,
        '-an',
        '-map',
        '0:v:0',
        '-frames:v',
        '1',
        '-vf',
        'scale=w=$_maxDimension:h=$_maxDimension:force_original_aspect_ratio=decrease',
        '-q:v',
        '3',
        tmpOut.path,
      ]);
      if (res.exitCode == 0 &&
          await tmpOut.exists() &&
          await tmpOut.length() > 0) {
        try {
          await tmpOut.rename(outFile.path);
        } catch (_) {
          await tmpOut.copy(outFile.path);
          await _safeDelete(tmpOut);
        }
        return true;
      }
      await _safeDelete(tmpOut);
      return false;
    } catch (_) {
      await _safeDelete(tmpOut);
      return false;
    }
  }

  static Future<bool> _extractWithMetadataReader(
    File audioFile,
    File outFile,
  ) async {
    try {
      final meta = readMetadata(audioFile, getImage: true);
      if (meta.pictures.isEmpty || meta.pictures.first.bytes.isEmpty) {
        return false;
      }
      final raw = meta.pictures.first.bytes;
      Uint8List toWrite = raw;
      try {
        final codec = await instantiateImageCodec(raw);
        final frame = await codec.getNextFrame();
        final w = frame.image.width;
        final h = frame.image.height;
        frame.image.dispose();
        codec.dispose();

        if (w > _maxDimension || h > _maxDimension) {
          final targetW = w >= h ? _maxDimension : null;
          final targetH = h > w ? _maxDimension : null;
          final resizedCodec = await instantiateImageCodec(
            raw,
            targetWidth: targetW,
            targetHeight: targetH,
          );
          final resizedFrame = await resizedCodec.getNextFrame();
          final byteData = await resizedFrame.image.toByteData(
            format: ImageByteFormat.png,
          );
          resizedFrame.image.dispose();
          resizedCodec.dispose();
          if (byteData != null) {
            toWrite = byteData.buffer.asUint8List();
          }
        }
      } catch (_) {}

      await outFile.writeAsBytes(toWrite);
      return true;
    } catch (_) {
      return false;
    }
  }

  static Future<String?> _resolveFfmpeg() async {
    if (FfmpegManager.isRequired) {
      return FfmpegManager.instance.ffmpegPath;
    }
    if (Platform.isMacOS) {
      if (_macFfmpegChecked) return _cachedMacFfmpeg;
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
            _cachedMacFfmpeg = candidate;
            return candidate;
          }
        } catch (_) {}
      }
    }
    return null;
  }

  static String _cacheKey(String filePath, FileStat stat) {
    final raw =
        'v${_cacheVersion}_${filePath}_${stat.modified.millisecondsSinceEpoch}_${stat.size}';
    // Stable FNV-1a 32-bit hash (String.hashCode can vary across VM runs).
    var hash = 0x811c9dc5;
    for (final unit in raw.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return 'hd_${hash.toRadixString(16).padLeft(8, '0')}';
  }

  static Future<void> _safeDelete(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}
