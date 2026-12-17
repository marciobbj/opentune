import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../domain/entities/waveform_style.dart';
import '../screens/player/widgets/waveform_view.dart';

/// Opens a visual picker dialog listing every [WaveformStyle] with a live
/// [WaveformPainter] preview tinted with [primaryColor].
Future<void> showWaveformStylePicker({
  required BuildContext context,
  required WaveformStyle currentStyle,
  required Color primaryColor,
  required ValueChanged<WaveformStyle> onSelected,
}) async {
  final previewData = generateDemoWaveform(80);
  await showDialog<void>(
    context: context,
    builder: (ctx) {
      final colors = ctx.colors;
      return Dialog(
        backgroundColor: colors.bgCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460, maxHeight: 560),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Waveform Style',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  'Choose how the player waveform is rendered.',
                  style: TextStyle(color: colors.textMuted, fontSize: 12),
                ),
                const SizedBox(height: 14),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final style in WaveformStyle.values) ...[
                          _WaveformStyleOption(
                            style: style,
                            selected: style == currentStyle,
                            primaryColor: primaryColor,
                            previewData: previewData,
                            onTap: () {
                              onSelected(style);
                              Navigator.of(ctx).pop();
                            },
                          ),
                          if (style != WaveformStyle.values.last)
                            const SizedBox(height: 8),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () => Navigator.of(ctx).pop(),
                    child: const Text('Close'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _WaveformStyleOption extends StatelessWidget {
  final WaveformStyle style;
  final bool selected;
  final Color primaryColor;
  final List<double> previewData;
  final VoidCallback onTap;

  const _WaveformStyleOption({
    required this.style,
    required this.selected,
    required this.primaryColor,
    required this.previewData,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: selected ? primaryColor.withValues(alpha: 0.12) : colors.bgDark,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected
                ? primaryColor
                : colors.surfaceBorder.withValues(alpha: 0.3),
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Container(
                width: 108,
                height: 52,
                decoration: BoxDecoration(
                  gradient: style == WaveformStyle.bottom
                      ? const LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Color(0xFF4C3A6B),
                            Color(0xFF282040),
                            Color(0xFF0D1117),
                          ],
                        )
                      : const LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF1D2436), Color(0xFF0D1117)],
                        ),
                ),
                child: CustomPaint(
                  painter: WaveformPainter(
                    waveformData: previewData,
                    progress: 0.62,
                    duration: const Duration(minutes: 3),
                    sections: const [],
                    primaryColor: primaryColor,
                    mutedColor: colors.textMuted,
                    inactiveColor: colors.waveformInactive,
                    style: style,
                    hasAlbumArt: true,
                    isDark: true,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    style.label,
                    style: TextStyle(
                      color: colors.textPrimary,
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    style.description,
                    style: TextStyle(color: colors.textMuted, fontSize: 11),
                  ),
                ],
              ),
            ),
            if (selected)
              Icon(Icons.check_circle_rounded, color: primaryColor, size: 20),
          ],
        ),
      ),
    );
  }
}
