// The Android app's frame: a bar at the bottom on phones, at the side on tablets and phones held sideways. The system's
// Back goes a step up (a folder, a page), then to Downloads, then out of the app.
import 'package:flutter/material.dart';

import '../core/servers.dart';
import '../shared/person.dart';
import '../shared/sections.dart';
import '../shared/window.dart';
import '../state/downloads.dart';
import '../state/place.dart';
import 'downloads.dart';

class AndroidShell extends StatelessWidget {
  final Servers servers;
  final Place place;
  final Downloads downloads;
  const AndroidShell({super.key, required this.servers, required this.place, required this.downloads});

  @override
  Widget build(BuildContext context) => Sections(
    servers: servers,
    place: place,
    downloads: downloads,
    downloadsPage: AndroidDownloads(downloads: downloads, place: place),
    builder: (context, sections, shown, pages) {
      final size = WindowSize.of(context);
      return PopScope(
        canPop: place.at.length == 1 && place.section == 'downloads',
        onPopInvokedWithResult: (didPop, _) => didPop ? null : place.back(),
        child: size.compact && !size.low
            ? Scaffold(
                appBar: AppBar(
                  titleSpacing: 8,
                  title: ServerButton(servers: servers),
                  actions: [
                    PersonButton(servers: servers, place: place, small: true),
                    const SizedBox(width: 8),
                  ],
                ),
                body: pages,
                bottomNavigationBar: BottomBar(sections: sections, shown: shown, place: place),
              )
            : Scaffold(
                body: Row(
                  children: [
                    SideBar(
                      sections: sections,
                      shown: shown,
                      place: place,
                      top: PersonButton(servers: servers, place: place, small: true, withServers: true),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: SafeArea(left: false, child: pages)),
                  ],
                ),
              ),
      );
    },
  );
}
