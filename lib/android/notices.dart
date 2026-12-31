// Notifications: a download on the server is ready while the app still runs, or a file is on the phone. There is no push:
// a closed app hears nothing from the server (decided 2026-10-11).
import 'package:flutter/widgets.dart';

import '../core/system.dart';
import '../state/downloads.dart';
import '../state/phone.dart';
import '../state/place.dart';

/// The person looks at one of these pages, so a notification would only repeat it.
bool _sees(Place place, Set<String> pages) =>
    WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed && pages.contains(place.section);

void ready(Place place, Download d) {
  if (_sees(place, const {'downloads'})) return;
  notify(d.id, d.name, d.kind == 'copy' ? 'It is in Google Drive now.' : 'It is ready.', open: 'download:${d.id}');
}

void saved(Place place, Saving s) {
  if (_sees(place, const {'downloads', 'phone'})) return;
  final name = s.target.split('/').last;
  notify(s.id, name, 'It is on this phone now.', open: 'phone:$name');
}
