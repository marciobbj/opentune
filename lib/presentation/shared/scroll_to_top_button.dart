import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// Compact floating button that smoothly scrolls a list back to the top.
///
/// Animates in and out with scale + opacity and stops intercepting pointer
/// events while hidden.
class ScrollToTopButton extends StatelessWidget {
  final bool visible;
  final VoidCallback onPressed;
  final String tooltip;

  const ScrollToTopButton({
    super.key,
    required this.visible,
    required this.onPressed,
    this.tooltip = 'Back to top',
  });

  /// Scroll offset (in logical pixels) past which the button is shown.
  static const double defaultThreshold = 300.0;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return IgnorePointer(
      ignoring: !visible,
      child: AnimatedOpacity(
        opacity: visible ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
        child: AnimatedScale(
          scale: visible ? 1.0 : 0.8,
          duration: const Duration(milliseconds: 180),
          curve: Curves.easeOutCubic,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Tooltip(
              message: tooltip,
              child: Material(
                color: colors.bgCard.withValues(alpha: 0.94),
                elevation: 0,
                shape: CircleBorder(
                  side: BorderSide(
                    color: colors.surfaceBorder.withValues(
                      alpha: colors.isDark ? 0.55 : 0.8,
                    ),
                    width: 0.8,
                  ),
                ),
                child: Ink(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(
                          alpha: colors.isDark ? 0.36 : 0.14,
                        ),
                        blurRadius: 12,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: InkWell(
                    onTap: onPressed,
                    customBorder: const CircleBorder(),
                    child: Icon(
                      Icons.keyboard_arrow_up_rounded,
                      color: colors.textPrimary,
                      size: 24,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
