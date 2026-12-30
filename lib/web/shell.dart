// The web client's frame: a website with a header of links; small windows get the bar at the bottom instead.
import 'package:flutter/material.dart';

import '../core/servers.dart';
import '../shared/person.dart';
import '../shared/sections.dart';
import '../shared/window.dart';
import '../state/place.dart';

class WebShell extends StatelessWidget {
  final Servers servers;
  final Place place;
  const WebShell({super.key, required this.servers, required this.place});

  @override
  Widget build(BuildContext context) => Sections(
    servers: servers,
    place: place,
    builder: (context, sections, shown, pages) {
      final size = WindowSize.of(context), cs = Theme.of(context).colorScheme;
      if (size.low) {
        return Scaffold(
          body: Row(
            children: [
              SideBar(
                sections: sections,
                shown: shown,
                place: place,
                top: PersonButton(servers: servers, place: place, small: true),
              ),
              const VerticalDivider(width: 1),
              Expanded(child: pages),
            ],
          ),
        );
      }
      final person = PersonButton(servers: servers, place: place, small: !size.expanded);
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
                          _NavLink(x.label, i == shown, place.to(x.id), () => place.go(place.to(x.id))),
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
  final List<String> to;
  final VoidCallback onTap;
  const _NavLink(this.label, this.active, this.to, this.onTap);

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: Semantics(
        link: true,
        linkUrl: Place.address(to), // a real link: opens in a new tab with a middle click
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            height: 64,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: active ? cs.primary : Colors.transparent, width: 2)),
            ),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                fontWeight: active ? FontWeight.w600 : FontWeight.w500,
                color: active ? cs.onSurface : cs.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
