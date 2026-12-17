import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';
import '../../core/utils/track_metadata_service.dart';
import '../../domain/entities/track.dart';
import 'metadata_dialog_widgets.dart';

/// Confirmed selection returned by [CopyMetadataDialog].
class CopyMetadataResult {
  final Track sourceTrack;
  final bool copyTitle;
  final bool copyArtist;
  final bool copyAlbum;
  final bool copyCoverArt;
  final bool writeToFile;
  final Map<String, String> extraTagsToCopy;
  final TrackFileMetadata? targetFileMetadata;

  const CopyMetadataResult({
    required this.sourceTrack,
    required this.copyTitle,
    required this.copyArtist,
    required this.copyAlbum,
    required this.copyCoverArt,
    required this.writeToFile,
    this.extraTagsToCopy = const {},
    this.targetFileMetadata,
  });

  List<String> get summaryLabels {
    final labels = <String>[
      if (copyTitle) 'title',
      if (copyArtist) 'artist',
      if (copyAlbum) 'album',
      if (copyCoverArt) 'cover art',
      if (writeToFile && extraTagsToCopy.isNotEmpty)
        '${extraTagsToCopy.length} extra tag${extraTagsToCopy.length == 1 ? '' : 's'}',
    ];
    return labels;
  }
}

/// Dialog for copying metadata (including optional cover art and extra file
/// tags) from another library track into [targetTrack].
class CopyMetadataDialog extends StatefulWidget {
  final Track targetTrack;
  final List<Track> allTracks;
  final Future<TrackFileMetadata> Function(Track track)? metadataLoader;
  final Future<FileWriteAvailability> Function()? writeAvailabilityLoader;

  const CopyMetadataDialog({
    super.key,
    required this.targetTrack,
    required this.allTracks,
    this.metadataLoader,
    this.writeAvailabilityLoader,
  });

  @override
  State<CopyMetadataDialog> createState() => _CopyMetadataDialogState();
}

class _CopyMetadataDialogState extends State<CopyMetadataDialog> {
  final _searchController = TextEditingController();
  late final List<Track> _otherTracks;
  late List<Track> _filteredTracks;

  bool _copyTitle = false;
  bool _copyArtist = true;
  bool _copyAlbum = true;
  bool _copyCoverArt = false;
  bool _writeToFile = false;

  Track? _selectedSource;
  FileWriteAvailability? _writeAvailability;

  bool _showAllMetadata = false;
  bool _loadingTargetMeta = false;
  String? _targetMetaError;
  TrackFileMetadata? _targetMeta;

  final Map<String, TrackFileMetadata> _sourceMetaCache = {};
  bool _loadingSourceMeta = false;
  String? _sourceMetaError;

  final Set<String> _selectedExtraKeys = {};

  @override
  void initState() {
    super.initState();
    _otherTracks = widget.allTracks
        .where((t) => t.id != widget.targetTrack.id)
        .toList();
    _filteredTracks = List<Track>.from(_otherTracks);
    _checkWriteAvailability();
  }

  @override
  void dispose() {
    _searchController.dispose();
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

  Future<TrackFileMetadata> _loadMeta(Track track) {
    final loader = widget.metadataLoader;
    if (loader != null) return loader(track);
    return TrackMetadataService.readFileMetadata(
      track.filePath,
      bookmarkData: track.bookmarkData,
    );
  }

  Future<void> _ensureTargetMetadataLoaded() async {
    if (_targetMeta != null || _loadingTargetMeta) return;
    setState(() {
      _loadingTargetMeta = true;
      _targetMetaError = null;
    });
    try {
      final meta = await _loadMeta(widget.targetTrack);
      if (!mounted) return;
      setState(() {
        _targetMeta = meta;
        _loadingTargetMeta = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _targetMetaError = e.toString();
        _loadingTargetMeta = false;
      });
    }
  }

  Future<void> _ensureSourceMetadataLoaded(Track source) async {
    if (_sourceMetaCache.containsKey(source.filePath)) {
      if (_sourceMetaError != null || _loadingSourceMeta) {
        setState(() {
          _sourceMetaError = null;
          _loadingSourceMeta = false;
        });
      }
      return;
    }
    setState(() {
      _loadingSourceMeta = true;
      _sourceMetaError = null;
    });
    try {
      final meta = await _loadMeta(source);
      if (!mounted) return;
      setState(() {
        _sourceMetaCache[source.filePath] = meta;
        if (_selectedSource?.filePath == source.filePath) {
          _loadingSourceMeta = false;
          // Drop selected extra keys that aren't present on the new source.
          _selectedExtraKeys.removeWhere((k) => meta.valueOf(k) == null);
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        if (_selectedSource?.filePath == source.filePath) {
          _sourceMetaError = e.toString();
          _loadingSourceMeta = false;
        }
      });
    }
  }

  TrackFileMetadata? get _currentSourceMeta {
    final src = _selectedSource;
    if (src == null) return null;
    return _sourceMetaCache[src.filePath];
  }

  void _toggleAllMetadata() {
    final next = !_showAllMetadata;
    setState(() => _showAllMetadata = next);
    if (next) {
      _ensureTargetMetadataLoaded();
      final src = _selectedSource;
      if (src != null) _ensureSourceMetadataLoaded(src);
    }
  }

  void _selectSource(Track track) {
    setState(() {
      _selectedSource = track;
      _sourceMetaError = null;
      final cached = _sourceMetaCache[track.filePath];
      if (cached != null) {
        _selectedExtraKeys.removeWhere((k) => cached.valueOf(k) == null);
      } else {
        _selectedExtraKeys.clear();
      }
    });
    if (_showAllMetadata) {
      _ensureSourceMetadataLoaded(track);
    }
  }

  void _filterTracks(String query) {
    final q = query.trim().toLowerCase();
    setState(() {
      if (q.isEmpty) {
        _filteredTracks = List<Track>.from(_otherTracks);
      } else {
        _filteredTracks = _otherTracks
            .where(
              (t) =>
                  t.title.toLowerCase().contains(q) ||
                  t.artist.toLowerCase().contains(q) ||
                  t.album.toLowerCase().contains(q),
            )
            .toList();
      }
    });
  }

  bool get _hasAnySelection {
    if (_copyTitle || _copyArtist || _copyAlbum || _copyCoverArt) return true;
    return _writeToFile && _selectedExtraKeys.isNotEmpty;
  }

  void _confirm() {
    final source = _selectedSource;
    if (source == null || !_hasAnySelection) return;

    final sourceMeta = _currentSourceMeta;
    final extraTags = <String, String>{};
    if (_writeToFile && sourceMeta != null) {
      for (final key in _selectedExtraKeys) {
        final value = sourceMeta.valueOf(key);
        if (value != null) {
          extraTags[key] = value;
        }
      }
    }

    Navigator.of(context).pop(
      CopyMetadataResult(
        sourceTrack: source,
        copyTitle: _copyTitle,
        copyArtist: _copyArtist,
        copyAlbum: _copyAlbum,
        copyCoverArt: _copyCoverArt,
        writeToFile: _writeToFile,
        extraTagsToCopy: extraTags,
        targetFileMetadata: _targetMeta,
      ),
    );
  }

  String? _metadataBadgeText() {
    final target = _targetMeta;
    final source = _currentSourceMeta;
    if (target == null && source == null) return null;
    final allKeys = <String>{
      if (target != null) ...target.tags.keys,
      if (source != null) ...source.tags.keys,
    };
    final parts = <String>['${allKeys.length} tags'];
    if (_writeToFile && _selectedExtraKeys.isNotEmpty) {
      parts.add('${_selectedExtraKeys.length} selected');
    }
    return parts.join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final primary = Theme.of(context).colorScheme.primary;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final maxDialogHeight = (screenHeight * 0.85).clamp(420.0, 760.0);
    final canSubmit = _selectedSource != null && _hasAnySelection;

    return Dialog(
      backgroundColor: colors.bgCard,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 520, maxHeight: maxDialogHeight),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Copy metadata to "${widget.targetTrack.title}"',
                style: TextStyle(
                  color: colors.textPrimary,
                  fontWeight: FontWeight.w600,
                  fontSize: 16,
                ),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 12),
              Flexible(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Fields to copy:',
                        style: TextStyle(color: colors.textMuted, fontSize: 13),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        children: [
                          _buildFieldChip(
                            label: 'Title',
                            selected: _copyTitle,
                            onSelected: (v) => setState(() => _copyTitle = v),
                          ),
                          _buildFieldChip(
                            label: 'Artist',
                            selected: _copyArtist,
                            onSelected: (v) => setState(() => _copyArtist = v),
                          ),
                          _buildFieldChip(
                            label: 'Album',
                            selected: _copyAlbum,
                            onSelected: (v) => setState(() => _copyAlbum = v),
                          ),
                          _buildFieldChip(
                            label: 'Cover art',
                            icon: Icons.image_rounded,
                            selected: _copyCoverArt,
                            onSelected: (v) =>
                                setState(() => _copyCoverArt = v),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      WriteToFileToggle(
                        value: _writeToFile,
                        availability: _writeAvailability,
                        onChanged: (v) {
                          setState(() => _writeToFile = v);
                          if (v && _targetMeta == null) {
                            _ensureTargetMetadataLoaded();
                          }
                        },
                        onFfmpegInstalled: _checkWriteAvailability,
                      ),
                      const SizedBox(height: 14),
                      Text(
                        'Select source track:',
                        style: TextStyle(color: colors.textMuted, fontSize: 13),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _searchController,
                        style: TextStyle(
                          color: colors.textPrimary,
                          fontSize: 14,
                        ),
                        decoration: InputDecoration(
                          hintText: 'Search tracks...',
                          hintStyle: TextStyle(
                            color: colors.textMuted.withValues(alpha: 0.5),
                          ),
                          prefixIcon: Icon(
                            Icons.search_rounded,
                            color: colors.textMuted,
                            size: 20,
                          ),
                          suffixIcon: _searchController.text.isNotEmpty
                              ? GestureDetector(
                                  onTap: () {
                                    _searchController.clear();
                                    _filterTracks('');
                                  },
                                  child: Icon(
                                    Icons.close_rounded,
                                    color: colors.textMuted,
                                    size: 18,
                                  ),
                                )
                              : null,
                          filled: true,
                          fillColor: colors.bgDark,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10),
                            borderSide: BorderSide.none,
                          ),
                        ),
                        onChanged: _filterTracks,
                      ),
                      const SizedBox(height: 8),
                      Container(
                        constraints: const BoxConstraints(
                          minHeight: 120,
                          maxHeight: 210,
                        ),
                        decoration: BoxDecoration(
                          color: colors.bgDark.withValues(alpha: 0.55),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: colors.surfaceBorder.withValues(alpha: 0.2),
                          ),
                        ),
                        child: _filteredTracks.isEmpty
                            ? Center(
                                child: Text(
                                  'No tracks found',
                                  style: TextStyle(
                                    color: colors.textMuted,
                                    fontSize: 13,
                                  ),
                                ),
                              )
                            : ListView.builder(
                                shrinkWrap: true,
                                padding: const EdgeInsets.symmetric(
                                  vertical: 4,
                                  horizontal: 4,
                                ),
                                itemCount: _filteredTracks.length,
                                itemBuilder: (context, index) {
                                  final track = _filteredTracks[index];
                                  final isSelected =
                                      _selectedSource?.id == track.id &&
                                      _selectedSource?.filePath ==
                                          track.filePath;
                                  return _SourceTrackTile(
                                    track: track,
                                    selected: isSelected,
                                    onTap: () => _selectSource(track),
                                  );
                                },
                              ),
                      ),
                      const SizedBox(height: 12),
                      ExpandableMetadataHeader(
                        expanded: _showAllMetadata,
                        loading: _loadingTargetMeta || _loadingSourceMeta,
                        badgeText: _metadataBadgeText(),
                        onToggle: _toggleAllMetadata,
                      ),
                      if (_showAllMetadata) ...[
                        const SizedBox(height: 8),
                        _buildExpandedMetadata(context),
                      ],
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),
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
                    onPressed: canSubmit ? _confirm : null,
                    style: ElevatedButton.styleFrom(
                      backgroundColor: primary,
                      foregroundColor: colors.bgDarkest,
                      disabledBackgroundColor: colors.bgElevated,
                      disabledForegroundColor: colors.textDisabled,
                      elevation: 0,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                    child: Text(_writeToFile ? 'Copy & write file' : 'Copy'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFieldChip({
    required String label,
    required bool selected,
    required ValueChanged<bool> onSelected,
    IconData? icon,
  }) {
    final colors = context.colors;
    final primary = Theme.of(context).colorScheme.primary;
    return FilterChip(
      selected: selected,
      avatar: !selected && icon != null
          ? Icon(icon, size: 15, color: colors.textMuted)
          : null,
      label: Text(
        label,
        style: TextStyle(
          color: selected ? colors.bgDarkest : colors.textSecondary,
          fontSize: 12,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
      selectedColor: primary,
      backgroundColor: colors.bgDark,
      checkmarkColor: colors.bgDarkest,
      side: BorderSide(
        color: selected
            ? primary
            : colors.surfaceBorder.withValues(alpha: 0.3),
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      onSelected: onSelected,
    );
  }

  Widget _buildExpandedMetadata(BuildContext context) {
    final colors = context.colors;
    final targetMeta = _targetMeta;
    final sourceMeta = _currentSourceMeta;
    final hasSource = _selectedSource != null;

    if (_loadingTargetMeta && targetMeta == null) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 16),
        child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
      );
    }

    if (_targetMetaError != null && targetMeta == null) {
      return Container(
        width: double.infinity,
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: colors.bgDark,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Text(
          'Could not read target file metadata: $_targetMetaError',
          style: TextStyle(color: colors.error, fontSize: 12),
        ),
      );
    }

    final orderedExtraKeys = <String>[];
    final seen = <String>{...TrackMetadataService.primaryKeys};
    for (final spec in TrackMetadataService.extendedFields) {
      final hasVal =
          targetMeta?.valueOf(spec.key) != null ||
          sourceMeta?.valueOf(spec.key) != null;
      if (hasVal && seen.add(spec.key)) {
        orderedExtraKeys.add(spec.key);
      }
    }
    final customSet = <String>{
      if (targetMeta != null) ...targetMeta.customKeys,
      if (sourceMeta != null) ...sourceMeta.customKeys,
    }..removeAll(seen);
    orderedExtraKeys.addAll(customSet.toList()..sort());

    final selectableExtraKeys = sourceMeta == null
        ? const <String>[]
        : orderedExtraKeys
              .where((k) => sourceMeta.valueOf(k) != null)
              .toList();

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(10),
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
          if (targetMeta != null) ...[
            MetadataTechStrip(metadata: targetMeta, prefix: 'Target:'),
            const SizedBox(height: 6),
          ],
          if (sourceMeta != null) ...[
            MetadataTechStrip(metadata: sourceMeta, prefix: 'Source:'),
            const SizedBox(height: 6),
          ] else if (hasSource && _sourceMetaError != null) ...[
            Text(
              'Could not read source file metadata: $_sourceMetaError',
              style: TextStyle(color: colors.warning, fontSize: 11),
            ),
            const SizedBox(height: 6),
          ] else if (!hasSource) ...[
            Text(
              'Select a source track above to compare tags side by side.',
              style: TextStyle(color: colors.textMuted, fontSize: 11),
            ),
            const SizedBox(height: 6),
          ],
          if (!_writeToFile)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                'Read-only preview. Enable "Also update audio file" above to select and copy extra tags.',
                style: TextStyle(color: colors.textMuted, fontSize: 11),
              ),
            )
          else if (hasSource && selectableExtraKeys.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Text(
                    'Extra tags to copy:',
                    style: TextStyle(
                      color: colors.textSecondary,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () {
                      setState(() {
                        _selectedExtraKeys.addAll(selectableExtraKeys);
                      });
                    },
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('Select all', style: TextStyle(fontSize: 11)),
                  ),
                  TextButton(
                    onPressed: _selectedExtraKeys.isEmpty
                        ? null
                        : () => setState(_selectedExtraKeys.clear),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    child: const Text('Clear', style: TextStyle(fontSize: 11)),
                  ),
                ],
              ),
            ),
          Divider(
            height: 12,
            color: colors.surfaceBorder.withValues(alpha: 0.25),
          ),
          // Primary tags as stored inside the file itself
          for (final spec in TrackMetadataService.primaryFields)
            _buildTagComparisonRow(
              context,
              label: spec.label,
              rawKey: spec.key,
              targetValue: targetMeta?.valueOf(spec.key),
              sourceValue: sourceMeta?.valueOf(spec.key),
              hasSource: hasSource && sourceMeta != null,
              isPrimary: true,
              checked: switch (spec.key) {
                'title' => _copyTitle,
                'artist' => _copyArtist,
                'album' => _copyAlbum,
                _ => false,
              },
              onChanged: (v) {
                setState(() {
                  if (spec.key == 'title') _copyTitle = v;
                  if (spec.key == 'artist') _copyArtist = v;
                  if (spec.key == 'album') _copyAlbum = v;
                });
              },
            ),
          if (orderedExtraKeys.isEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                'No extra tags found in ${hasSource ? 'either' : 'the target'} file.',
                style: TextStyle(color: colors.textMuted, fontSize: 12),
              ),
            )
          else ...[
            Divider(
              height: 12,
              color: colors.surfaceBorder.withValues(alpha: 0.25),
            ),
            for (final key in orderedExtraKeys)
              _buildTagComparisonRow(
                context,
                label: TrackMetadataService.labelForKey(key),
                rawKey: key,
                targetValue: targetMeta?.valueOf(key),
                sourceValue: sourceMeta?.valueOf(key),
                hasSource: hasSource && sourceMeta != null,
                isPrimary: false,
                checked: _writeToFile && _selectedExtraKeys.contains(key),
                onChanged:
                    _writeToFile &&
                        hasSource &&
                        sourceMeta?.valueOf(key) != null
                    ? (v) {
                        setState(() {
                          if (v) {
                            _selectedExtraKeys.add(key);
                          } else {
                            _selectedExtraKeys.remove(key);
                          }
                        });
                      }
                    : null,
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildTagComparisonRow(
    BuildContext context, {
    required String label,
    required String rawKey,
    required String? targetValue,
    required String? sourceValue,
    required bool hasSource,
    required bool isPrimary,
    required bool checked,
    required ValueChanged<bool>? onChanged,
  }) {
    final colors = context.colors;
    final primary = Theme.of(context).colorScheme.primary;
    final showCheckbox = !isPrimary && _writeToFile && hasSource;
    final tText = targetValue ?? '(empty)';
    final sText = sourceValue ?? '(empty)';
    final same = targetValue == sourceValue;
    final isCustom = !TrackMetadataService.allKnownKeys.contains(rawKey);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (showCheckbox)
            SizedBox(
              width: 24,
              height: 20,
              child: Checkbox(
                value: checked,
                onChanged: onChanged == null ? null : (v) => onChanged(v ?? false),
                activeColor: primary,
                checkColor: colors.bgDarkest,
                materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                visualDensity: VisualDensity.compact,
              ),
            )
          else if (isPrimary)
            Padding(
              padding: const EdgeInsets.only(top: 2, right: 6),
              child: Icon(
                checked ? Icons.check_circle_rounded : Icons.circle_outlined,
                size: 14,
                color: checked ? primary : colors.textDisabled,
              ),
            ),
          if (showCheckbox) const SizedBox(width: 6),
          SizedBox(
            width: 112,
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
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (isCustom)
                  Text(
                    rawKey,
                    style: TextStyle(
                      color: colors.textMuted,
                      fontSize: 10,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: !hasSource
                ? Text(
                    tText,
                    style: TextStyle(
                      color: targetValue == null
                          ? colors.textDisabled
                          : colors.textPrimary,
                      fontSize: 12,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  )
                : same
                ? Text(
                    tText,
                    style: TextStyle(
                      color: targetValue == null
                          ? colors.textDisabled
                          : colors.textMuted,
                      fontSize: 12,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  )
                : RichText(
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    text: TextSpan(
                      style: const TextStyle(fontSize: 12),
                      children: [
                        TextSpan(
                          text: tText,
                          style: TextStyle(
                            color: colors.textMuted,
                            decoration: targetValue != null && checked
                                ? TextDecoration.lineThrough
                                : null,
                          ),
                        ),
                        TextSpan(
                          text: '  →  ',
                          style: TextStyle(color: colors.textDisabled),
                        ),
                        TextSpan(
                          text: sText,
                          style: TextStyle(
                            color: sourceValue == null
                                ? colors.textDisabled
                                : (checked
                                      ? colors.textPrimary
                                      : colors.textSecondary),
                            fontWeight: checked && sourceValue != null
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _SourceTrackTile extends StatelessWidget {
  final Track track;
  final bool selected;
  final VoidCallback onTap;

  const _SourceTrackTile({
    required this.track,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = context.colors;
    final primary = Theme.of(context).colorScheme.primary;
    final artPath = track.albumArtPath;
    final hasArt =
        artPath != null && artPath.isNotEmpty && File(artPath).existsSync();

    return ListTile(
      dense: true,
      selected: selected,
      selectedTileColor: primary.withValues(alpha: 0.14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: selected
            ? BorderSide(color: primary.withValues(alpha: 0.5))
            : BorderSide.none,
      ),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(6),
        child: Container(
          width: 34,
          height: 34,
          color: colors.bgElevated,
          child: hasArt
              ? Image.file(
                  File(artPath),
                  width: 34,
                  height: 34,
                  fit: BoxFit.cover,
                  cacheWidth: 72,
                  errorBuilder: (_, _, _) => Icon(
                    Icons.music_note_rounded,
                    color: primary.withValues(alpha: 0.6),
                    size: 18,
                  ),
                )
              : Icon(
                  Icons.music_note_rounded,
                  color: primary.withValues(alpha: 0.6),
                  size: 18,
                ),
        ),
      ),
      title: Text(
        track.title,
        style: TextStyle(
          color: colors.textPrimary,
          fontSize: 13,
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '${track.artist}${track.album.isNotEmpty ? " · ${track.album}" : ""}',
        style: TextStyle(color: colors.textMuted, fontSize: 11),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: selected
          ? Icon(Icons.check_circle_rounded, color: primary, size: 18)
          : null,
      onTap: onTap,
    );
  }
}
