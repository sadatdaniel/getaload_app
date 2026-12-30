// What Files and Media both do with a file on the server.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../core/api.dart';
import 'phone.dart';

void _toast(BuildContext context, String m) {
  if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
}

Future<void> downloadFile(BuildContext context, Api api, FileEntry e) async {
  if (Api.canDownload) {
    PhoneDownloads.instance.start(api.server, e);
    return _toast(context, 'Downloading ${e.name} to this phone');
  }
  try {
    // Web: the browser downloads through a signed link. dl=1: saved, not shown (the server shows files in a sandbox,
    // where e.g. Chrome's PDF viewer won't open).
    final u = await api.signedUrl(e);
    await launchUrl(u.replace(queryParameters: {...u.queryParameters, 'dl': '1'}), webOnlyWindowName: '_blank');
  } catch (x) {
    if (context.mounted) _toast(context, x.toString());
  }
}

Future<void> copyStreamLink(BuildContext context, Api api, FileEntry e) async {
  var m = 'Link copied; it works without a token for 6 hours';
  try {
    await Clipboard.setData(ClipboardData(text: (await api.signedUrl(e)).toString()));
  } catch (x) {
    m = x.toString();
  }
  if (context.mounted) _toast(context, m);
}
