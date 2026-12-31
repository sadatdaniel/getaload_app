// File icons: one flat symbol and colour per kind of file, folders in the accent colour.
import 'package:flutter/material.dart';

import '../core/api.dart';

typedef FileStyle = (IconData glyph, Color color);

const videoStyle = (Icons.movie_outlined, Color(0xFF8E7CC3)), musicStyle = (Icons.music_note, Color(0xFFD9826B));
const seriesStyle = (Icons.live_tv, Color(0xFF6D8BD6));

FileStyle fileStyle(BuildContext context, FileEntry e) {
  if (e.dir) return (Icons.folder, Theme.of(context).colorScheme.primary);
  if (e.isVideo) return videoStyle;
  if (e.isAudio) return musicStyle;
  if (e.isArchive) return (Icons.folder_zip_outlined, const Color(0xFFC49A3D));
  return switch (e.ext) {
    'jpg' || 'jpeg' || 'png' || 'gif' || 'webp' || 'heic' => (Icons.image_outlined, const Color(0xFF5BAE7A)),
    'pdf' => (Icons.picture_as_pdf_outlined, const Color(0xFFD0605E)),
    'srt' || 'vtt' || 'ass' || 'ssa' || 'sub' => (Icons.closed_caption_outlined, const Color(0xFF5B9BB0)),
    'torrent' => (Icons.hub_outlined, const Color(0xFF4F8FD6)),
    'iso' || 'img' => (Icons.album_outlined, const Color(0xFF7D8A99)),
    'apk' => (Icons.android, const Color(0xFF43A6A0)),
    'txt' || 'md' || 'nfo' || 'log' => (Icons.notes, const Color(0xFF7D8A99)),
    'part' => (Icons.hourglass_bottom, const Color(0xFF9AA5B1)),
    _ => (Icons.insert_drive_file_outlined, const Color(0xFF7D8A99)),
  };
}

/// A symbol in a round field, as in Android lists. [on]: chosen, or playing.
class RoundIcon extends StatelessWidget {
  final FileStyle style;
  final bool on;
  final Widget? child; // instead of the symbol, e.g. a number
  const RoundIcon(this.style, {super.key, this.on = false, this.child});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (glyph, color) = style;
    return CircleAvatar(
      radius: 20,
      backgroundColor: on ? cs.primary : color.withValues(alpha: 0.18),
      foregroundColor: on ? cs.onPrimary : color,
      child: child ?? Icon(glyph, size: 20),
    );
  }
}

/// A card with a coloured field on top, a name and a line below it: Files as cards, and Media.
class TintCard extends StatelessWidget {
  final FileStyle style;
  final bool on; // chosen
  final Widget title, below;
  final Widget? corner, over; // at the top left, and in the middle instead of the symbol
  const TintCard({
    super.key,
    required this.style,
    this.on = false,
    required this.title,
    required this.below,
    this.corner,
    this.over,
  });

  /// The coloured field with a name of two lines and the line below it, which grow with the font.
  static double heightOf(BuildContext context) => 96 + 22 + MediaQuery.textScalerOf(context).scale(60);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (glyph, color) = style;
    return Container(
      clipBehavior: Clip.antiAlias,
      foregroundDecoration: BoxDecoration(
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: on ? cs.primary : cs.outlineVariant, width: on ? 2 : 1),
      ),
      decoration: BoxDecoration(color: on ? cs.primaryContainer : cs.surface, borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 96,
            color: color.withValues(alpha: 0.16),
            child: Stack(
              alignment: Alignment.center,
              children: [
                over ?? Icon(glyph, size: 36, color: color),
                if (corner != null) Positioned(top: 4, left: 4, child: corner!),
              ],
            ),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 9, 12, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [title, below]),
            ),
          ),
        ],
      ),
    );
  }
}
