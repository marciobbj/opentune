import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/utils/track_metadata_service.dart';
import '../widgets/ffmpeg_download_dialog.dart';

/// Compact opt-in toggle to write metadata changes directly into the audio file.
class WriteToFileToggle extends StatelessWidget {
  final bool value;
  final FileWriteAvailability? availability;
  final ValueChanged<bool> onChanged;
  final VoidCallback? onFfmpegInstalled;

  const WriteToFileToggle({
    super.key,
    required this.value,
    required this.availability,
    required this.onChanged,
    this.onFfmpegInstalled,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final primary = Theme.of(context).colorScheme.primary;
    final avail = availability;
    final canWrite = avail?.canWrite ?? false;

    final String subtitle;
    if (avail == null) {
      subtitle = 'Checking FFmpeg availability...';
    } else if (!avail.supportedOnPlatform) {
      subtitle = 'Not supported on this platform — updates library only';
    } else if (!avail.ffmpegAvailable) {
      subtitle = avail.canDownloadFfmpeg
          ? 'Requires FFmpeg to write tags to disk (library only)'
          : 'Install FFmpeg on PATH to write tags to disk (library only)';
    } else if (value) {
      subtitle = 'Writes selected tags directly into the audio file on disk';
    } else {
      subtitle = 'Off — updates OpenTune library only, leaves file untouched';
    }

    return Container(
      decoration: BoxDecoration(
        color: colors.bgDark,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: value && canWrite
              ? primary.withValues(alpha: 0.45)
              : colors.surfaceBorder.withValues(alpha: 0.25),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          Icon(
            Icons.audio_file_rounded,
            size: 18,
            color: value && canWrite ? primary : colors.textMuted,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Also update audio file',
                  style: TextStyle(
                    color: canWrite ? colors.textPrimary : colors.textDisabled,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: value && canWrite
                        ? colors.textSecondary
                        : colors.textMuted,
                    fontSize: 11,
                  ),
                ),
              ],
            ),
          ),
          if (avail != null &&
              avail.supportedOnPlatform &&
              !avail.ffmpegAvailable &&
              avail.canDownloadFfmpeg) ...[
            TextButton(
              onPressed: () async {
                final ok = await FfmpegDownloadDialog.show(context);
                if (ok) onFfmpegInstalled?.call();
              },
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: Size.zero,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              child: const Text('Install', style: TextStyle(fontSize: 12)),
            ),
            const SizedBox(width: 4),
          ],
          Transform.scale(
            scale: 0.85,
            child: Switch(
              value: canWrite && value,
              onChanged: canWrite ? onChanged : null,
              activeThumbColor: colors.bgDarkest,
              activeTrackColor: primary,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
          ),
        ],
      ),
    );
  }
}

/// Clickable header for the collapsed-by-default "All file metadata" section.
class ExpandableMetadataHeader extends StatelessWidget {
  final bool expanded;
  final bool loading;
  final String? badgeText;
  final VoidCallback onToggle;

  const ExpandableMetadataHeader({
    super.key,
    required this.expanded,
    required this.onToggle,
    this.loading = false,
    this.badgeText,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    return InkWell(
      onTap: onToggle,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: colors.bgDark,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: colors.surfaceBorder.withValues(alpha: 0.25),
          ),
        ),
        child: Row(
          children: [
            Icon(
              Icons.sell_outlined,
              size: 16,
              color: colors.textMuted,
            ),
            const SizedBox(width: 8),
            Text(
              'All file metadata',
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            if (badgeText != null) ...[
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  badgeText!,
                  style: TextStyle(
                    color: colors.textMuted,
                    fontSize: 11,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
            const Spacer(),
            if (loading)
              SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: Theme.of(context).colorScheme.primary,
                ),
              )
            else
              Icon(
                expanded
                    ? Icons.expand_less_rounded
                    : Icons.expand_more_rounded,
                size: 20,
                color: colors.textMuted,
              ),
          ],
        ),
      ),
    );
  }
}

/// Compact pill strip showing format, bitrate, sample rate, and cover status.
class MetadataTechStrip extends StatelessWidget {
  final TrackFileMetadata metadata;
  final String? prefix;

  const MetadataTechStrip({
    super.key,
    required this.metadata,
    this.prefix,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final parts = <String>[
      if (metadata.format.isNotEmpty) metadata.format.toUpperCase(),
      ?metadata.bitrateLabel,
      ?metadata.sampleRateLabel,
      metadata.hasEmbeddedCover ? 'Embedded cover' : 'No embedded cover',
    ];

    return Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (prefix != null)
          Text(
            prefix!,
            style: TextStyle(
              color: colors.textMuted,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        for (final part in parts)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(
              color: colors.bgElevated,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              part,
              style: TextStyle(
                color: colors.textSecondary,
                fontSize: 11,
              ),
            ),
          ),
      ],
    );
  }
}
