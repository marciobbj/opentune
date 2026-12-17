import 'dart:math' as math;
import 'dart:ui';

/// Shared helpers to render waveform bars consistently across painters.

/// Reduces [data] to at most [count] values so each drawn bar maps to a whole
/// number of pixels. Drawing more bars than pixels makes them overlap and the
/// anti-aliasing produces uneven heights.
///
/// Each output value blends the group mean (sustained level) with the group
/// max (accents), mirroring how the extractor builds each bin.
List<double> resampleWaveform(List<double> data, int count) {
  final n = data.length;
  if (count <= 0 || n == 0) return const [];
  if (count >= n) return data;

  final out = List<double>.filled(count, 0.0);
  for (int i = 0; i < count; i++) {
    final start = (i * n) ~/ count;
    final end = math.max(start + 1, ((i + 1) * n) ~/ count);
    double sum = 0.0;
    double maxVal = 0.0;
    for (int j = start; j < end; j++) {
      final v = data[j];
      sum += v;
      if (v > maxVal) maxVal = v;
    }
    out[i] = (sum / (end - start)) * 0.6 + maxVal * 0.4;
  }
  return out;
}

/// Number of bars that fit in [width] given a target [slotWidth] (bar + gap).
int barCountFor(double width, int dataLength, {double slotWidth = 3.0}) {
  if (width <= 0) return 0;
  return math.max(1, math.min(dataLength, (width / slotWidth).floor()));
}

/// Draws a symmetric bar centered on [centerX]/[midY] whose total height is
/// exactly `2 * halfHeight` (rounded ends included), unlike a stroked line with
/// round caps, which overshoots by half the stroke width at each end.
void drawWaveformBar(
  Canvas canvas, {
  required double centerX,
  required double midY,
  required double halfHeight,
  required double width,
  required Paint paint,
}) {
  final rect = Rect.fromLTRB(
    centerX - width / 2,
    midY - halfHeight,
    centerX + width / 2,
    midY + halfHeight,
  );
  final radius = math.min(width / 2, halfHeight);
  canvas.drawRRect(
    RRect.fromRectAndRadius(rect, Radius.circular(radius)),
    paint,
  );
}

/// Resamples [data] into [count] paired `(rms, peak)` values for dual-layer
/// waveform rendering without requiring a separate audio extractor pass.
List<({double rms, double peak})> resampleWaveformDual(
  List<double> data,
  int count,
) {
  final n = data.length;
  if (count <= 0 || n == 0) return const [];

  final out = List<({double rms, double peak})>.filled(
    math.min(count, n),
    (rms: 0.0, peak: 0.0),
  );
  final outLen = out.length;

  if (outLen == n) {
    for (int i = 0; i < n; i++) {
      final v = data[i].clamp(0.0, 1.0);
      final prev = data[math.max(0, i - 1)].clamp(0.0, 1.0);
      final next = data[math.min(n - 1, i + 1)].clamp(0.0, 1.0);
      final localMean = (prev + v + next) / 3.0;
      final rms = (localMean * 0.68).clamp(0.0, v * 0.80);
      out[i] = (rms: rms, peak: v);
    }
    return out;
  }

  for (int i = 0; i < outLen; i++) {
    final start = (i * n) ~/ outLen;
    final end = math.max(start + 1, ((i + 1) * n) ~/ outLen);
    double sumSq = 0.0;
    double maxVal = 0.0;
    for (int j = start; j < end; j++) {
      final v = data[j].clamp(0.0, 1.0);
      sumSq += v * v;
      if (v > maxVal) maxVal = v;
    }
    final rawRms = math.sqrt(sumSq / (end - start));
    final rms = (rawRms * 0.72).clamp(0.0, maxVal * 0.82);
    out[i] = (rms: rms, peak: maxVal);
  }
  return out;
}
