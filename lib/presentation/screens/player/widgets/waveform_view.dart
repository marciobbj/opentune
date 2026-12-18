import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/album_art_cache.dart';
import '../../../../domain/entities/section.dart';
import '../../../../domain/entities/waveform_style.dart';
import 'waveform_bars.dart';

// ── Drag state for section handle dragging ──
class _SectionDragState {
  final Section section;
  final bool isDragStart; // true = dragging start handle, false = end handle
  Duration currentTime;

  _SectionDragState({
    required this.section,
    required this.isDragStart,
    required this.currentTime,
  });
}

// ── Drag state for loop handle dragging ──
class _LoopDragState {
  final bool isDragStart; // true = dragging A handle, false = B handle
  final Duration originalStart;
  final Duration originalEnd;
  Duration currentTime;

  _LoopDragState({
    required this.isDragStart,
    required this.originalStart,
    required this.originalEnd,
    required this.currentTime,
  });
}

class WaveformPainter extends CustomPainter {
  final List<double> waveformData;
  final double progress;
  final Duration duration;
  final List<Section> sections;
  final Duration? loopStart;
  final Duration? loopEnd;
  final bool loopEnabled;
  final double zoomLevel;
  final double scrollOffset;
  final Color primaryColor;
  final Color mutedColor;
  final Color inactiveColor;
  final WaveformStyle style;
  final bool hasAlbumArt;
  final bool isDark;
  // Drag overlay state
  final int? draggingSectionId;
  final Duration? dragStartOverride;
  final Duration? dragEndOverride;
  final Duration? loopDragStartOverride;
  final Duration? loopDragEndOverride;

  WaveformPainter({
    required this.waveformData,
    required this.progress,
    required this.duration,
    required this.sections,
    required this.primaryColor,
    required this.mutedColor,
    required this.inactiveColor,
    this.style = WaveformStyle.classic,
    this.hasAlbumArt = false,
    this.isDark = true,
    this.loopStart,
    this.loopEnd,
    this.loopEnabled = false,
    this.zoomLevel = 1.0,
    this.scrollOffset = 0.0,
    this.draggingSectionId,
    this.dragStartOverride,
    this.dragEndOverride,
    this.loopDragStartOverride,
    this.loopDragEndOverride,
  });

  double _axisY(Size size) {
    return switch (style) {
      WaveformStyle.classic => size.height * 0.5,
      WaveformStyle.reflection => size.height * 0.61,
      WaveformStyle.dualLayer => size.height * 0.52,
      WaveformStyle.ribbon => size.height * 0.52,
      WaveformStyle.bottom => size.height * 0.80,
    };
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (waveformData.isEmpty) return;

    final midY = size.height / 2;

    // Draw section backgrounds
    _drawSections(canvas, size);

    // Draw loop region
    if (loopStart != null && loopEnd != null && duration > Duration.zero) {
      _drawLoopRegion(canvas, size);
    }

    // Draw waveform
    _drawWaveform(canvas, size, midY);

    // Draw cursor
    _drawCursor(canvas, size);
  }

  /// Resolve effective start/end for a section, applying drag override
  Duration _effectiveStart(Section section) {
    if (section.id == draggingSectionId && dragStartOverride != null) {
      return dragStartOverride!;
    }
    return section.startTime;
  }

  Duration _effectiveEnd(Section section) {
    if (section.id == draggingSectionId && dragEndOverride != null) {
      return dragEndOverride!;
    }
    return section.endTime;
  }

  Duration? get _effectiveLoopStart => loopDragStartOverride ?? loopStart;

  Duration? get _effectiveLoopEnd => loopDragEndOverride ?? loopEnd;

  double _timeToX(Duration time, double width) {
    return (time.inMilliseconds / duration.inMilliseconds) * width;
  }

  void _drawSections(Canvas canvas, Size size) {
    if (duration <= Duration.zero) return;

    for (final section in sections) {
      final startX = _timeToX(_effectiveStart(section), size.width);
      final endX = _timeToX(_effectiveEnd(section), size.width);
      final isDragging = section.id == draggingSectionId;

      // Background fill
      final paint = Paint()
        ..color = section.color.withValues(alpha: isDragging ? 0.14 : 0.08)
        ..style = PaintingStyle.fill;

      canvas.drawRect(Rect.fromLTRB(startX, 0, endX, size.height), paint);

      // Start boundary line
      final startBorderPaint = Paint()
        ..color = section.color.withValues(alpha: isDragging ? 0.8 : 0.4)
        ..strokeWidth = isDragging ? 2.5 : 1.5
        ..style = PaintingStyle.stroke;
      canvas.drawLine(
        Offset(startX, 0),
        Offset(startX, size.height),
        startBorderPaint,
      );

      // End boundary line
      final endBorderPaint = Paint()
        ..color = section.color.withValues(alpha: isDragging ? 0.8 : 0.4)
        ..strokeWidth = isDragging ? 2.5 : 1.5
        ..style = PaintingStyle.stroke;
      canvas.drawLine(
        Offset(endX, 0),
        Offset(endX, size.height),
        endBorderPaint,
      );

      // Draw drag handles on both boundaries
      _drawHandle(canvas, startX, _axisY(size), section.color, isDragging);
      _drawHandle(canvas, endX, _axisY(size), section.color, isDragging);

      // Section label chip at top
      _drawSectionLabel(canvas, startX, endX, section, size.width);
    }
  }

  void _drawHandle(
    Canvas canvas,
    double x,
    double centerY,
    Color color,
    bool active,
  ) {
    final handleWidth = active ? 10.0 : 7.0;
    final handleHeight = 28.0;

    // Handle background pill
    final bgRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(x, centerY),
        width: handleWidth,
        height: handleHeight,
      ),
      Radius.circular(handleWidth / 2),
    );

    final bgPaint = Paint()
      ..color = color.withValues(alpha: active ? 0.6 : 0.25)
      ..style = PaintingStyle.fill;
    canvas.drawRRect(bgRect, bgPaint);

    if (active) {
      // Glow when dragging
      final glowPaint = Paint()
        ..color = color.withValues(alpha: 0.3)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6.0);
      canvas.drawRRect(bgRect, glowPaint);
    }

    // Grip lines (3 small horizontal lines)
    final gripPaint = Paint()
      ..color = Colors.white.withValues(alpha: active ? 0.9 : 0.6)
      ..strokeWidth = 1.0
      ..strokeCap = StrokeCap.round;

    for (int i = -1; i <= 1; i++) {
      final gy = centerY + i * 4.0;
      canvas.drawLine(Offset(x - 2.0, gy), Offset(x + 2.0, gy), gripPaint);
    }
  }

  void _drawSectionLabel(
    Canvas canvas,
    double startX,
    double endX,
    Section section,
    double totalWidth,
  ) {
    final centerX = (startX + endX) / 2;
    final label = section.label;

    final sectionWidth = endX - startX;
    final maxChipWidth = sectionWidth - 4;
    final chipHeight = 18.0;
    final chipY = 6.0;

    if (maxChipWidth <= 8) return;

    final textPainter = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: section.color,
          fontSize: 10,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
        ),
      ),
      textDirection: TextDirection.ltr,
    );

    try {
      textPainter.layout();

      // Relayout with ellipsis if text is wider than the section allows
      final constrainedTextWidth = maxChipWidth - 12;
      if (textPainter.width > constrainedTextWidth) {
        final ellipsizedPainter = TextPainter(
          text: TextSpan(
            text: label,
            style: TextStyle(
              color: section.color,
              fontSize: 10,
              fontWeight: FontWeight.w600,
              letterSpacing: 0.3,
            ),
          ),
          textDirection: TextDirection.ltr,
          ellipsis: '…',
          maxLines: 1,
        );
        try {
          ellipsizedPainter.layout(maxWidth: constrainedTextWidth);

          final chipWidth = ellipsizedPainter.width + 12;

          final chipRect = RRect.fromRectAndRadius(
            Rect.fromLTWH(startX + 2, chipY, chipWidth, chipHeight),
            const Radius.circular(5),
          );

          final chipBg = Paint()
            ..color = hasAlbumArt
                ? Color.alphaBlend(
                    section.color.withValues(alpha: 0.24),
                    const Color(0xA60A0E17),
                  )
                : section.color.withValues(alpha: 0.2)
            ..style = PaintingStyle.fill;
          canvas.drawRRect(chipRect, chipBg);

          final chipBorder = Paint()
            ..color = section.color.withValues(alpha: 0.5)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.5;
          canvas.drawRRect(chipRect, chipBorder);

          ellipsizedPainter.paint(
            canvas,
            Offset(
              startX + 2 + 6,
              chipY + (chipHeight - ellipsizedPainter.height) / 2,
            ),
          );
        } finally {
          ellipsizedPainter.dispose();
        }
        return;
      }

      final chipWidth = textPainter.width + 12;

      // Clamp so the chip doesn't overflow the section or the waveform
      final clampedCenterX = centerX.clamp(
        startX + chipWidth / 2,
        endX - chipWidth / 2,
      );

      final chipRect = RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(clampedCenterX, chipY + chipHeight / 2),
          width: chipWidth,
          height: chipHeight,
        ),
        const Radius.circular(5),
      );

      // Chip background
      final chipBg = Paint()
        ..color = hasAlbumArt
            ? Color.alphaBlend(
                section.color.withValues(alpha: 0.24),
                const Color(0xA60A0E17),
              )
            : section.color.withValues(alpha: 0.2)
        ..style = PaintingStyle.fill;
      canvas.drawRRect(chipRect, chipBg);

      // Chip border
      final chipBorder = Paint()
        ..color = section.color.withValues(alpha: 0.5)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.5;
      canvas.drawRRect(chipRect, chipBorder);

      // Text
      textPainter.paint(
        canvas,
        Offset(
          clampedCenterX - textPainter.width / 2,
          chipY + (chipHeight - textPainter.height) / 2,
        ),
      );
    } finally {
      textPainter.dispose();
    }
  }

  void _drawLoopRegion(Canvas canvas, Size size) {
    final effectiveStart = _effectiveLoopStart!;
    final effectiveEnd = _effectiveLoopEnd!;
    final startX =
        (effectiveStart.inMilliseconds / duration.inMilliseconds) * size.width;
    final endX =
        (effectiveEnd.inMilliseconds / duration.inMilliseconds) * size.width;
    final isDragging =
        loopDragStartOverride != null || loopDragEndOverride != null;
    final loopColor = loopEnabled ? primaryColor : mutedColor;

    // Loop region background
    final bgPaint = Paint()
      ..color = loopEnabled
          ? primaryColor.withValues(alpha: isDragging ? 0.14 : 0.08)
          : mutedColor.withValues(alpha: 0.05)
      ..style = PaintingStyle.fill;

    canvas.drawRect(Rect.fromLTRB(startX, 0, endX, size.height), bgPaint);

    // Loop boundary lines
    final linePaint = Paint()
      ..color = loopColor
      ..strokeWidth = isDragging ? 2.5 : 2.0
      ..style = PaintingStyle.stroke;

    canvas.drawLine(Offset(startX, 0), Offset(startX, size.height), linePaint);
    canvas.drawLine(Offset(endX, 0), Offset(endX, size.height), linePaint);

    // Draw drag handles on both boundaries, matching section handles.
    _drawHandle(
      canvas,
      startX,
      _axisY(size),
      loopColor,
      loopDragStartOverride != null,
    );
    _drawHandle(
      canvas,
      endX,
      _axisY(size),
      loopColor,
      loopDragEndOverride != null,
    );

    // Draw A/B labels
    _drawMarkerLabel(canvas, startX, 'A', loopColor);
    _drawMarkerLabel(canvas, endX, 'B', loopColor);
  }

  void _drawMarkerLabel(Canvas canvas, double x, String label, Color color) {
    final textPainter = TextPainter(
      text: TextSpan(
        text: label,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w700,
        ),
      ),
      textDirection: TextDirection.ltr,
    );
    try {
      textPainter.layout();

      final bgRect = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(x, 14), width: 20, height: 18),
        const Radius.circular(4),
      );

      final bgPaint = Paint()
        ..color = hasAlbumArt
            ? Color.alphaBlend(
                color.withValues(alpha: 0.24),
                const Color(0xA60A0E17),
              )
            : color.withValues(alpha: 0.2)
        ..style = PaintingStyle.fill;

      canvas.drawRRect(bgRect, bgPaint);
      textPainter.paint(
        canvas,
        Offset(x - textPainter.width / 2, 14 - textPainter.height / 2),
      );
    } finally {
      textPainter.dispose();
    }
  }

  bool get _isLightSurface => !hasAlbumArt && !isDark;

  /// Base ink used for the unplayed waveform and axis line. Falls back to
  /// dark slate when rendering on a plain light surface with a pale
  /// [inactiveColor] (e.g. `#E2E8F0` over `#F1F5F9`) so the wave stays legible.
  Color get unplayedBaseColor {
    if (!_isLightSurface) return Colors.white;
    return inactiveColor.computeLuminance() > 0.35
        ? const Color(0xFF334155)
        : inactiveColor;
  }

  /// Lightens [primaryColor] on dark/album-art surfaces and slightly deepens it
  /// on plain light surfaces so played strokes and highlights keep contrast.
  Color _accentHighlight(double amount) => _isLightSurface
      ? Color.lerp(primaryColor, Colors.black, amount * 0.45)!
      : Color.lerp(primaryColor, Colors.white, amount)!;

  Color _unplayedColor({required double overArtAlpha, required double plainAlpha}) {
    if (hasAlbumArt || isDark) {
      return Colors.white.withValues(
        alpha: hasAlbumArt ? overArtAlpha : plainAlpha,
      );
    }
    return unplayedBaseColor.withValues(
      alpha: math.min(0.85, plainAlpha + 0.08),
    );
  }

  void _drawWaveform(Canvas canvas, Size size, double midY) {
    switch (style) {
      case WaveformStyle.classic:
        _drawClassicWaveform(canvas, size, midY);
      case WaveformStyle.reflection:
        _drawReflectionWaveform(
          canvas,
          size,
          slotWidthTarget: 5.5,
          gap: 2.0,
          axisY: _axisY(size),
          maxUp: size.height * 0.40,
          maxDown: size.height * 0.21,
          drawAxisLine: true,
        );
      case WaveformStyle.dualLayer:
        _drawDualLayerWaveform(canvas, size, _axisY(size));
      case WaveformStyle.ribbon:
        _drawRibbonWaveform(canvas, size, _axisY(size));
      case WaveformStyle.bottom:
        _drawReflectionWaveform(
          canvas,
          size,
          slotWidthTarget: 5.2,
          gap: 1.9,
          axisY: _axisY(size),
          maxUp: size.height * 0.25,
          maxDown: size.height * 0.10,
          drawAxisLine: false,
        );
    }
  }

  void _drawClassicWaveform(Canvas canvas, Size size, double midY) {
    final count = barCountFor(size.width, waveformData.length);
    final bars = resampleWaveform(waveformData, count);
    if (bars.isEmpty) return;

    final slotWidth = size.width / bars.length;
    final barWidth = math.max(slotWidth - 0.8, 1.0);
    final maxBarHeight = size.height * 0.41;
    final paint = Paint()..style = PaintingStyle.fill;
    final startPlayed = Color.alphaBlend(
      Colors.black.withValues(alpha: 0.3),
      primaryColor,
    );
    final unplayed = _unplayedColor(overArtAlpha: 0.34, plainAlpha: 0.25);

    for (int i = 0; i < bars.length; i++) {
      final x = (i + 0.5) * slotWidth;
      final barProgress = (i + 0.5) / bars.length;
      final amplitude = bars[i].clamp(0.0, 1.0);
      final barHeight = math.max(amplitude * maxBarHeight, 1.5);

      if (barProgress <= progress) {
        final t = barProgress / math.max(progress, 0.001);
        paint.color = Color.lerp(startPlayed, primaryColor, t)!;
      } else {
        paint.color = unplayed;
      }

      drawWaveformBar(
        canvas,
        centerX: x,
        midY: midY,
        halfHeight: barHeight,
        width: barWidth,
        paint: paint,
      );
    }
  }

  void _drawReflectionWaveform(
    Canvas canvas,
    Size size, {
    required double slotWidthTarget,
    required double gap,
    required double axisY,
    required double maxUp,
    required double maxDown,
    required bool drawAxisLine,
  }) {
    final count = barCountFor(
      size.width,
      waveformData.length,
      slotWidth: slotWidthTarget,
    );
    final bars = resampleWaveform(waveformData, count);
    if (bars.isEmpty) return;

    final slotWidth = size.width / bars.length;
    final barWidth = math.max(slotWidth - gap, 1.5);
    final primaryLight = _accentHighlight(0.32);
    // Reuse a single vertical gradient shader across all played bars so Skia
    // can batch draw calls instead of allocating hundreds of SkShaders/frame.
    final playedPaint = Paint()
      ..style = PaintingStyle.fill
      ..shader = ui.Gradient.linear(
        Offset(0, axisY - maxUp),
        Offset(0, axisY - 0.6),
        [
          primaryLight.withValues(alpha: 0.94),
          primaryColor.withValues(alpha: 0.88),
        ],
      );
    final solidPaint = Paint()..style = PaintingStyle.fill;
    final unplayedTop = _unplayedColor(overArtAlpha: 0.42, plainAlpha: 0.28);
    final unplayedBottom = _unplayedColor(overArtAlpha: 0.17, plainAlpha: 0.12);
    final playedBottom = primaryColor.withValues(alpha: 0.34);

    for (int i = 0; i < bars.length; i++) {
      final x = (i + 0.5) * slotWidth;
      final barProgress = (i + 0.5) / bars.length;
      final amp = math.pow(bars[i].clamp(0.0, 1.0), 1.45).toDouble();
      final up = math.max(amp * maxUp, 2.0);
      final down = math.max(amp * maxDown, 1.4);
      final played = barProgress <= progress;

      final topRect = Rect.fromLTRB(
        x - barWidth / 2,
        axisY - up,
        x + barWidth / 2,
        axisY - 0.6,
      );
      final topRadius = math.min(barWidth / 2, topRect.height / 2);

      if (played) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(topRect, Radius.circular(topRadius)),
          playedPaint,
        );
      } else {
        solidPaint.color = unplayedTop;
        canvas.drawRRect(
          RRect.fromRectAndRadius(topRect, Radius.circular(topRadius)),
          solidPaint,
        );
      }

      final botRect = Rect.fromLTRB(
        x - barWidth / 2,
        axisY + 1.4,
        x + barWidth / 2,
        axisY + 1.4 + down,
      );
      final botRadius = math.min(barWidth / 2, botRect.height / 2);
      solidPaint.color = played ? playedBottom : unplayedBottom;
      canvas.drawRRect(
        RRect.fromRectAndRadius(botRect, Radius.circular(botRadius)),
        solidPaint,
      );
    }

    if (drawAxisLine) {
      final axisPaint = Paint()
        ..color = unplayedBaseColor.withValues(
          alpha: _isLightSurface ? 0.20 : 0.12,
        )
        ..strokeWidth = 0.8;
      canvas.drawLine(Offset(0, axisY), Offset(size.width, axisY), axisPaint);
    }
  }

  void _drawDualLayerWaveform(Canvas canvas, Size size, double midY) {
    final count = barCountFor(size.width, waveformData.length, slotWidth: 4.5);
    final pairs = resampleWaveformDual(waveformData, count);
    if (pairs.isEmpty) return;

    final slotWidth = size.width / pairs.length;
    final barWidth = math.max(slotWidth - 1.6, 1.4);
    final maxH = size.height * 0.31;
    final primaryLight = _accentHighlight(0.28);
    final peakPlayed = primaryLight.withValues(alpha: 0.34);
    final peakUnplayed = _unplayedColor(overArtAlpha: 0.18, plainAlpha: 0.13);
    final rmsUnplayed = _unplayedColor(overArtAlpha: 0.44, plainAlpha: 0.30);
    final solidPaint = Paint()..style = PaintingStyle.fill;
    // Reuse a single vertical gradient shader across all played core bars.
    final corePaint = Paint()
      ..style = PaintingStyle.fill
      ..shader = ui.Gradient.linear(
        Offset(0, midY - maxH),
        Offset(0, midY + maxH),
        [
          primaryLight.withValues(alpha: 0.92),
          primaryColor.withValues(alpha: 0.98),
          primaryLight.withValues(alpha: 0.92),
        ],
        const [0.0, 0.5, 1.0],
      );

    for (int i = 0; i < pairs.length; i++) {
      final x = (i + 0.5) * slotWidth;
      final barProgress = (i + 0.5) / pairs.length;
      final played = barProgress <= progress;
      final ph = math.max(math.pow(pairs[i].peak, 1.25).toDouble() * maxH, 2.0);
      final rh = math.max(math.pow(pairs[i].rms, 1.25).toDouble() * maxH, 1.4);

      solidPaint.color = played ? peakPlayed : peakUnplayed;
      drawWaveformBar(
        canvas,
        centerX: x,
        midY: midY,
        halfHeight: ph,
        width: barWidth,
        paint: solidPaint,
      );

      if (played) {
        drawWaveformBar(
          canvas,
          centerX: x,
          midY: midY,
          halfHeight: rh,
          width: barWidth,
          paint: corePaint,
        );
      } else {
        solidPaint.color = rmsUnplayed;
        drawWaveformBar(
          canvas,
          centerX: x,
          midY: midY,
          halfHeight: rh,
          width: barWidth,
          paint: solidPaint,
        );
      }
    }
  }

  void _drawRibbonWaveform(Canvas canvas, Size size, double midY) {
    final targetCount = (size.width / 4.0).floor().clamp(24, 110);
    final raw = resampleWaveform(waveformData, targetCount);
    if (raw.length < 2) {
      _drawClassicWaveform(canvas, size, midY);
      return;
    }

    final maxH = size.height * 0.32;
    final topPts = <Offset>[];
    final botPts = <Offset>[];
    for (int i = 0; i < raw.length; i++) {
      final x = i * size.width / (raw.length - 1);
      final amp = math.pow(raw[i].clamp(0.0, 1.0), 1.35).toDouble();
      final dy = math.max(amp * maxH, 2.0);
      topPts.add(Offset(x, midY - dy));
      botPts.add(Offset(x, midY + dy));
    }

    Path buildSmoothPath(List<Offset> pts) {
      final path = Path()..moveTo(pts.first.dx, pts.first.dy);
      for (int i = 1; i < pts.length - 1; i++) {
        final mid = Offset(
          (pts[i].dx + pts[i + 1].dx) / 2,
          (pts[i].dy + pts[i + 1].dy) / 2,
        );
        path.quadraticBezierTo(pts[i].dx, pts[i].dy, mid.dx, mid.dy);
      }
      path.lineTo(pts.last.dx, pts.last.dy);
      return path;
    }

    final topPath = buildSmoothPath(topPts);
    final botPath = buildSmoothPath(botPts);
    final areaPath = Path()..addPath(topPath, Offset.zero);
    areaPath.lineTo(botPts.last.dx, botPts.last.dy);
    for (int i = botPts.length - 2; i >= 1; i--) {
      final mid = Offset(
        (botPts[i].dx + botPts[i - 1].dx) / 2,
        (botPts[i].dy + botPts[i - 1].dy) / 2,
      );
      areaPath.quadraticBezierTo(botPts[i].dx, botPts[i].dy, mid.dx, mid.dy);
    }
    areaPath.lineTo(botPts.first.dx, botPts.first.dy);
    areaPath.close();

    final primaryLight = _accentHighlight(0.30);
    final splitX = (progress.clamp(0.0, 1.0)) * size.width;

    void paintClipped(Rect clip, Shader fillShader, Color strokeColor) {
      if (clip.width <= 0) return;
      canvas.save();
      canvas.clipRect(clip);
      canvas.drawPath(
        areaPath,
        Paint()
          ..style = PaintingStyle.fill
          ..shader = fillShader,
      );
      final strokePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..strokeJoin = StrokeJoin.round
        ..color = strokeColor;
      canvas.drawPath(topPath, strokePaint);
      canvas.drawPath(botPath, strokePaint);
      canvas.restore();
    }

    final playedShader = ui.Gradient.linear(
      Offset(0, midY - maxH),
      Offset(0, midY + maxH),
      [
        primaryLight.withValues(alpha: 0.48),
        primaryColor.withValues(alpha: 0.14),
        primaryLight.withValues(alpha: 0.48),
      ],
      const [0.0, 0.5, 1.0],
    );

    final unplayedBase = unplayedBaseColor;
    final unplayedShader = ui.Gradient.linear(
      Offset(0, midY - maxH),
      Offset(0, midY + maxH),
      [
        unplayedBase.withValues(
          alpha: hasAlbumArt ? 0.24 : (_isLightSurface ? 0.22 : 0.18),
        ),
        unplayedBase.withValues(alpha: _isLightSurface ? 0.08 : 0.05),
        unplayedBase.withValues(
          alpha: hasAlbumArt ? 0.24 : (_isLightSurface ? 0.22 : 0.18),
        ),
      ],
      const [0.0, 0.5, 1.0],
    );

    paintClipped(
      Rect.fromLTRB(0, 0, splitX, size.height),
      playedShader,
      primaryLight.withValues(alpha: 0.95),
    );
    paintClipped(
      Rect.fromLTRB(splitX, 0, size.width, size.height),
      unplayedShader,
      unplayedBase.withValues(
        alpha: hasAlbumArt ? 0.46 : (_isLightSurface ? 0.45 : 0.34),
      ),
    );
  }

  void _drawCursor(Canvas canvas, Size size) {
    final cursorX = progress.clamp(0.0, 1.0) * size.width;
    final compact = style == WaveformStyle.bottom;
    final topY = compact ? size.height * 0.46 : 4.0;
    final bottomY = size.height - 4.0;
    final axisY = _axisY(size);
    final primaryLight = _accentHighlight(0.30);

    // Warm vertical gradient glow using layered strokes instead of MaskFilter.blur
    // so playhead updates never trigger an offscreen Gaussian blur pass.
    final outerGlowPaint = Paint()
      ..shader = ui.Gradient.linear(
        Offset(cursorX, topY),
        Offset(cursorX, bottomY),
        [
          primaryColor.withValues(alpha: 0.0),
          primaryColor.withValues(alpha: 0.14),
          primaryLight.withValues(alpha: 0.20),
          primaryColor.withValues(alpha: 0.14),
          primaryColor.withValues(alpha: 0.0),
        ],
        const [0.0, 0.25, 0.5, 0.75, 1.0],
      )
      ..strokeWidth = 9.0;
    canvas.drawLine(
      Offset(cursorX, topY),
      Offset(cursorX, bottomY),
      outerGlowPaint,
    );

    final innerGlowPaint = Paint()
      ..shader = ui.Gradient.linear(
        Offset(cursorX, topY),
        Offset(cursorX, bottomY),
        [
          primaryColor.withValues(alpha: 0.0),
          primaryColor.withValues(alpha: 0.30),
          primaryLight.withValues(alpha: 0.42),
          primaryColor.withValues(alpha: 0.30),
          primaryColor.withValues(alpha: 0.0),
        ],
        const [0.0, 0.25, 0.5, 0.75, 1.0],
      )
      ..strokeWidth = 4.0;
    canvas.drawLine(
      Offset(cursorX, topY),
      Offset(cursorX, bottomY),
      innerGlowPaint,
    );

    // Tapered main cursor line.
    final lineColor = (hasAlbumArt || isDark) ? Colors.white : const Color(0xFF0F172A);
    final cursorPaint = Paint()
      ..shader = ui.Gradient.linear(
        Offset(cursorX, topY),
        Offset(cursorX, bottomY),
        [
          lineColor.withValues(alpha: 0.0),
          lineColor.withValues(alpha: 0.86),
          lineColor,
          lineColor.withValues(alpha: 0.86),
          lineColor.withValues(alpha: 0.0),
        ],
        const [0.0, 0.18, 0.5, 0.82, 1.0],
      )
      ..strokeWidth = 1.6;

    canvas.drawLine(
      Offset(cursorX, topY),
      Offset(cursorX, bottomY),
      cursorPaint,
    );

    // Sleek center pill handle aligned to the waveform axis.
    final pillWidth = 3.6;
    final pillHeight = compact ? 14.0 : 18.0;
    final pillRect = RRect.fromRectAndRadius(
      Rect.fromCenter(
        center: Offset(cursorX, axisY),
        width: pillWidth,
        height: pillHeight,
      ),
      Radius.circular(pillWidth / 2),
    );
    canvas.drawRRect(pillRect, Paint()..color = lineColor);
  }

  @override
  bool shouldRepaint(covariant WaveformPainter old) {
    return old.progress != progress ||
        old.waveformData != waveformData ||
        old.sections != sections ||
        old.primaryColor != primaryColor ||
        old.mutedColor != mutedColor ||
        old.inactiveColor != inactiveColor ||
        old.style != style ||
        old.hasAlbumArt != hasAlbumArt ||
        old.isDark != isDark ||
        old.loopStart != loopStart ||
        old.loopEnd != loopEnd ||
        old.loopEnabled != loopEnabled ||
        old.draggingSectionId != draggingSectionId ||
        old.dragStartOverride != dragStartOverride ||
        old.dragEndOverride != dragEndOverride ||
        old.loopDragStartOverride != loopDragStartOverride ||
        old.loopDragEndOverride != loopDragEndOverride;
  }
}

class WaveformView extends StatefulWidget {
  final List<double> waveformData;
  final double progress;
  final Duration duration;
  final Duration position;
  final List<Section> sections;
  final Duration? loopStart;
  final Duration? loopEnd;
  final bool loopEnabled;
  final ValueChanged<double>? onSeek;
  final ValueChanged<Section>? onSectionUpdated;
  final ValueChanged<Section?>? onSectionDragging;
  final void Function(Duration start, Duration end)? onLoopUpdated;
  /// When set, dragging loop or section handles of this section moves both together.
  final void Function(Duration start, Duration end)? onLoopBoundUpdated;
  final int? loopBoundSectionId;
  final Section? draggingSection;
  final String? albumArtPath;
  final String? trackFilePath;
  final String? trackBookmarkData;
  final WaveformStyle style;
  final VoidCallback? onStylePickerTap;

  const WaveformView({
    super.key,
    required this.waveformData,
    required this.progress,
    required this.duration,
    required this.position,
    this.sections = const [],
    this.loopStart,
    this.loopEnd,
    this.loopEnabled = false,
    this.onSeek,
    this.onSectionUpdated,
    this.onSectionDragging,
    this.onLoopUpdated,
    this.onLoopBoundUpdated,
    this.loopBoundSectionId,
    this.draggingSection,
    this.albumArtPath,
    this.trackFilePath,
    this.trackBookmarkData,
    this.style = WaveformStyle.classic,
    this.onStylePickerTap,
  });

  @override
  State<WaveformView> createState() => _WaveformViewState();
}

class _WaveformViewState extends State<WaveformView> {
  _SectionDragState? _dragState;
  _LoopDragState? _loopDragState;
  String? _displayArtPath;
  int _artLoadGeneration = 0;
  bool _isPlayheadDrag = false;
  double? _hoverFraction;
  bool _hoveringStyleButton = false;

  /// Color filters giving album art a subtle saturation (1.24) and contrast
  /// (1.05) lift with opacity folded into the alpha row to avoid an extra
  /// `Opacity` `saveLayer`.
  static const ColorFilter _artFilterBottom = ColorFilter.matrix(<double>[
    1.248, -0.180, -0.018, 0, -6.375,
    -0.054, 1.122, -0.018, 0, -6.375,
    -0.054, -0.180, 1.284, 0, -6.375,
    0, 0, 0, 0.86, 0,
  ]);

  static const ColorFilter _artFilterSoft = ColorFilter.matrix(<double>[
    1.248, -0.180, -0.018, 0, -6.375,
    -0.054, 1.122, -0.018, 0, -6.375,
    -0.054, -0.180, 1.284, 0, -6.375,
    0, 0, 0, 0.56, 0,
  ]);

  static const double _handleHitRadius = 18.0;
  static const double _playheadHitRadius = 12.0;
  static const int _minSectionMs = 1000; // 1 second minimum
  static const int _minLoopMs = 1000; // 1 second minimum

  @override
  void initState() {
    super.initState();
    _refreshAlbumArt();
  }

  @override
  void didUpdateWidget(covariant WaveformView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.albumArtPath != widget.albumArtPath ||
        oldWidget.trackFilePath != widget.trackFilePath) {
      _refreshAlbumArt();
    }
  }

  void _refreshAlbumArt() {
    final fallback = widget.albumArtPath;
    final hasFallback =
        fallback != null && fallback.isNotEmpty && File(fallback).existsSync();
    _displayArtPath = hasFallback ? fallback : null;

    final filePath = widget.trackFilePath;
    if (!hasFallback && (filePath == null || filePath.isEmpty)) return;
    if (filePath == null || filePath.isEmpty) return;

    final gen = ++_artLoadGeneration;
    AlbumArtCache.resolveHighResCover(
      trackFilePath: filePath,
      bookmarkData: widget.trackBookmarkData,
    ).then((hdPath) {
      if (!mounted || gen != _artLoadGeneration || hdPath == null) return;
      if (_displayArtPath != hdPath) {
        setState(() => _displayArtPath = hdPath);
      }
    });
  }

  @override
  void dispose() {
    _artLoadGeneration++;
    super.dispose();
  }

  // ── Hit testing: find if touch is near a range handle ──

  /// Returns true if the touch is near the playhead cursor.
  bool _hitTestPlayhead(Offset localPos, double width) {
    if (widget.duration <= Duration.zero) return false;
    final cursorX = widget.progress * width;
    return (localPos.dx - cursorX).abs() <= _playheadHitRadius;
  }

  /// Returns a drag state if the position hits a loop handle, null otherwise.
  _LoopDragState? _hitTestLoopHandle(Offset localPos, double width) {
    if (widget.duration <= Duration.zero ||
        widget.loopStart == null ||
        widget.loopEnd == null) {
      return null;
    }

    final totalMs = widget.duration.inMilliseconds.toDouble();
    final startX = (widget.loopStart!.inMilliseconds / totalMs) * width;
    final endX = (widget.loopEnd!.inMilliseconds / totalMs) * width;

    // Check B first so it wins when A/B are close together.
    if ((localPos.dx - endX).abs() <= _handleHitRadius) {
      return _LoopDragState(
        isDragStart: false,
        originalStart: widget.loopStart!,
        originalEnd: widget.loopEnd!,
        currentTime: widget.loopEnd!,
      );
    }
    if ((localPos.dx - startX).abs() <= _handleHitRadius) {
      return _LoopDragState(
        isDragStart: true,
        originalStart: widget.loopStart!,
        originalEnd: widget.loopEnd!,
        currentTime: widget.loopStart!,
      );
    }
    return null;
  }

  /// Returns a drag state if the position hits a section handle, null otherwise.
  _SectionDragState? _hitTestHandle(Offset localPos, double width) {
    if (widget.duration <= Duration.zero) return null;
    final totalMs = widget.duration.inMilliseconds.toDouble();

    for (final section in widget.sections) {
      final startX = (section.startTime.inMilliseconds / totalMs) * width;
      final endX = (section.endTime.inMilliseconds / totalMs) * width;

      // Check end handle first (so it wins when start==end overlap)
      if ((localPos.dx - endX).abs() <= _handleHitRadius) {
        return _SectionDragState(
          section: section,
          isDragStart: false,
          currentTime: section.endTime,
        );
      }
      if ((localPos.dx - startX).abs() <= _handleHitRadius) {
        return _SectionDragState(
          section: section,
          isDragStart: true,
          currentTime: section.startTime,
        );
      }
    }
    return null;
  }

  Duration _xToTime(double x, double width) {
    final totalMs = widget.duration.inMilliseconds.toDouble();
    final ms = (x / width * totalMs).round().clamp(0, totalMs.round());
    return Duration(milliseconds: ms);
  }

  // ── Gesture handlers ──

  void _handlePanStart(DragStartDetails details, BoxConstraints constraints) {
    // 1. Playhead has highest priority — always draggable
    if (_hitTestPlayhead(details.localPosition, constraints.maxWidth)) {
      setState(() => _isPlayheadDrag = true);
      return;
    }

    // 2. Loop handles
    final loopHit = _hitTestLoopHandle(
      details.localPosition,
      constraints.maxWidth,
    );
    if (loopHit != null && (widget.onLoopUpdated != null || widget.onLoopBoundUpdated != null)) {
      // If loop is bound to a section, also start a section drag for visual sync
      if (widget.loopBoundSectionId != null) {
        final boundSection = widget.sections
            .where((s) => s.id == widget.loopBoundSectionId)
            .firstOrNull;
        if (boundSection != null) {
          setState(() {
            _loopDragState = loopHit;
            _dragState = _SectionDragState(
              section: boundSection,
              isDragStart: loopHit.isDragStart,
              currentTime: loopHit.isDragStart
                  ? boundSection.startTime
                  : boundSection.endTime,
            );
          });
          return;
        }
      }
      setState(() => _loopDragState = loopHit);
      return;
    }

    // 3. Section handles
    final hit = _hitTestHandle(details.localPosition, constraints.maxWidth);
    if (hit != null && widget.onSectionUpdated != null) {
      // If this section is bound to the loop, also start a loop drag for visual sync
      if (widget.loopBoundSectionId != null &&
          hit.section.id == widget.loopBoundSectionId &&
          widget.loopStart != null &&
          widget.loopEnd != null) {
        setState(() {
          _dragState = hit;
          _loopDragState = _LoopDragState(
            isDragStart: hit.isDragStart,
            originalStart: widget.loopStart!,
            originalEnd: widget.loopEnd!,
            currentTime: hit.isDragStart
                ? widget.loopStart!
                : widget.loopEnd!,
          );
        });
      } else {
        setState(() => _dragState = hit);
      }
    }
  }

  void _handlePanUpdate(DragUpdateDetails details, BoxConstraints constraints) {
    if (_isPlayheadDrag) {
      // Dragging the playhead — seek directly
      if (widget.onSeek == null) return;
      final progress = details.localPosition.dx / constraints.maxWidth;
      widget.onSeek!(progress.clamp(0.0, 1.0));
    } else if (_loopDragState != null && _dragState != null) {
      // Bound drag: loop + section move together
      final time = _xToTime(
        details.localPosition.dx.clamp(0, constraints.maxWidth),
        constraints.maxWidth,
      );
      final clampedLoopTime = _clampLoopDragTime(time);
      setState(() {
        _loopDragState!.currentTime = clampedLoopTime;
        _dragState!.currentTime = clampedLoopTime;
      });
      // Notify parent of live drag position
      final ds = _dragState!;
      final transient = ds.isDragStart
          ? ds.section.copyWith(startTime: ds.currentTime)
          : ds.section.copyWith(endTime: ds.currentTime);
      widget.onSectionDragging?.call(transient);
    } else if (_loopDragState != null) {
      // Dragging a loop handle only
      final time = _xToTime(
        details.localPosition.dx.clamp(0, constraints.maxWidth),
        constraints.maxWidth,
      );
      setState(() {
        _loopDragState!.currentTime = _clampLoopDragTime(time);
      });
    } else if (_dragState != null) {
      // Dragging a section handle only
      final time = _xToTime(
        details.localPosition.dx.clamp(0, constraints.maxWidth),
        constraints.maxWidth,
      );
      setState(() {
        _dragState!.currentTime = _clampDragTime(time);
      });
      // Notify parent of live drag position
      final ds = _dragState!;
      final transient = ds.isDragStart
          ? ds.section.copyWith(startTime: ds.currentTime)
          : ds.section.copyWith(endTime: ds.currentTime);
      widget.onSectionDragging?.call(transient);
    } else {
      // Normal seek
      if (widget.onSeek == null) return;
      final progress = details.localPosition.dx / constraints.maxWidth;
      widget.onSeek!(progress.clamp(0.0, 1.0));
    }
  }

  void _handlePanEnd(DragEndDetails details) {
    if (_isPlayheadDrag) {
      setState(() => _isPlayheadDrag = false);
    } else if (_loopDragState != null && _dragState != null) {
      // Bound drag — commit both together
      _commitBoundDrag();
    } else if (_loopDragState != null) {
      _commitLoopDrag();
    } else if (_dragState != null) {
      _commitDrag();
    }
  }

  void _handleTap(TapUpDetails details, BoxConstraints constraints) {
    // Only seek if not near a handle or playhead (handles are for dragging)
    if (widget.onSeek == null) return;
    // Playhead tap = seek (allow it, no need to block)
    final loopHit = _hitTestLoopHandle(
      details.localPosition,
      constraints.maxWidth,
    );
    if (loopHit != null) return; // Don't seek when tapping on a loop handle
    final hit = _hitTestHandle(details.localPosition, constraints.maxWidth);
    if (hit != null) return; // Don't seek when tapping on a handle
    final progress = details.localPosition.dx / constraints.maxWidth;
    widget.onSeek!(progress.clamp(0.0, 1.0));
  }

  /// Clamp the drag time to enforce minimum section duration
  Duration _clampDragTime(Duration time) {
    final ds = _dragState!;
    if (ds.isDragStart) {
      // Start handle: can't go past (endTime - min)
      final maxTime =
          ds.section.endTime - const Duration(milliseconds: _minSectionMs);
      if (time > maxTime) return maxTime;
      if (time < Duration.zero) return Duration.zero;
      return time;
    } else {
      // End handle: can't go before (startTime + min)
      final minTime =
          ds.section.startTime + const Duration(milliseconds: _minSectionMs);
      if (time < minTime) return minTime;
      if (time > widget.duration) return widget.duration;
      return time;
    }
  }

  /// Clamp the drag time to enforce minimum loop duration
  Duration _clampLoopDragTime(Duration time) {
    final ds = _loopDragState!;
    if (ds.isDragStart) {
      final maxTime = ds.originalEnd - const Duration(milliseconds: _minLoopMs);
      if (time > maxTime) return maxTime;
      if (time < Duration.zero) return Duration.zero;
      return time;
    } else {
      final minTime =
          ds.originalStart + const Duration(milliseconds: _minLoopMs);
      if (time < minTime) return minTime;
      if (time > widget.duration) return widget.duration;
      return time;
    }
  }

  void _commitLoopDrag() {
    final ds = _loopDragState!;
    final updatedStart = ds.isDragStart ? ds.currentTime : ds.originalStart;
    final updatedEnd = ds.isDragStart ? ds.originalEnd : ds.currentTime;
    widget.onLoopUpdated?.call(updatedStart, updatedEnd);
    setState(() => _loopDragState = null);
  }

  /// Commit a bound drag where both loop and section were being dragged together.
  void _commitBoundDrag() {
    final lds = _loopDragState!;
    final updatedStart = lds.isDragStart ? lds.currentTime : lds.originalStart;
    final updatedEnd = lds.isDragStart ? lds.originalEnd : lds.currentTime;
    // Use the bound callback to sync both section and loop
    if (widget.onLoopBoundUpdated != null) {
      widget.onLoopBoundUpdated!(updatedStart, updatedEnd);
    } else {
      widget.onLoopUpdated?.call(updatedStart, updatedEnd);
    }
    widget.onSectionDragging?.call(null);
    setState(() {
      _loopDragState = null;
      _dragState = null;
    });
  }

  void _commitDrag() {
    final ds = _dragState!;
    final updated = ds.isDragStart
        ? ds.section.copyWith(startTime: ds.currentTime)
        : ds.section.copyWith(endTime: ds.currentTime);
    widget.onSectionUpdated?.call(updated);
    widget.onSectionDragging?.call(null);
    setState(() => _dragState = null);
  }

  @override
  Widget build(BuildContext context) {
    // Compute drag overlay for painter — local drag takes priority, then external
    int? draggingSectionId;
    Duration? dragStartOverride;
    Duration? dragEndOverride;
    Duration? loopDragStartOverride;
    Duration? loopDragEndOverride;

    if (_loopDragState != null) {
      if (_loopDragState!.isDragStart) {
        loopDragStartOverride = _loopDragState!.currentTime;
        loopDragEndOverride = _loopDragState!.originalEnd;
      } else {
        loopDragStartOverride = _loopDragState!.originalStart;
        loopDragEndOverride = _loopDragState!.currentTime;
      }
    }

    if (_dragState != null) {
      // Local drag (user dragging waveform handles)
      draggingSectionId = _dragState!.section.id;
      if (_dragState!.isDragStart) {
        dragStartOverride = _dragState!.currentTime;
        dragEndOverride = _dragState!.section.endTime;
      } else {
        dragStartOverride = _dragState!.section.startTime;
        dragEndOverride = _dragState!.currentTime;
      }
    } else if (widget.draggingSection != null) {
      // External drag (user dragging top bar pill)
      draggingSectionId = widget.draggingSection!.id;
      dragStartOverride = widget.draggingSection!.startTime;
      dragEndOverride = widget.draggingSection!.endTime;
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final isDragging =
            _dragState != null || _loopDragState != null || _isPlayheadDrag;
        final hoverFrac =
            !isDragging &&
                !_hoveringStyleButton &&
                widget.duration > Duration.zero
            ? _hoverFraction
            : null;
        final hoverX = hoverFrac != null
            ? hoverFrac * constraints.maxWidth
            : null;
        const tipWidth = 44.0;
        final maxTipLeft = math.max(
          8.0,
          constraints.maxWidth -
              tipWidth -
              (widget.onStylePickerTap != null ? 44.0 : 8.0),
        );

        return Container(
          width: constraints.maxWidth,
          height: constraints.maxHeight,
          decoration: BoxDecoration(
            color: context.colors.bgDark,
            borderRadius: BorderRadius.circular(12),
          ),
          // Paint the 0.5px border in foregroundDecoration so it does not inset
          // the waveform CustomPaint by 0.5px relative to TopBar's timeline and
          // this widget's own tap/drag coordinates.
          foregroundDecoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: context.colors.surfaceBorder.withValues(alpha: 0.4),
              width: 0.5,
            ),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Album art background + scrim isolated in a single RepaintBoundary
                // so playhead updates never repaint the static cover or gradients.
                if (_displayArtPath != null)
                  RepaintBoundary(
                    child: IgnorePointer(
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          _buildAlbumArtBackground(
                            context,
                            artPath: _displayArtPath!,
                            style: widget.style,
                          ),
                          _buildAlbumArtScrim(context, style: widget.style),
                        ],
                      ),
                    ),
                  ),
                // Interactive waveform surface
                MouseRegion(
                  cursor: isDragging
                      ? SystemMouseCursors.grabbing
                      : SystemMouseCursors.click,
                  onHover: (event) {
                    if (constraints.maxWidth <= 0) return;
                    final frac =
                        (event.localPosition.dx / constraints.maxWidth).clamp(
                          0.0,
                          1.0,
                        );
                    if (_hoverFraction != frac) {
                      setState(() => _hoverFraction = frac);
                    }
                  },
                  onExit: (_) {
                    if (_hoverFraction != null) {
                      setState(() => _hoverFraction = null);
                    }
                  },
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTapUp: (d) => _handleTap(d, constraints),
                    onPanStart: (d) => _handlePanStart(d, constraints),
                    onPanUpdate: (d) => _handlePanUpdate(d, constraints),
                    onPanEnd: _handlePanEnd,
                    child: RepaintBoundary(
                      child: CustomPaint(
                        painter: WaveformPainter(
                          waveformData: widget.waveformData,
                          progress: widget.progress,
                          duration: widget.duration,
                          sections: widget.sections,
                          primaryColor: Theme.of(context).colorScheme.primary,
                          mutedColor: context.colors.textMuted,
                          inactiveColor: context.colors.waveformInactive,
                          style: widget.style,
                          hasAlbumArt: _displayArtPath != null,
                          isDark: context.colors.isDark,
                          loopStart: widget.loopStart,
                          loopEnd: widget.loopEnd,
                          loopEnabled: widget.loopEnabled,
                          draggingSectionId: draggingSectionId,
                          dragStartOverride: dragStartOverride,
                          dragEndOverride: dragEndOverride,
                          loopDragStartOverride: loopDragStartOverride,
                          loopDragEndOverride: loopDragEndOverride,
                        ),
                        size: Size(constraints.maxWidth, constraints.maxHeight),
                      ),
                    ),
                  ),
                ),
                // Hover guide line & timestamp tooltip (desktop)
                if (hoverX != null && hoverFrac != null) ...[
                  Positioned(
                    left: hoverX,
                    top: 0,
                    bottom: 0,
                    child: IgnorePointer(
                      child: Container(
                        width: 1,
                        color:
                            (_displayArtPath != null || context.colors.isDark
                                    ? Colors.white
                                    : context.colors.textPrimary)
                                .withValues(alpha: 0.22),
                      ),
                    ),
                  ),
                  Positioned(
                    left: (hoverX - tipWidth / 2).clamp(8.0, maxTipLeft),
                    top: 8,
                    child: IgnorePointer(
                      child: Container(
                        width: tipWidth,
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: const Color(0xD90A0E17),
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.16),
                            width: 0.5,
                          ),
                        ),
                        child: Text(
                          _formatHoverTime(
                            Duration(
                              seconds:
                                  (widget.duration.inMilliseconds *
                                          hoverFrac /
                                          1000)
                                      .round(),
                            ),
                          ),
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
                // Quick waveform style switcher button (outside GestureDetector so it never seeks)
                if (widget.onStylePickerTap != null)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: MouseRegion(
                      cursor: SystemMouseCursors.click,
                      onEnter: (_) =>
                          setState(() => _hoveringStyleButton = true),
                      onExit: (_) =>
                          setState(() => _hoveringStyleButton = false),
                      child: Tooltip(
                        message: 'Waveform style',
                        child: Material(
                          color: _hoveringStyleButton
                              ? const Color(0xCC0A0E17)
                              : const Color(0x8C0A0E17),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                            side: BorderSide(
                              color: _hoveringStyleButton
                                  ? Theme.of(context).colorScheme.primary
                                        .withValues(alpha: 0.6)
                                  : Colors.white.withValues(alpha: 0.14),
                              width: 0.6,
                            ),
                          ),
                          child: InkWell(
                            onTap: widget.onStylePickerTap,
                            borderRadius: BorderRadius.circular(8),
                            child: SizedBox(
                              width: 28,
                              height: 28,
                              child: Icon(
                                Icons.graphic_eq_rounded,
                                size: 16,
                                color: _hoveringStyleButton
                                    ? Theme.of(context).colorScheme.primary
                                    : Colors.white.withValues(alpha: 0.8),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  static String _formatHoverTime(Duration d) {
    final totalSec = d.inSeconds.clamp(0, 359999);
    final mins = totalSec ~/ 60;
    final secs = totalSec % 60;
    return '${mins.toString().padLeft(2, '0')}:${secs.toString().padLeft(2, '0')}';
  }

  Widget _buildAlbumArtBackground(
    BuildContext context, {
    required String artPath,
    required WaveformStyle style,
  }) {
    final isBottom = style == WaveformStyle.bottom;
    // Decode at a smaller width and let the GPU bilinear sampler soften the
    // image instead of stacking ImageFiltered(blur) + Opacity + ColorFiltered
    // offscreen saveLayers (which exhaust VRAM during window/panel resizes).
    return ColoredBox(
      color: const Color(0xFF0D1117),
      child: ColorFiltered(
        colorFilter: isBottom ? _artFilterBottom : _artFilterSoft,
        child: Image.file(
          File(artPath),
          fit: BoxFit.cover,
          alignment: Alignment.center,
          cacheWidth: isBottom ? 720 : 220,
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => const SizedBox.shrink(),
        ),
      ),
    );
  }

  Widget _buildAlbumArtScrim(
    BuildContext context, {
    required WaveformStyle style,
  }) {
    final base = context.colors.isDark
        ? context.colors.bgDark
        : const Color(0xFF0D1117);
    final isBottom = style == WaveformStyle.bottom;

    return Stack(
      fit: StackFit.expand,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: isBottom
                  ? [
                      base.withValues(alpha: 0.56),
                      base.withValues(alpha: 0.12),
                      base.withValues(alpha: 0.62),
                      base.withValues(alpha: 0.94),
                    ]
                  : [
                      base.withValues(alpha: 0.60),
                      base.withValues(alpha: 0.20),
                      base.withValues(alpha: 0.56),
                      base.withValues(alpha: 0.20),
                      base.withValues(alpha: 0.70),
                    ],
              stops: isBottom
                  ? const [0.0, 0.26, 0.64, 1.0]
                  : const [0.0, 0.22, 0.50, 0.78, 1.0],
            ),
          ),
        ),
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0, isBottom ? -0.16 : 0),
              radius: 0.95,
              colors: [
                base.withValues(alpha: 0.0),
                base.withValues(alpha: isBottom ? 0.60 : 0.78),
              ],
              stops: isBottom ? const [0.52, 1.0] : const [0.42, 1.0],
            ),
          ),
        ),
      ],
    );
  }
}

/// Generates simulated waveform data from nothing (for demo/placeholder)
List<double> generateDemoWaveform(int sampleCount) {
  final random = math.Random(42);
  final data = <double>[];

  for (int i = 0; i < sampleCount; i++) {
    final t = i / sampleCount;
    // Create a realistic-looking waveform envelope
    final envelope =
        0.3 +
        0.4 * math.sin(t * math.pi) +
        0.2 * math.sin(t * math.pi * 3) +
        0.1 * math.sin(t * math.pi * 7);
    final noise = random.nextDouble() * 0.3;
    data.add((envelope + noise).clamp(0.05, 1.0));
  }
  return data;
}
