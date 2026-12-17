import 'package:flutter/material.dart';
import '../../../../core/theme/app_colors.dart';

class BottomControls extends StatelessWidget {
  final double tempo;
  final double pitch;
  final bool loopEnabled;
  final bool hasLoop;
  final int sectionCount;
  final bool isShuffled;
  final bool showShuffle;
  final VoidCallback? onTempoTap;
  final VoidCallback? onPitchTap;
  final VoidCallback? onLoopToggle;
  final VoidCallback? onSectionsTap;
  final VoidCallback? onShuffleTap;

  const BottomControls({
    super.key,
    required this.tempo,
    required this.pitch,
    required this.loopEnabled,
    required this.hasLoop,
    this.sectionCount = 0,
    this.isShuffled = false,
    this.showShuffle = false,
    this.onTempoTap,
    this.onPitchTap,
    this.onLoopToggle,
    this.onSectionsTap,
    this.onShuffleTap,
  });

  String get _tempoText => '${(tempo * 100).round()}%';
  String get _pitchText {
    if (pitch == 0) return '0 st';
    final semitones = pitch.round();
    return '${semitones > 0 ? "+" : ""}$semitones st';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).padding.bottom + 14,
        left: 16,
        right: 16,
        top: 10,
      ),
      color: Colors.transparent,
      child: Wrap(
        alignment: WrapAlignment.center,
        spacing: 8,
        runSpacing: 8,
        children: [
          _ControlChip(
            label: 'Tempo',
            value: _tempoText,
            icon: Icons.speed_rounded,
            isActive: tempo != 1.0,
            activeColor: Theme.of(context).colorScheme.primary,
            onTap: onTempoTap,
          ),
          _ControlChip(
            label: 'Pitch',
            value: _pitchText,
            icon: Icons.tune_rounded,
            isActive: pitch != 0,
            activeColor: context.colors.secondary,
            onTap: onPitchTap,
          ),
          _ControlChip(
            label: 'Sections',
            value: sectionCount > 0 ? '$sectionCount' : 'Add',
            icon: Icons.bookmarks_rounded,
            isActive: sectionCount > 0,
            mutedValue: sectionCount == 0,
            activeColor: AppColors.markerOrange,
            onTap: onSectionsTap,
          ),
          _ControlChip(
            label: loopEnabled ? 'Loop' : 'A–B',
            value: loopEnabled ? 'ON' : 'Loop',
            icon: Icons.repeat_rounded,
            isActive: loopEnabled,
            mutedValue: !loopEnabled,
            activeColor: AppColors.markerCyan,
            onTap: onLoopToggle,
          ),
          if (showShuffle)
            _ControlChip(
              label: isShuffled ? 'Shuffle' : 'Queue',
              value: isShuffled ? 'ON' : 'Shuffle',
              icon: Icons.shuffle_rounded,
              isActive: isShuffled,
              mutedValue: !isShuffled,
              activeColor: AppColors.markerGreen,
              onTap: onShuffleTap,
            ),
        ],
      ),
    );
  }
}

class _ControlChip extends StatefulWidget {
  final String label;
  final String value;
  final IconData icon;
  final bool isActive;
  final bool mutedValue;
  final Color activeColor;
  final VoidCallback? onTap;

  const _ControlChip({
    required this.label,
    required this.value,
    required this.icon,
    this.isActive = false,
    this.mutedValue = false,
    required this.activeColor,
    this.onTap,
  });

  @override
  State<_ControlChip> createState() => _ControlChipState();
}

class _ControlChipState extends State<_ControlChip> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final bgColor = widget.isActive
        ? widget.activeColor.withValues(alpha: _isHovered ? 0.18 : 0.13)
        : colors.bgCard.withValues(alpha: _isHovered ? 0.88 : 0.56);
    final borderColor = widget.isActive
        ? widget.activeColor.withValues(alpha: _isHovered ? 0.6 : 0.42)
        : colors.surfaceBorder.withValues(alpha: _isHovered ? 0.65 : 0.35);

    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: widget.onTap,
          borderRadius: BorderRadius.circular(12),
          splashColor: widget.activeColor.withValues(alpha: 0.16),
          highlightColor: widget.activeColor.withValues(alpha: 0.08),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            constraints: const BoxConstraints(minWidth: 74),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderColor, width: 0.7),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  widget.icon,
                  color: widget.isActive
                      ? widget.activeColor
                      : (_isHovered ? colors.textSecondary : colors.textMuted),
                  size: 18,
                ),
                const SizedBox(height: 3),
                Text(
                  widget.value,
                  style: TextStyle(
                    color: widget.isActive
                        ? widget.activeColor
                        : (widget.mutedValue
                              ? colors.textSecondary
                              : colors.textPrimary),
                    fontSize: 12,
                    fontWeight: widget.mutedValue && !widget.isActive
                        ? FontWeight.w600
                        : FontWeight.w700,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  widget.label,
                  style: TextStyle(
                    color: widget.isActive
                        ? widget.activeColor.withValues(alpha: 0.75)
                        : colors.textMuted,
                    fontSize: 9,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
