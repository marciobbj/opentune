import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

import '../../domain/entities/album_group.dart';
import '../theme/app_colors.dart';
import 'album_art_cache.dart';

/// Generates Instagram Stories-sized PNG cards (`1080x1920`) for sharing
/// either the active track or an album from the library.
class ShareImageGenerator {
  static const double _width = 1080;
  static const double _height = 1920;

  static const double _cardWidth = 860;
  static const double _cardRadius = 36;
  static const double _cardPadX = 52;
  static const double _cardPadTop = 52;
  static const double _cardPadBottom = 42;
  static const double _contentWidth = _cardWidth - (_cardPadX * 2); // 756
  static const double _coverSize = _contentWidth; // 756
  static const double _coverRadius = 26;

  /// Generates a share card for a single track featuring:
  /// - Blurred high-res cover background + dark vignette
  /// - Dark obsidian card with square HD album artwork (or vinyl fallback)
  /// - Track title, artist, and optional album name
  /// - Tinted waveform visualization with playback progress & timestamps
  /// - OpenTune branding
  static Future<File?> generate({
    required String trackTitle,
    required String artistName,
    String? albumName,
    String? albumArtPath,
    String? trackFilePath,
    String? trackBookmarkData,
    List<double>? waveformData,
    Duration? duration,
    Duration? position,
    Color primaryColor = AppColors.primary,
    Directory? outputDirOverride,
  }) async {
    ui.Image? artImage;
    try {
      final resolvedArt = await _resolveArtPath(
        albumArtPath: albumArtPath,
        trackFilePath: trackFilePath,
        bookmarkData: trackBookmarkData,
      );
      if (resolvedArt != null) {
        artImage = await _loadImage(resolvedArt, targetSize: 1080);
      }

      final cleanAlbum = _normalizeOptionalLabel(
        albumName,
        ignoreValue: AlbumGroup.unknownAlbumName,
      );
      final cleanArtist = artistName.trim().isNotEmpty
          ? artistName.trim()
          : 'Unknown Artist';
      final hasDuration = duration != null && duration > Duration.zero;
      final clampedPos = hasDuration && position != null
          ? Duration(
              milliseconds: position.inMilliseconds.clamp(
                0,
                duration.inMilliseconds,
              ),
            )
          : Duration.zero;
      final progress = hasDuration && clampedPos > Duration.zero
          ? (clampedPos.inMilliseconds / duration.inMilliseconds).clamp(
              0.0,
              1.0,
            )
          : 0.0;

      final titleParagraph = _buildParagraph(
        trackTitle.trim().isNotEmpty ? trackTitle.trim() : 'Untitled Track',
        fontSize: 48,
        fontWeight: FontWeight.w700,
        color: const Color(0xFFF8FAFC),
        maxWidth: _contentWidth,
        maxLines: 2,
      );
      final artistParagraph = _buildParagraph(
        cleanArtist,
        fontSize: 30,
        fontWeight: FontWeight.w500,
        color: const Color(0xFFCBD5E1),
        maxWidth: _contentWidth,
        maxLines: 1,
      );
      final albumParagraph = cleanAlbum != null
          ? _buildParagraph(
              cleanAlbum,
              fontSize: 24,
              fontWeight: FontWeight.w400,
              color: const Color(0xFF64748B),
              maxWidth: _contentWidth,
              maxLines: 1,
            )
          : null;
      final elapsedParagraph = hasDuration
          ? _buildParagraph(
              _formatDuration(clampedPos),
              fontSize: 22,
              fontWeight: FontWeight.w500,
              color: const Color(0xFF64748B),
              maxWidth: _contentWidth / 2,
              maxLines: 1,
              tabularFigures: true,
            )
          : null;
      final totalParagraph = hasDuration
          ? _buildParagraph(
              _formatDuration(duration),
              fontSize: 22,
              fontWeight: FontWeight.w500,
              color: const Color(0xFF64748B),
              maxWidth: _contentWidth / 2,
              maxLines: 1,
              textAlign: TextAlign.right,
              tabularFigures: true,
            )
          : null;

      try {
        const waveformHeight = 88.0;
        const brandingHeight = 42.0;

        var innerHeight = _cardPadTop + _coverSize + 40.0;
        innerHeight += titleParagraph.height + 10.0;
        innerHeight += artistParagraph.height;
        if (albumParagraph != null) {
          innerHeight += 8.0 + albumParagraph.height;
        }
        innerHeight += 34.0 + waveformHeight;
        if (elapsedParagraph != null) {
          innerHeight += 12.0 + elapsedParagraph.height;
        }
        innerHeight += 32.0 + 1.0 + 28.0 + brandingHeight + _cardPadBottom;

        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, _width, _height));

        _drawBackground(canvas, artImage, primaryColor);

        final cardX = (_width - _cardWidth) / 2;
        final cardY = (_height - innerHeight) / 2;
        _drawCardShell(canvas, Rect.fromLTWH(cardX, cardY, _cardWidth, innerHeight));

        final contentX = cardX + _cardPadX;
        var cursorY = cardY + _cardPadTop;

        _drawCoverArt(
          canvas,
          Rect.fromLTWH(contentX, cursorY, _coverSize, _coverSize),
          artImage,
          primaryColor,
        );
        cursorY += _coverSize + 40.0;

        canvas.drawParagraph(titleParagraph, Offset(contentX, cursorY));
        cursorY += titleParagraph.height + 10.0;

        canvas.drawParagraph(artistParagraph, Offset(contentX, cursorY));
        cursorY += artistParagraph.height;

        if (albumParagraph != null) {
          cursorY += 8.0;
          canvas.drawParagraph(albumParagraph, Offset(contentX, cursorY));
          cursorY += albumParagraph.height;
        }

        cursorY += 34.0;
        _drawWaveform(
          canvas,
          waveformData,
          Rect.fromLTWH(contentX, cursorY, _contentWidth, waveformHeight),
          primaryColor: primaryColor,
          progress: progress,
        );
        cursorY += waveformHeight;

        if (elapsedParagraph != null && totalParagraph != null) {
          cursorY += 12.0;
          canvas.drawParagraph(elapsedParagraph, Offset(contentX, cursorY));
          canvas.drawParagraph(
            totalParagraph,
            Offset(contentX + _contentWidth / 2, cursorY),
          );
          cursorY += elapsedParagraph.height;
        }

        cursorY += 32.0;
        _drawDivider(canvas, contentX, cursorY, _contentWidth);
        cursorY += 1.0 + 28.0;

        await _drawBranding(canvas, cardX, cursorY, _cardWidth, primaryColor);

        return await _exportPicture(
          recorder,
          prefix: 'opentune_share',
          outputDirOverride: outputDirOverride,
        );
      } finally {
        titleParagraph.dispose();
        artistParagraph.dispose();
        albumParagraph?.dispose();
        elapsedParagraph?.dispose();
        totalParagraph?.dispose();
      }
    } catch (e) {
      debugPrint('Error generating share image: $e');
      return null;
    } finally {
      artImage?.dispose();
    }
  }

  /// Generates a share card for an album in the same `1080x1920` visual style:
  /// - Blurred high-res cover background + dark vignette
  /// - Dark obsidian card with hero HD square album artwork
  /// - `ALBUM` eyebrow, album title, artist name, track count & total duration
  /// - OpenTune branding
  static Future<File?> generateAlbum({
    required String albumName,
    required String artistName,
    required int trackCount,
    required Duration totalDuration,
    String? albumArtPath,
    String? representativeTrackFilePath,
    String? representativeTrackBookmarkData,
    Color primaryColor = AppColors.primary,
    Directory? outputDirOverride,
  }) async {
    ui.Image? artImage;
    try {
      final resolvedArt = await _resolveArtPath(
        albumArtPath: albumArtPath,
        trackFilePath: representativeTrackFilePath,
        bookmarkData: representativeTrackBookmarkData,
      );
      if (resolvedArt != null) {
        artImage = await _loadImage(resolvedArt, targetSize: 1080);
      }

      final cleanAlbum = albumName.trim().isNotEmpty
          ? albumName.trim()
          : AlbumGroup.unknownAlbumName;
      final cleanArtist = artistName.trim().isNotEmpty
          ? artistName.trim()
          : 'Unknown Artist';
      final durationLabel = AlbumGroup.formatTotalDuration(totalDuration);
      final metaLine =
          '$trackCount track${trackCount != 1 ? "s" : ""}${durationLabel.isNotEmpty ? " \u00b7 $durationLabel" : ""}';

      final eyebrowParagraph = _buildParagraph(
        'ALBUM',
        fontSize: 20,
        fontWeight: FontWeight.w700,
        color: Color.lerp(primaryColor, Colors.white, 0.14)!,
        maxWidth: _contentWidth,
        maxLines: 1,
        letterSpacing: 3.4,
      );
      final titleParagraph = _buildParagraph(
        cleanAlbum,
        fontSize: 50,
        fontWeight: FontWeight.w700,
        color: const Color(0xFFF8FAFC),
        maxWidth: _contentWidth,
        maxLines: 2,
      );
      final artistParagraph = _buildParagraph(
        cleanArtist,
        fontSize: 30,
        fontWeight: FontWeight.w500,
        color: const Color(0xFFCBD5E1),
        maxWidth: _contentWidth,
        maxLines: 1,
      );
      final metaParagraph = _buildParagraph(
        metaLine,
        fontSize: 24,
        fontWeight: FontWeight.w400,
        color: const Color(0xFF64748B),
        maxWidth: _contentWidth,
        maxLines: 1,
      );

      try {
        const brandingHeight = 42.0;

        var innerHeight = _cardPadTop + _coverSize + 38.0;
        innerHeight += eyebrowParagraph.height + 10.0;
        innerHeight += titleParagraph.height + 10.0;
        innerHeight += artistParagraph.height + 10.0;
        innerHeight += metaParagraph.height;
        innerHeight += 36.0 + 1.0 + 28.0 + brandingHeight + _cardPadBottom;

        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder, const Rect.fromLTWH(0, 0, _width, _height));

        _drawBackground(canvas, artImage, primaryColor);

        final cardX = (_width - _cardWidth) / 2;
        final cardY = (_height - innerHeight) / 2;
        _drawCardShell(canvas, Rect.fromLTWH(cardX, cardY, _cardWidth, innerHeight));

        final contentX = cardX + _cardPadX;
        var cursorY = cardY + _cardPadTop;

        _drawCoverArt(
          canvas,
          Rect.fromLTWH(contentX, cursorY, _coverSize, _coverSize),
          artImage,
          primaryColor,
        );
        cursorY += _coverSize + 38.0;

        canvas.drawParagraph(eyebrowParagraph, Offset(contentX, cursorY));
        cursorY += eyebrowParagraph.height + 10.0;

        canvas.drawParagraph(titleParagraph, Offset(contentX, cursorY));
        cursorY += titleParagraph.height + 10.0;

        canvas.drawParagraph(artistParagraph, Offset(contentX, cursorY));
        cursorY += artistParagraph.height + 10.0;

        canvas.drawParagraph(metaParagraph, Offset(contentX, cursorY));
        cursorY += metaParagraph.height;

        cursorY += 36.0;
        _drawDivider(canvas, contentX, cursorY, _contentWidth);
        cursorY += 1.0 + 28.0;

        await _drawBranding(canvas, cardX, cursorY, _cardWidth, primaryColor);

        return await _exportPicture(
          recorder,
          prefix: 'opentune_album_share',
          outputDirOverride: outputDirOverride,
        );
      } finally {
        eyebrowParagraph.dispose();
        titleParagraph.dispose();
        artistParagraph.dispose();
        metaParagraph.dispose();
      }
    } catch (e) {
      debugPrint('Error generating album share image: $e');
      return null;
    } finally {
      artImage?.dispose();
    }
  }

  static Future<String?> _resolveArtPath({
    String? albumArtPath,
    String? trackFilePath,
    String? bookmarkData,
  }) async {
    if (trackFilePath != null && trackFilePath.isNotEmpty) {
      final hd = await AlbumArtCache.resolveHighResCover(
        trackFilePath: trackFilePath,
        bookmarkData: bookmarkData,
      );
      if (hd != null && await File(hd).exists()) {
        return hd;
      }
    }
    if (albumArtPath != null &&
        albumArtPath.isNotEmpty &&
        await File(albumArtPath).exists()) {
      return albumArtPath;
    }
    return null;
  }

  static Future<ui.Image?> _loadImage(
    String filePath, {
    int? targetSize,
  }) async {
    ui.Codec? codec;
    try {
      final bytes = await File(filePath).readAsBytes();
      if (bytes.isEmpty) return null;
      codec = await ui.instantiateImageCodec(
        bytes,
        targetWidth: targetSize,
      );
      final frame = await codec.getNextFrame();
      return frame.image;
    } catch (_) {
      return null;
    } finally {
      codec?.dispose();
    }
  }

  static Future<File?> _exportPicture(
    ui.PictureRecorder recorder, {
    required String prefix,
    Directory? outputDirOverride,
  }) async {
    final picture = recorder.endRecording();
    ui.Image? image;
    try {
      image = await picture.toImage(_width.toInt(), _height.toInt());
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      if (byteData == null) return null;

      final dir = outputDirOverride ?? await getTemporaryDirectory();
      if (!await dir.exists()) {
        await dir.create(recursive: true);
      }
      final file = File(
        '${dir.path}/${prefix}_${DateTime.now().millisecondsSinceEpoch}.png',
      );
      await file.writeAsBytes(byteData.buffer.asUint8List());
      return file;
    } finally {
      image?.dispose();
      picture.dispose();
    }
  }

  static Rect _coverFitRect(ui.Image image, double dstWidth, double dstHeight) {
    final srcW = image.width.toDouble();
    final srcH = image.height.toDouble();
    final srcAspect = srcW / srcH;
    final dstAspect = dstWidth / dstHeight;
    if (srcAspect > dstAspect) {
      final cropWidth = srcH * dstAspect;
      return Rect.fromLTWH((srcW - cropWidth) / 2, 0, cropWidth, srcH);
    }
    final cropHeight = srcW / dstAspect;
    return Rect.fromLTWH(0, (srcH - cropHeight) / 2, srcW, cropHeight);
  }

  static void _drawBackground(
    Canvas canvas,
    ui.Image? artImage,
    Color primaryColor,
  ) {
    const dstRect = Rect.fromLTWH(0, 0, _width, _height);

    if (artImage != null) {
      final coverRect = _coverFitRect(artImage, _width, _height);

      // Slight overscan before blur so edge clamping stays rich and uniform.
      final overscan = dstRect.inflate(40);
      canvas.saveLayer(dstRect, Paint());
      canvas.drawImageRect(
        artImage,
        coverRect,
        overscan,
        Paint()
          ..filterQuality = FilterQuality.medium
          ..imageFilter = ui.ImageFilter.blur(
            sigmaX: 52,
            sigmaY: 52,
            tileMode: ui.TileMode.clamp,
          ),
      );
      canvas.restore();

      // Radial dark scrim keeps the blurred backdrop rich while giving the
      // center card strong contrast.
      final scrimPaint = Paint()
        ..shader = const RadialGradient(
          center: Alignment(0, -0.05),
          radius: 0.95,
          colors: [
            Color(0x6B0A0E17),
            Color(0xB8070A11),
          ],
        ).createShader(dstRect);
      canvas.drawRect(dstRect, scrimPaint);
    } else {
      final gradientPaint = Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xFF141A29),
            Color(0xFF0A0E17),
            Color(0xFF0D1524),
            Color(0xFF070A11),
          ],
          stops: [0.0, 0.35, 0.72, 1.0],
        ).createShader(dstRect);
      canvas.drawRect(dstRect, gradientPaint);

      final glowPaint = Paint()
        ..shader = RadialGradient(
          center: const Alignment(0, -0.08),
          radius: 0.82,
          colors: [
            primaryColor.withValues(alpha: 0.22),
            Colors.transparent,
          ],
        ).createShader(dstRect);
      canvas.drawRect(dstRect, glowPaint);
    }
  }

  static void _drawCardShell(Canvas canvas, Rect rect) {
    final cardRRect = RRect.fromRectAndRadius(
      rect,
      const Radius.circular(_cardRadius),
    );

    // Soft ambient drop shadow
    canvas.drawRRect(
      cardRRect.shift(const Offset(0, 24)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.52)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 36),
    );

    // Obsidian card body
    canvas.drawRRect(
      cardRRect,
      Paint()..color = const Color(0xFF0B0D13).withValues(alpha: 0.92),
    );

    // Hairline highlight border
    canvas.drawRRect(
      cardRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.white.withValues(alpha: 0.10),
    );
  }

  static void _drawCoverArt(
    Canvas canvas,
    Rect rect,
    ui.Image? artImage,
    Color primaryColor,
  ) {
    final coverRRect = RRect.fromRectAndRadius(
      rect,
      const Radius.circular(_coverRadius),
    );

    // Drop shadow under cover
    canvas.drawRRect(
      coverRRect.shift(const Offset(0, 18)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.48)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 26),
    );

    canvas.save();
    canvas.clipRRect(coverRRect);

    if (artImage != null) {
      final srcRect = _coverFitRect(artImage, rect.width, rect.height);
      canvas.drawImageRect(
        artImage,
        srcRect,
        rect,
        Paint()..filterQuality = FilterQuality.high,
      );
    } else {
      // Stylized dark vinyl placeholder when a track/album has no embedded cover.
      canvas.drawRect(
        rect,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.alphaBlend(
                primaryColor.withValues(alpha: 0.24),
                const Color(0xFF141B29),
              ),
              const Color(0xFF0D1119),
            ],
          ).createShader(rect),
      );

      final center = rect.center;
      final outerRadius = rect.width * 0.30;
      canvas.drawCircle(
        center,
        outerRadius,
        Paint()..color = const Color(0xFF0A0D14).withValues(alpha: 0.85),
      );
      for (final factor in const [0.30, 0.23, 0.16]) {
        canvas.drawCircle(
          center,
          rect.width * factor,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.5
            ..color = Colors.white.withValues(alpha: 0.14),
        );
      }
      canvas.drawCircle(
        center,
        rect.width * 0.095,
        Paint()..color = primaryColor.withValues(alpha: 0.85),
      );
      canvas.drawCircle(
        center,
        rect.width * 0.025,
        Paint()..color = const Color(0xFF0B0D13),
      );
    }
    canvas.restore();

    // Subtle hairline border around the cover
    canvas.drawRRect(
      coverRRect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..color = Colors.white.withValues(alpha: 0.14),
    );
  }

  static void _drawWaveform(
    Canvas canvas,
    List<double>? waveformData,
    Rect area, {
    required Color primaryColor,
    required double progress,
  }) {
    const targetBars = 44;
    final List<double> bars;

    if (waveformData != null && waveformData.isNotEmpty) {
      bars = List.generate(targetBars, (i) {
        final startIdx = (i * waveformData.length / targetBars).floor();
        final endIdx = ((i + 1) * waveformData.length / targetBars)
            .ceil()
            .clamp(0, waveformData.length);
        double sum = 0;
        int count = 0;
        for (int j = startIdx; j < endIdx; j++) {
          sum += waveformData[j];
          count++;
        }
        return count > 0 ? (sum / count).clamp(0.0, 1.0) : 0.0;
      });
    } else {
      final random = math.Random(42);
      bars = List.generate(targetBars, (i) {
        final norm = i / targetBars;
        final envelope = math.sin(norm * math.pi) * 0.7 + 0.3;
        return (random.nextDouble() * 0.5 + 0.2) * envelope;
      });
    }

    final midY = area.top + area.height / 2;
    final maxBarHeight = area.height * 0.44;
    final slotWidth = area.width / targetBars;
    final barGap = slotWidth * 0.30;
    final barWidth = math.max(slotWidth - barGap, 3.0);
    final showProgressSplit = progress > 0.01 && progress < 0.995;

    final primaryLight = Color.lerp(primaryColor, Colors.white, 0.30)!;
    final playedPaint = Paint()
      ..shader = ui.Gradient.linear(
        Offset(area.left, area.top),
        Offset(area.left, area.bottom),
        [
          primaryLight.withValues(alpha: 0.95),
          primaryColor.withValues(alpha: 0.92),
          primaryLight.withValues(alpha: 0.95),
        ],
        const [0.0, 0.5, 1.0],
      );
    final unplayedPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.22);

    for (int i = 0; i < bars.length; i++) {
      final x = area.left + i * slotWidth + barGap / 2;
      final amplitude = bars[i].clamp(0.08, 1.0);
      final halfHeight = math.max(amplitude * maxBarHeight, 4.0);
      final barProgress = (i + 0.5) / bars.length;
      final isPlayed = !showProgressSplit || barProgress <= progress;

      final barRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, midY - halfHeight, barWidth, halfHeight * 2),
        Radius.circular(barWidth / 2),
      );
      canvas.drawRRect(barRect, isPlayed ? playedPaint : unplayedPaint);
    }

    if (showProgressSplit) {
      final cursorX = area.left + progress * area.width;
      canvas.drawLine(
        Offset(cursorX, area.top + 2),
        Offset(cursorX, area.bottom - 2),
        Paint()
          ..color = primaryColor.withValues(alpha: 0.45)
          ..strokeWidth = 8.0
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(cursorX, midY),
            width: 3.5,
            height: area.height - 4,
          ),
          const Radius.circular(2),
        ),
        Paint()..color = Colors.white,
      );
    }
  }

  static void _drawDivider(Canvas canvas, double x, double y, double width) {
    canvas.drawLine(
      Offset(x, y),
      Offset(x + width, y),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.09)
        ..strokeWidth = 1.0,
    );
  }

  static Future<void> _drawBranding(
    Canvas canvas,
    double cardX,
    double y,
    double cardWidth,
    Color primaryColor,
  ) async {
    const iconSize = 42.0;

    final brandParagraph = _buildParagraph(
      'OpenTune',
      fontSize: 34,
      fontWeight: FontWeight.w600,
      color: const Color(0xFFE2E8F0),
      maxWidth: 300,
      maxLines: 1,
    );
    try {
      final textWidth = brandParagraph.maxIntrinsicWidth;
      final totalWidth = iconSize + 14 + textWidth;
      final iconX = cardX + (cardWidth - totalWidth) / 2;

      ui.Codec? codec;
      ui.Image? iconImage;
      try {
        final byteData = await rootBundle.load('assets/icons/app_icon.png');
        final bytes = byteData.buffer.asUint8List();
        codec = await ui.instantiateImageCodec(
          bytes,
          targetWidth: (iconSize * 3).toInt(),
          targetHeight: (iconSize * 3).toInt(),
        );
        final frame = await codec.getNextFrame();
        iconImage = frame.image;

        final iconRect = Rect.fromLTWH(iconX, y, iconSize, iconSize);
        canvas.save();
        canvas.clipRRect(
          RRect.fromRectAndRadius(iconRect, const Radius.circular(9)),
        );
        canvas.drawImageRect(
          iconImage,
          Rect.fromLTWH(
            0,
            0,
            iconImage.width.toDouble(),
            iconImage.height.toDouble(),
          ),
          iconRect,
          Paint()..filterQuality = FilterQuality.high,
        );
        canvas.restore();
      } catch (_) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(iconX, y, iconSize, iconSize),
            const Radius.circular(9),
          ),
          Paint()..color = primaryColor,
        );
      } finally {
        iconImage?.dispose();
        codec?.dispose();
      }

      final textY = y + (iconSize - brandParagraph.height) / 2;
      canvas.drawParagraph(brandParagraph, Offset(iconX + iconSize + 14, textY));
    } finally {
      brandParagraph.dispose();
    }
  }

  static String? _normalizeOptionalLabel(
    String? value, {
    String? ignoreValue,
  }) {
    if (value == null) return null;
    final trimmed = value.trim();
    if (trimmed.isEmpty) return null;
    if (ignoreValue != null &&
        trimmed.toLowerCase() == ignoreValue.toLowerCase()) {
      return null;
    }
    return trimmed;
  }

  static String _formatDuration(Duration d) {
    final totalSeconds = d.inSeconds.clamp(0, 359999);
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    if (hours > 0) {
      return '$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
    }
    return '${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
  }

  static ui.Paragraph _buildParagraph(
    String text, {
    required double fontSize,
    required FontWeight fontWeight,
    required Color color,
    required double maxWidth,
    int maxLines = 1,
    TextAlign textAlign = TextAlign.left,
    double? letterSpacing,
    bool tabularFigures = false,
  }) {
    final style = ui.TextStyle(
      color: color,
      fontSize: fontSize,
      fontWeight: fontWeight,
      fontFamily: 'sans-serif',
      letterSpacing: letterSpacing,
      fontFeatures: tabularFigures ? const [FontFeature.tabularFigures()] : null,
    );

    final paragraphStyle = ui.ParagraphStyle(
      textAlign: textAlign,
      maxLines: maxLines,
      ellipsis: '…',
    );

    final builder = ui.ParagraphBuilder(paragraphStyle)
      ..pushStyle(style)
      ..addText(text);

    final paragraph = builder.build();
    paragraph.layout(ui.ParagraphConstraints(width: maxWidth));
    return paragraph;
  }
}
