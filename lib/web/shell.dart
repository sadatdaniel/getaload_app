// The web client's frame: a website with a header of links; small windows get the bar at the bottom instead.
import 'package:flutter/material.dart';

import '../core/device.dart';
import '../core/servers.dart';
import '../shared/files.dart';
import '../shared/library.dart';
import '../shared/person.dart';
import '../shared/place_link.dart';
import '../shared/sections.dart';
import '../shared/ui.dart';
import '../shared/window.dart';
import '../state/downloads.dart';
import '../state/files.dart';
import '../state/media.dart';
import '../state/place.dart';
import 'downloads.dart';
import 'shortcuts.dart';

class WebShell extends StatelessWidget {
  final Servers servers;
  final Place place;
  final Downloads downloads;
  final Files files;
  final Media media;
  const WebShell({
    super.key,
    required this.servers,
    required this.place,
    required this.downloads,
    required this.files,
    required this.media,
  });

  @override
  Widget build(BuildContext context) => Sections(
    servers: servers,
    place: place,
    downloads: downloads,
    downloadsPage: WebDownloads(downloads: downloads, place: place),
    filesPage: FilesPage(files: files, place: place),
    mediaPage: MediaPage(media: media, place: place),
    builder: (context, sections, shown, pages) {
      final size = WindowSize.of(context), cs = Theme.of(context).colorScheme;
      final keys = [
        if (isDesktop)
          MenuAction(
            'Keyboard shortcuts',
            icon: Icons.keyboard_outlined,
            shortcut: '?',
            onTap: () => showShortcuts(context),
          ),
      ];
      if (size.low) {
        return Scaffold(
          body: Row(
            children: [
              SideBar(
                sections: sections,
                shown: shown,
                place: place,
                top: PersonButton(servers: servers, place: place, small: true, more: keys),
              ),
              const VerticalDivider(width: 1),
              Expanded(child: pages),
            ],
          ),
        );
      }
      final person = PersonButton(servers: servers, place: place, small: !size.expanded, more: keys);
      final logo = [
        Icon(Icons.downloading, color: cs.primary),
        if (size.compact || size.expanded) ...[const SizedBox(width: 8), const Text('GetALoad')],
      ];
      return Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          toolbarHeight: size.compact ? 56 : 64,
          titleSpacing: size.expanded ? 24 : 16,
          title: Row(
            children: [
              ...logo,
              if (!size.compact) ...[
                SizedBox(width: size.expanded ? 32 : 8),
                // Scrolls when a large font leaves no room for all of them.
                Flexible(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final (i, x) in sections.indexed)
                          withCount(x, (n) => _NavLink(x.label, i == shown, place, place.to(x.id), count: n)),
                      ],
                    ),
                  ),
                ),
              ],
            ],
          ),
          actions: [
            person,
            SizedBox(width: size.expanded ? 16 : 8),
          ],
        ),
        body: pages,
        bottomNavigationBar: size.compact ? BottomBar(sections: sections, shown: shown, place: place) : null,
      );
    },
  );
}

/// A header link like on a website: text, with an underline when it is the current page.
class _NavLink extends StatelessWidget {
  final String label;
  final bool active;
  final Place place;
  final List<String> to;
  final int count;
  const _NavLink(this.label, this.active, this.place, this.to, {this.count = 0});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: PlaceLink(
        place: place,
        to: to,
        selected: active,
        child: Container(
          height: 64,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: active ? cs.primary : Colors.transparent, width: 2)),
          ),
          child: Row(
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                  color: active ? cs.onSurface : cs.onSurfaceVariant,
                ),
              ),
              if (count > 0) ...[
                const SizedBox(width: 6),
                Badge.count(count: count, backgroundColor: cs.primary, textColor: cs.onPrimary),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
