// The Android app's frame: a bar at the bottom on phones, at the side on tablets and phones held sideways. The system's
// Back goes a step up (a folder, a page), then to Downloads, then out of the app.
import 'package:flutter/material.dart';

import '../core/servers.dart';
import '../shared/files.dart';
import '../shared/library.dart';
import '../shared/person.dart';
import '../shared/sections.dart';
import '../shared/window.dart';
import '../state/downloads.dart';
import '../state/files.dart';
import '../state/media.dart';
import '../state/place.dart';
import 'downloads.dart';
import 'top_bars.dart';

class AndroidShell extends StatelessWidget {
  final Servers servers;
  final Place place;
  final Downloads downloads;
  final Files files;
  final Media media;
  const AndroidShell({
    super.key,
    required this.servers,
    required this.place,
    required this.downloads,
    required this.files,
    required this.media,
  });

  // What Back closes on the page before it leaves it: a selection, a search.
  bool _close() {
    if (place.section == 'files') return files.close();
    if (place.section != 'media' || media.query == null) return false;
    media.query = null;
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final size = WindowSize.of(context), phone = size.compact && !size.low;
    return Sections(
      servers: servers,
      place: place,
      downloads: downloads,
      downloadsPage: AndroidDownloads(downloads: downloads, place: place),
      filesPage: FilesPage(files: files, place: place, bare: phone),
      mediaPage: MediaPage(media: media, place: place, bare: phone),
      builder: (context, sections, shown, pages) {
        return PopScope(
          canPop: place.at.length == 1 && place.section == 'downloads',
          onPopInvokedWithResult: (didPop, _) => didPop || _close() ? null : place.back(),
          child: phone
              ? Scaffold(
                  appBar: PreferredSize(
                    preferredSize: const Size.fromHeight(kToolbarHeight),
                    child: switch (sections[shown].id) {
                      'files' => FilesBar(files: files, servers: servers, place: place),
                      'media' => MediaBar(media: media, servers: servers, place: place),
                      _ => PlainBar(title: sections[shown].label, servers: servers, place: place),
                    },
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
}
