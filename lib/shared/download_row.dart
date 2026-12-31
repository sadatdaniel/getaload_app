// One download in the list: what it is, how far it is, and the one or two things people do with it.
import 'package:flutter/material.dart';

import '../state/downloads.dart';
import 'download_tools.dart';
import 'ui.dart';

class DownloadRow extends StatelessWidget {
  final Download d;
  final DownloadTools tools;
  final bool first, last; // in its group, for the corners
  final bool shown; // its details are open beside the list
  const DownloadRow(this.d, this.tools, {super.key, this.first = true, this.last = true, this.shown = false});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, side = BorderSide(color: cs.outlineVariant);
    final r = BorderRadius.vertical(
      top: first ? const Radius.circular(12) : Radius.zero,
      bottom: last ? const Radius.circular(12) : Radius.zero,
    );
    final actions = tools.visible(d);
    final name = Text(
      d.name,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
    );
    final status = Text(
      d.status,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 12.5, color: d.failed ? cs.onErrorContainer : cs.onSurfaceVariant),
    );
    final bar = DownloadBar(d);
    final more = Builder(
      builder: (b) => IconButton(
        icon: const Icon(Icons.more_vert),
        tooltip: 'Actions',
        onPressed: () => tools.menu(d, anchorOf(b)),
      ),
    );
    return Material(
      color: Color.alphaBlend(shown ? cs.primaryContainer.withValues(alpha: 0.6) : Colors.transparent, cs.surface),
      borderRadius: r,
      clipBehavior: Clip.antiAlias,
      child: DecoratedBox(
        position: DecorationPosition.foreground,
        decoration: BoxDecoration(
          border: Border(top: first ? side : BorderSide.none, left: side, right: side, bottom: side),
          borderRadius: r,
        ),
        child: ContextMenuArea(
          onMenu: (at) => tools.menu(d, at),
          child: InkWell(
            onTap: () => tools.open(d),
            child: Semantics(
              button: true,
              child: LayoutBuilder(
                builder: (_, box) =>
                    box.maxWidth >=
                        MediaQuery.textScalerOf(context).scale(600) // large text needs more
                    ? Padding(
                        padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
                        child: Row(
                          children: [
                            DownloadIcon(d),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [name, bar, const SizedBox(height: 4), status],
                              ),
                            ),
                            for (final a in actions) ...[
                              const SizedBox(width: 8),
                              OutlinedButton(onPressed: a.run, child: Text(a.label)),
                            ],
                            more,
                          ],
                        ),
                      )
                    : Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 2, 10),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                DownloadIcon(d),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [name, bar, const SizedBox(height: 4), status],
                                  ),
                                ),
                                Column(
                                  children: [
                                    more,
                                    if (!d.failed && !d.over)
                                      for (final a in actions)
                                        IconButton(icon: Icon(a.icon), tooltip: a.label, onPressed: a.run),
                                  ],
                                ),
                              ],
                            ),
                            if (d.failed)
                              Padding(
                                padding: const EdgeInsets.fromLTRB(52, 8, 10, 2),
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 4,
                                  children: [
                                    for (final a in actions) OutlinedButton(onPressed: a.run, child: Text(a.label)),
                                  ],
                                ),
                              ),
                          ],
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

/// What kind of download it is; a tick once it is finished.
class DownloadIcon extends StatelessWidget {
  final Download d;
  const DownloadIcon(this.d, {super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final (icon, color) = switch (d.kind) {
      _ when d.finished => (Icons.check, cs.onTertiaryContainer),
      'torrent' => (Icons.hub, const Color(0xFF4F8FD6)),
      'video' => (Icons.smart_display, const Color(0xFFD0605E)),
      'copy' => (Icons.cloud_upload, const Color(0xFF43A6A0)),
      'phone' => (Icons.install_mobile, const Color(0xFF43A6A0)),
      _ => (Icons.language, const Color(0xFF8E7CC3)),
    };
    return Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: d.finished ? cs.tertiaryContainer : color.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Icon(icon, color: color, size: 22),
    );
  }
}

/// How far it is. Without a size the bar moves, so only while something happens. Not for screen readers, which get the
/// percentage as text: in the browser a row would become a progress bar as a whole, and could not be clicked.
class DownloadBar extends StatelessWidget {
  final Download d;
  const DownloadBar(this.d, {super.key});

  @override
  Widget build(BuildContext context) => d.over || d.failed || d.waiting || d.progress == null && !d.running
      ? const SizedBox()
      : Padding(
          padding: const EdgeInsets.only(top: 8, bottom: 2),
          child: ExcludeSemantics(
            child: LinearProgressIndicator(
              value: d.progress,
              color: d.running ? null : Theme.of(context).colorScheme.outline,
              borderRadius: BorderRadius.circular(4),
              minHeight: 5,
            ),
          ),
        );
}
