// What Files and Media both do with a file on the server.
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/device.dart';
import '../state/files.dart' show parentOf;
import '../state/phone.dart';
import 'launch.dart';
import 'media.dart';

import 'ui.dart';

/// "Download" is what the server does; this is what puts a file on the device the person holds.
final saveLabel = Api.canDownload
    ? 'Save to this phone'
    : isDesktop
    ? 'Save to this computer'
    : 'Save to this device';
final saveIcon = isDesktop ? Icons.install_desktop : Icons.install_mobile;

Future<void> saveFiles(BuildContext context, Api api, List<FileEntry> es) async {
  if (Api.canDownload) {
    Phone.instance.save(api.server, es);
    return say(
      context,
      'Saving ${es.length == 1 ? es.first.name : '${es.length} files'} to this phone. Downloads shows how far it is.',
    );
  }
  try {
    // Web: the browser saves them through signed links. dl=1: saved, not shown (the server shows files in a sandbox,
    // where e.g. Chrome's PDF viewer won't open).
    for (final e in es) {
      final u = await api.signedUrl(e);
      browserSave('${u.replace(queryParameters: {...u.queryParameters, 'dl': '1'})}');
    }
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

/// Plays [files] one after another, starting with number [i]. [build]: another way to get one than the file itself.
Future<void> playFiles(
  BuildContext context,
  Api api,
  List<FileEntry> files,
  int i, {
  Future<Playable?> Function(FileEntry e)? build,
}) async {
  // The folder is asked for its subtitle files; playing matters more than those.
  Future<Playable> open(int n) async {
    final e = files[n];
    final other = await build?.call(e);
    if (other != null) return other;
    final around = e.archive == null
        ? await api.list(parentOf(e.path)).catchError((_) => <FileEntry>[])
        : <FileEntry>[];
    return serverPlayable(api, e, around);
  }

  try {
    final p = await open(i);
    if (!context.mounted) return;
    await play(
      context,
      p,
      list: files.length < 2 ? null : Playlist(length: files.length, index: i, open: open, name: (n) => files[n].name),
    );
  } catch (x) {
    if (context.mounted) say(context, x);
  }
}
