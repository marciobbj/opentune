import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_colors.dart';
import '../../core/utils/track_metadata_service.dart';
import '../../domain/entities/track.dart';
import 'metadata_dialog_widgets.dart';

/// Confirmed result returned by [EditTrackDialog].
class EditTrackResult {
  final Track updatedTrack;
  final bool writeToFile;
  final Map<String, String> tagsToSet;
  final Set<String> tagsToRemove;
  final TrackFileMetadata? fileMetadata;

  const EditTrackResult({
    required this.updatedTrack,
    required this.writeToFile,
    this.tagsToSet = const {},
    this.tagsToRemove = const {},
    this.fileMetadata,
  });
}

class EditTrackDialog extends StatefulWidget {
  final Track track;
  final Future<TrackFileMetadata> Function(Track track)? metadataLoader;
  final Future<FileWriteAvailability> Function()? writeAvailabilityLoader;

  const EditTrackDialog({
    super.key,
    required this.track,
    this.metadataLoader,
    this.writeAvailabilityLoader,
  });

  @override
  State<EditTrackDialog> createState() => _EditTrackDialogState();
}

class _EditTrackDialogState extends State<EditTrackDialog> {
  late final TextEditingController _titleController;
  late final TextEditingController _artistController;
  late final TextEditingController _albumController;
  late final TextEditingController _trackNumberController;
  late final TextEditingController _discNumberController;

  static const Set<String> _primaryManagedKeys = {'track', 'disc'};

  final Map<String, TextEditingController> _extraControllers = {};
  final Map<String, String> _initialExtraValues = {};

  bool _writeToFile = false;
  FileWriteAvailability? _writeAvailability;

  bool _showAllMetadata = false;
  bool _loadingMeta = false;
  String? _metaError;
  TrackFileMetadata? _fileMeta;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController(text: widget.track.title);
    _artistController = TextEditingController(text: widget.track.artist);
    _albumController = TextEditingController(text: widget.track.album);
    _trackNumberController = TextEditingController(
      text: widget.track.trackNumber?.toString() ?? '',
    );
    _discNumberController = TextEditingController(
      text: widget.track.discNumber?.toString() ?? '',
    );
    _checkWriteAvailability();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _artistController.dispose();
    _albumController.dispose();
    _trackNumberController.dispose();
    _discNumberController.dispose();
    for (final c in _extraControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _checkWriteAvailability() async {
    final loader =
        widget.writeAvailabilityLoader ??
        TrackMetadataService.checkWriteAvailability;
    final avail = await loader();
    if (!mounted) return;
    setState(() {
      _writeAvailability = avail;
      if (!avail.canWrite) _writeToFile = false;
    });
  }

  Future<void> _ensureMetadataLoaded() async {
    if (_fileMeta != null || _loadingMeta) return;
    setState(() {
      _loadingMeta = true;
      _metaError = null;
    });
    try {
      final loader = widget.metadataLoader;
      final meta = loader != null
          ? await loader(widget.track)
          : await TrackMetadataService.readFileMetadata(
              widget.track.filePath,
              bookmarkData: widget.track.bookmarkData,
            );
      if (!mounted) return;
      _initExtraControllers(meta);
      setState(() {
        _fileMeta = meta;
        _loadingMeta = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _metaError = e.toString();
        _loadingMeta = false;
      });
    }
  }

  void _initExtraControllers(TrackFileMetadata meta) {
    final keys = <String>[
      for (final spec in TrackMetadataService.extendedFields)
        if (!_primaryManagedKeys.contains(spec.key)) spec.key,
      ...meta.customKeys,
    ];
    for (final key in keys) {
      final initial = meta.tags[key] ?? '';
      _initialExtraValues[key] = initial;
      _extraControllers[key] ??= TextEditingController(text: initial);
    }
  }

  void _toggleAllMetadata() {
    final next = !_showAllMetadata;
    setState(() => _showAllMetadata = next);
    if (next) _ensureMetadataLoaded();
  }

  static String? _formatNumberTagForWrite(int? value, String? originalTag) {
    if (value == null || value <= 0) return null;
    if (originalTag != null && originalTag.contains('/')) {
      final totalPart = originalTag.split('/').skip(1).join('/').trim();
      if (totalPart.isNotEmpty) {
        return '$value/$totalPart';
      }
    }
    return '$value';
  }

  void _save() {
    final title = _titleController.text.trim();
    final artist = _artistController.text.trim();
    final album = _albumController.text.trim();
    final trackNumber = TrackMetadataService.parseLeadingPositiveInt(
      _trackNumberController.text,
    );
    final discNumber = TrackMetadataService.parseLeadingPositiveInt(
      _discNumberController.text,
    );

    final updatedTrack = widget.track.copyWith(
      title: title,
      artist: artist,
      album: album,
      trackNumber: trackNumber,
      clearTrackNumber: trackNumber == null,
      discNumber: discNumber,
      clearDiscNumber: discNumber == null,
      updatedAt: DateTime.now(),
    );

    final tagsToSet = <String, String>{};
    final tagsToRemove = <String>{};

    if (_writeToFile) {
      tagsToSet['title'] = title;
      tagsToSet['artist'] = artist;
      tagsToSet['album'] = album;

      final origTrackTag = _fileMeta?.valueOf('track');
      final formattedTrack = _formatNumberTagForWrite(
        trackNumber,
        origTrackTag,
      );
      if (formattedTrack != null) {
        tagsToSet['track'] = formattedTrack;
      } else if (origTrackTag != null && origTrackTag.isNotEmpty) {
        tagsToRemove.add('track');
      }

      final origDiscTag = _fileMeta?.valueOf('disc');
      final formattedDisc = _formatNumberTagForWrite(discNumber, origDiscTag);
      if (formattedDisc != null) {
        tagsToSet['disc'] = formattedDisc;
      } else if (origDiscTag != null && origDiscTag.isNotEmpty) {
        tagsToRemove.add('disc');
      }

      for (final entry in _extraControllers.entries) {
        final key = entry.key;
        final current = entry.value.text;
        final initial = _initialExtraValues[key] ?? '';
        if (current == initial) continue;
        final trimmed = key == 'lyrics' || key == 'comment'
            ? current.trimRight()
            : current.trim();
        if (trimmed.isEmpty) {
          if (initial.isNotEmpty) {
            tagsToRemove.add(key);
          }
        } else {
          tagsToSet[key] = trimmed;
        }
      }
    }

    Navigator.of(context).pop(
      EditTrackResult(
        updatedTrack: updatedTrack,
        writeToFile: _writeToFile,
        tagsToSet: tagsToSet,
        tagsToRemove: tagsToRemove,
        fileMetadata: _fileMeta,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final primary = Theme.of(context).colorScheme.primary;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final maxDialogHeight = (screenHeight * 0.85).clamp(400.0, 760.0);

    return Dialog(
      backgroundColor: colors.bgCard,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 480, maxHeight: maxDialogHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Edit Track',
                style: TextStyle(
                  color: colors.textPrimary,
                  fontSize: 20,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 18),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildTextField(
                        controller: _titleController,
                        label: 'Title',
                        icon: Icons.title_rounded,
                      ),
                      const SizedBox(height: 14),
                      _buildTextField(
                        controller: _artistController,
                        label: 'Artist',
                        icon: Icons.person_rounded,
                      ),
                      const SizedBox(height: 14),
                      _buildTextField(
                        controller: _albumController,
                        label: 'Album',
                        icon: Icons.album_rounded,
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: _buildTextField(
                              controller: _trackNumberController,
                              label: 'Track #',
                              hintText: 'e.g. 1',
                              icon: Icons.tag_rounded,
                              numericOnly: true,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _buildTextField(
                              controller: _discNumberController,
                              label: 'Disc #',
                              hintText: 'e.g. 1',
                              icon: Icons.disc_full_rounded,
                              numericOnly: true,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      WriteToFileToggle(
                        value: _writeToFile,
                        availability: _writeAvailability,
                        onChanged: (v) {
                          setState(() => _writeToFile = v);
                          if (v && _fileMeta == null) {
                            _ensureMetadataLoaded();
                          }
                        },
                        onFfmpegInstalled: _checkWriteAvailability,
                      ),
                      const SizedBox(height: 10),
                      ExpandableMetadataHeader(
                        expanded: _showAllMetadata,
                        loading: _loadingMeta,
                        badgeText: _fileMeta != null
                            ? '${_fileMeta!.tags.length} tags'
                            : null,
                        onToggle: _toggleAllMetadata,
                      ),
                      if (_showAllMetadata) ...[
                        const SizedBox(height: 8),
                        _buildExpandedSection(context),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: TextButton.styleFrom(
                      foregroundColor: colors.textSecondary,
                    ),
                    child: const Text('Cancel'),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton(
                    onPressed: _save,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: primary,
                      foregroundColor: colors.bgDarkest,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: Text(_writeToFile ? 'Save & write file' : 'Save'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildExpandedSection(BuildContext context) {
    final colors = context.colors;

    if (_loadingMeta && _fileMeta == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    if (_metaError != null && _fileMeta == null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: colors.bgDark,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          'Could not read file metadata: $_metaError',
          style: TextStyle(color: colors.error, fontSize: 12),
        ),
      );
    }

    final meta = _fileMeta;
    if (meta == null) return const SizedBox.shrink();

    final customKeys = meta.customKeys;
    final primaryDiffs = <String, String?>{};
    if ((meta.valueOf('title') ?? '') != widget.track.title) {
      primaryDiffs['Title (in file)'] = meta.valueOf('title');
    }
    if ((meta.valueOf('artist') ?? '') != widget.track.artist) {
      primaryDiffs['Artist (in file)'] = meta.valueOf('artist');
    }
    if ((meta.valueOf('album') ?? '') != widget.track.album) {
      primaryDiffs['Album (in file)'] = meta.valueOf('album');
    }
    if (TrackMetadataService.parseLeadingPositiveInt(meta.valueOf('track')) !=
        widget.track.trackNumber) {
      primaryDiffs['Track (in file)'] = meta.valueOf('track');
    }
    if (TrackMetadataService.parseLeadingPositiveInt(meta.valueOf('disc')) !=
        widget.track.discNumber) {
      primaryDiffs['Disc (in file)'] = meta.valueOf('disc');
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colors.bgDark,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: colors.surfaceBorder.withValues(alpha: 0.2),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MetadataTechStrip(metadata: meta),
          if (primaryDiffs.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: colors.warning.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: colors.warning.withValues(alpha: 0.25),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Differs from library:',
                    style: TextStyle(
                      color: colors.warning,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 2),
                  for (final entry in primaryDiffs.entries)
                    Text(
                      '${entry.key}: ${entry.value ?? "(empty)"}',
                      style: TextStyle(
                        color: colors.textSecondary,
                        fontSize: 11,
                      ),
                    ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 8),
          if (!_writeToFile) ...[
            Text(
              'Read-only preview. Enable "Also update audio file" above to edit these tags.',
              style: TextStyle(color: colors.textMuted, fontSize: 11),
            ),
            const SizedBox(height: 8),
            if (meta.tags.isEmpty)
              Text(
                'No metadata tags found in this file.',
                style: TextStyle(color: colors.textMuted, fontSize: 12),
              )
            else ...[
              for (final spec in [
                ...TrackMetadataService.primaryFields,
                ...TrackMetadataService.extendedFields,
              ])
                if (meta.valueOf(spec.key) != null)
                  _buildReadOnlyRow(
                    context,
                    label: spec.label,
                    value: meta.valueOf(spec.key)!,
                  ),
              for (final key in customKeys)
                if (meta.valueOf(key) != null)
                  _buildReadOnlyRow(
                    context,
                    label: TrackMetadataService.labelForKey(key),
                    rawKey: meta.originalKeys[key] ?? key,
                    value: meta.valueOf(key)!,
                  ),
            ],
          ] else ...[
            Text(
              'Leave empty to clear an existing tag.',
              style: TextStyle(color: colors.textMuted, fontSize: 11),
            ),
            const SizedBox(height: 10),
            for (final spec in TrackMetadataService.extendedFields)
              if (!_primaryManagedKeys.contains(spec.key)) ...[
                _buildExtraTextField(
                  controller: _extraControllers[spec.key]!,
                  label: spec.label,
                  hint: spec.hint,
                  multiline: spec.multiline,
                ),
                const SizedBox(height: 10),
              ],
            if (customKeys.isNotEmpty) ...[
              Divider(
                height: 16,
                color: colors.surfaceBorder.withValues(alpha: 0.25),
              ),
              Text(
                'Other file tags',
                style: TextStyle(
                  color: colors.textMuted,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              for (final key in customKeys) ...[
                _buildExtraTextField(
                  controller: _extraControllers[key]!,
                  label:
                      '${TrackMetadataService.labelForKey(key)} (${meta.originalKeys[key] ?? key})',
                  multiline: (meta.tags[key] ?? '').contains('\n'),
                ),
                const SizedBox(height: 10),
              ],
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildReadOnlyRow(
    BuildContext context, {
    required String label,
    String? rawKey,
    required String value,
  }) {
    final colors = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 118,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: TextStyle(
                    color: colors.textSecondary,
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                if (rawKey != null)
                  Text(
                    rawKey,
                    style: TextStyle(color: colors.textMuted, fontSize: 10),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: SelectableText(
              value,
              style: TextStyle(color: colors.textPrimary, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildExtraTextField({
    required TextEditingController controller,
    required String label,
    String? hint,
    bool multiline = false,
  }) {
    final colors = context.colors;
    final primary = Theme.of(context).colorScheme.primary;
    return TextField(
      controller: controller,
      minLines: multiline ? 2 : 1,
      maxLines: multiline ? 5 : 1,
      style: TextStyle(color: colors.textPrimary, fontSize: 13),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        labelStyle: TextStyle(color: colors.textMuted, fontSize: 12),
        hintStyle: TextStyle(
          color: colors.textMuted.withValues(alpha: 0.45),
          fontSize: 12,
        ),
        filled: true,
        fillColor: colors.bgElevated,
        isDense: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(
            color: primary.withValues(alpha: 0.5),
            width: 1,
          ),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 10,
        ),
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    String? hintText,
    bool numericOnly = false,
  }) {
    return TextField(
      controller: controller,
      keyboardType: numericOnly ? TextInputType.number : null,
      inputFormatters: numericOnly
          ? [FilteringTextInputFormatter.digitsOnly]
          : null,
      style: TextStyle(color: context.colors.textPrimary, fontSize: 14),
      decoration: InputDecoration(
        labelText: label,
        hintText: hintText,
        labelStyle: TextStyle(color: context.colors.textMuted, fontSize: 14),
        hintStyle: TextStyle(
          color: context.colors.textMuted.withValues(alpha: 0.45),
          fontSize: 13,
        ),
        prefixIcon: Icon(icon, color: context.colors.textMuted, size: 20),
        filled: true,
        fillColor: context.colors.bgElevated,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(
            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.5),
            width: 1,
          ),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 14,
        ),
      ),
    );
  }
}
