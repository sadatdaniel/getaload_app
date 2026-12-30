// What Files and Media both do with a file on the server.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import 'phone.dart';
import 'ui.dart';

Future<void> downloadFile(BuildContext context, Api api, FileEntry e) async {
  if (Api.canDownload) {
    PhoneDownloads.instance.start(api.server, e);
    return say(context, 'Downloading ${e.name} to this phone');
  }
  try {
    // Web: the browser downloads through a signed link. dl=1: saved, not shown (the server shows files in a sandbox,
    // where e.g. Chrome's PDF viewer won't open).
    final u = await api.signedUrl(e);
    await launchUrl(u.replace(queryParameters: {...u.queryParameters, 'dl': '1'}), webOnlyWindowName: '_blank');
  } catch (x) {
    if (context.mounted) say(context, x);
  }
}

Future<void> copyStreamLink(BuildContext context, Api api, FileEntry e) async {
  Object m = 'Link copied. It works for 6 hours, also for people who are not signed in.';
  try {
    await Clipboard.setData(ClipboardData(text: (await api.signedUrl(e)).toString()));
  } catch (x) {
    m = x;
  }
  if (context.mounted) say(context, m);
}
