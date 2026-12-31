// Who is signed in: the button at the top right (web) or above the sections (tablets), and its menu.
import 'package:flutter/material.dart';

import '../core/servers.dart';
import '../state/place.dart';
import 'pair.dart';
import 'ui.dart';
import 'users.dart';

class PersonButton extends StatelessWidget {
  final Servers servers;
  final Place place;
  final bool small; // only the initial
  final bool withServers; // also switches servers (Android)
  final List<MenuAction> more; // what only the web has
  const PersonButton({
    super.key,
    required this.servers,
    required this.place,
    this.small = false,
    this.withServers = false,
    this.more = const [],
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme, s = servers.current!;
    final name = s.user.isEmpty ? s.name : s.user; // a server without people
    final initial = ExcludeSemantics(
      child: CircleAvatar(
        radius: 15,
        backgroundColor: cs.primaryContainer,
        foregroundColor: cs.onPrimaryContainer,
        child: Text(
          name.characters.first.toUpperCase(),
          textScaler: TextScaler.noScaling,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
        ),
      ),
    );
    void menu(BuildContext b) => showContextMenu(context, anchorOf(b), title: '$name on ${s.name}', [
      if (s.user.isNotEmpty)
        MenuAction('Your devices', icon: Icons.devices_outlined, onTap: () => place.go(['settings', 'devices'])),
      MenuAction('Settings', icon: Icons.settings_outlined, onTap: () => place.go(['settings'])),
      ...more,
      if (s.user.isNotEmpty) MenuAction('Sign out', icon: Icons.logout, onTap: () => signOutHere(context, servers, s)),
      if (withServers) ...[const MenuAction.divider(), ...serverActions(context, servers)],
    ]);
    return Builder(
      builder: (b) => small
          ? IconButton(tooltip: name, onPressed: () => menu(b), icon: initial)
          : TextButton.icon(
              onPressed: () => menu(b),
              icon: initial,
              label: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 160),
                    child: Text(name, overflow: TextOverflow.ellipsis),
                  ),
                  const Icon(Icons.expand_more, size: 18),
                ],
              ),
              style: TextButton.styleFrom(foregroundColor: cs.onSurface),
            ),
    );
  }
}

List<MenuAction> serverActions(BuildContext context, Servers servers) => [
  for (final s in servers.list)
    MenuAction(s.name, checked: s.url == servers.current!.url, onTap: () => servers.select(s)),
  MenuAction(
    'Add server…',
    icon: Icons.add,
    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => AddServerScreen(servers: servers))),
  ),
];
