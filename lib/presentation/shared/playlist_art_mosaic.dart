import 'dart:io';

import 'package:flutter/material.dart';

import '../../core/theme/app_colors.dart';

/// Renders 1 to 4 album cover images either as a square mosaic (1, 2, 1+2,
/// or 2×2 grid) or as a seamless horizontal strip (for full-bleed playlist
/// banners).
class PlaylistArtMosaic extends StatelessWidget {
  final List<String> paths;
  final bool horizontalStrip;
  final double gap;
  final int? cacheSize;
  final FilterQuality filterQuality;
  final Color? gapColor;

  const PlaylistArtMosaic({
    super.key,
    required this.paths,
    this.horizontalStrip = false,
    this.gap = 1.5,
    this.cacheSize,
    this.filterQuality = FilterQuality.low,
    this.gapColor,
  });

  Widget _tile(String path) {
    return Image.file(
      File(path),
      fit: BoxFit.cover,
      cacheWidth: cacheSize,
      cacheHeight: cacheSize,
      filterQuality: filterQuality,
      gaplessPlayback: true,
      errorBuilder: (_, _, _) => const SizedBox.shrink(),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (paths.isEmpty) return const SizedBox.shrink();
    final bg = gapColor ?? context.colors.bgDarkest;

    if (paths.length == 1) {
      return SizedBox.expand(child: _tile(paths.first));
    }

    if (horizontalStrip) {
      final visible = paths.take(4).toList(growable: false);
      return ColoredBox(
        color: bg,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < visible.length; i++) ...[
              Expanded(child: _tile(visible[i])),
              if (gap > 0 && i < visible.length - 1) SizedBox(width: gap),
            ],
          ],
        ),
      );
    }

    if (paths.length == 2) {
      return ColoredBox(
        color: bg,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _tile(paths[0])),
            SizedBox(width: gap),
            Expanded(child: _tile(paths[1])),
          ],
        ),
      );
    }

    if (paths.length == 3) {
      return ColoredBox(
        color: bg,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _tile(paths[0])),
            SizedBox(width: gap),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _tile(paths[1])),
                  SizedBox(height: gap),
                  Expanded(child: _tile(paths[2])),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return ColoredBox(
      color: bg,
      child: Column(
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _tile(paths[0])),
                SizedBox(width: gap),
                Expanded(child: _tile(paths[1])),
              ],
            ),
          ),
          SizedBox(height: gap),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: _tile(paths[2])),
                SizedBox(width: gap),
                Expanded(child: _tile(paths[3])),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
