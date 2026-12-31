// The sections of the app, for both products: same places, same names, same order. The web and Android each put their
// own frame around them.
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/incoming.dart';
import '../core/servers.dart';
import '../state/downloads.dart';
import '../state/place.dart';
import 'discover.dart';

import 'settings_screen.dart';

/// [count] is a number shown beside the label.
typedef Section = ({String id, String label, IconData icon, IconData selected, ValueListenable<int>? count});

/// Draws [child] with the number of a section, or alone when it is 0.
Widget withCount(Section s, Widget Function(int n) draw) =>
    s.count == null ? draw(0) : ValueListenableBuilder(valueListenable: s.count!, builder: (_, n, _) => draw(n));

Widget _icon(BuildContext context, Section s, IconData icon) {
  final cs = Theme.of(context).colorScheme;
  return withCount(
    s,
    (n) => Badge.count(
      count: n,
      isLabelVisible: n > 0,
      backgroundColor: cs.primary, // progress, not an alarm
      textColor: cs.onPrimary,
      child: Icon(icon),
    ),
  );
}

/// Hands [builder] the sections there are, which one is shown, and their pages. The pages stay alive while hidden, so
/// each keeps its scroll position.
class Sections extends StatefulWidget {
  final Servers servers;
  final Place place;
  final Downloads downloads;
  final Widget downloadsPage, filesPage, mediaPage; // as the web or Android wants them
  final Widget Function(BuildContext context, List<Section> sections, int shown, Widget pages) builder;
  const Sections({
    super.key,
    required this.servers,
    required this.place,
    required this.downloads,
    required this.downloadsPage,
    required this.filesPage,
    required this.mediaPage,
    required this.builder,
  });
  @override
  State<Sections> createState() => _SectionsState();
}

class _SectionsState extends State<Sections> {
  Servers get servers => widget.servers;
  String _addonsChecked = ''; // server whose add-on switch was last fetched

  // Fetches whether add-ons are on for this server (once per server; Settings updates it when toggled).
  void _checkAddons(Server s) {
    if (_addonsChecked == s.url + s.token) return; // again after signing in with a new token
    _addonsChecked = s.url + s.token;
    addonsEnabled.value = false;
    final api = Api(s);
    api
        .call('GET', '/v1/addons')
        // A block body: the web checks that onError returns the callback's type (here void, not bool).
        .then((a) {
          addonsEnabled.value = a['enabled'] == true;
        }, onError: (_) {})
        .whenComplete(api.close);
  }

  void _changed() => mounted ? setState(() {}) : null;

  // The Downloads page takes it; show that page.
  void _onShared() {
    if (shared.value == null || !mounted) return;
    Navigator.popUntil(context, (r) => r.isFirst);
    widget.place.go(const ['downloads']);
  }

  @override
  void initState() {
    super.initState();
    addonsEnabled.addListener(_changed);
    widget.place.addListener(_changed);
    shared.addListener(_onShared);
  }

  @override
  void dispose() {
    addonsEnabled.removeListener(_changed);
    widget.place.removeListener(_changed);
    shared.removeListener(_onShared);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = servers.current!, place = widget.place;
    _checkAddons(s);
    final id = '${s.url}${s.token.hashCode}';
    final all = <(Section, Widget)>[
      (
        (
          id: 'downloads',
          label: 'Downloads',
          icon: Icons.download_outlined,
          selected: Icons.download,
          count: widget.downloads.active,
        ),
        KeyedSubtree(key: ObjectKey(widget.downloads), child: widget.downloadsPage),
      ),
      (
        (id: 'files', label: 'Files', icon: Icons.folder_outlined, selected: Icons.folder, count: null),
        KeyedSubtree(key: ObjectKey((widget.downloads, 'files')), child: widget.filesPage),
      ),
      (
        (id: 'media', label: 'Media', icon: Icons.video_library_outlined, selected: Icons.video_library, count: null),
        KeyedSubtree(key: ObjectKey((widget.downloads, 'media')), child: widget.mediaPage),
      ),
      if (addonsEnabled.value) // only while add-ons are on
        (
          (id: 'discover', label: 'Discover', icon: Icons.explore_outlined, selected: Icons.explore, count: null),
          DiscoverView(key: ValueKey('disc$id'), server: s, place: place),
        ),
      (
        (id: 'settings', label: 'Settings', icon: Icons.settings_outlined, selected: Icons.settings, count: null),
        SettingsView(key: ValueKey('set$id${s.adminKey.hashCode}'), servers: servers, server: s, place: place),
      ),
    ];
    final sections = [for (final (x, _) in all) x];
    final at = place.section == 'phone' ? 'files' : place.section;
    final shown = sections.indexWhere((x) => x.id == at).clamp(0, all.length); // unknown: the first
    return widget.builder(
      context,
      sections,
      shown,
      IndexedStack(
        index: shown,
        children: [
          for (final (x, page) in all)
            Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                // Readable width on big screens, like a website. Lists of things may take more than text.
                constraints: BoxConstraints(
                  maxWidth: const {'downloads', 'files', 'media'}.contains(x.id) ? 1600 : 1200,
                ),
                child: page,
              ),
            ),
        ],
      ),
    );
  }
}

/// The bar at the bottom of small windows.
class BottomBar extends StatelessWidget {
  final List<Section> sections;
  final int shown;
  final Place place;
  const BottomBar({super.key, required this.sections, required this.shown, required this.place});

  @override
  Widget build(BuildContext context) =>
      // Five labels share the width: with a large system font "Downloads" would wrap and lift its tab.
      MediaQuery.withClampedTextScaling(
        maxScaleFactor: 1.15,
        child: NavigationBar(
          selectedIndex: shown,
          onDestinationSelected: (i) => place.go(place.to(sections[i].id)),
          destinations: [
            for (final x in sections)
              NavigationDestination(
                icon: _icon(context, x, x.icon),
                selectedIcon: _icon(context, x, x.selected),
                label: x.label,
              ),
          ],
        ),
      );
}

/// The bar at the side: tablets, and phones held sideways. [top] sits above the sections.
class SideBar extends StatelessWidget {
  final List<Section> sections;
  final int shown;
  final Place place;
  final Widget? top;
  const SideBar({super.key, required this.sections, required this.shown, required this.place, this.top});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ColoredBox(
      color: cs.surface,
      child: SafeArea(
        right: false,
        // Five sections don't fit a phone held sideways: the bar scrolls then.
        child: NavigationRail(
          scrollable: true,
          backgroundColor: cs.surface,
          indicatorColor: cs.primaryContainer,
          indicatorShape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(8))),
          labelType: NavigationRailLabelType.all,
          leading: top,
          selectedIndex: shown,
          onDestinationSelected: (i) => place.go(place.to(sections[i].id)),
          destinations: [
            for (final x in sections)
              NavigationRailDestination(
                icon: _icon(context, x, x.icon),
                selectedIcon: _icon(context, x, x.selected),
                label: Text(x.label),
                padding: const EdgeInsets.symmetric(vertical: 2),
              ),
          ],
        ),
      ),
    );
  }
}
